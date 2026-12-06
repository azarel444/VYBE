package com.conjure.now_playing

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import kotlin.math.roundToInt

/**
 * Opt-in, single-controller BLE prototype. No media/session or Wi-Fi hooks.
 * Protocol reference: 8none1/lednetwf_ble, protocol_docs/04, 05 and 19.
 * Only solid-colour commands are implemented; no configuration writes.
 */
@SuppressLint("MissingPermission")
class AmbientLights(private val activity: Activity) {
    private val main = Handler(Looper.getMainLooper())
    private val adapter get() =
        (activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
    private val writeId = UUID.fromString("0000ff01-0000-1000-8000-00805f9b34fb")
    private val serviceId = UUID.fromString("0000ffff-0000-1000-8000-00805f9b34fb")
    private val devices = linkedMapOf<String, Map<String, Any>>()
    private var scan: ScanCallback? = null
    private var scanner: BluetoothLeScanner? = null
    private var gatt: BluetoothGatt? = null
    private var writer: BluetoothGattCharacteristic? = null
    private var address = ""
    private var protocol = "symphony"
    private var state = "Disconnected"
    private var detail = ""
    private var discoveryReport = "No GATT discovery yet."
    private var emptyDiscoveryRetried = false
    private var mtu = 23
    private var ready = false
    private var seq = 0
    private var pending: IntArray? = null
    private var busy = false
    private var lastSent: IntArray? = null
    private var inFlight: IntArray? = null
    private var lastColorPacket: ByteArray? = null
    private var lastColorResult = "No color write yet"
    private var lastAttempt = -20000L
    private var closed = false
    private var reconnectPending = false
    private var connectGeneration = 0

    private fun permissions(): Array<String> = if (Build.VERSION.SDK_INT >= 31)
        arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
    else if (Build.VERSION.SDK_INT >= 23) arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
    else emptyArray()

    private fun permitted() = permissions().all {
        Build.VERSION.SDK_INT < 23 || activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    private fun status(includeColorDiagnostics: Boolean = false): Map<String, Any> = mapOf(
        "state" to state, "detail" to detail, "ready" to ready,
        "scanning" to (scan != null), "address" to address, "mtu" to mtu,
        "devices" to devices.values.toList(), "discoveryReport" to (if (!includeColorDiagnostics) discoveryReport else
            discoveryReport + "\nLatest color write: " + lastColorResult +
                (lastColorPacket?.let { packet ->
                    "\nLatest color packet: " + packet.joinToString(" ") { "%02X".format(it.toInt() and 255) } +
                        if (packet.size >= 15 && (packet[8].toInt() and 255) == 0xe1 &&
                            (packet[9].toInt() and 255) == 3) {
                            val count = packet[14].toInt() and 255
                            "\nHSV entries (" + count + "): " +
                                (0 until count).mapNotNull { index ->
                                    val i = 15 + index * 4
                                    if (i + 3 >= packet.size) null else {
                                        val hs = ((packet[i+1].toInt() and 255) shl 8) or
                                            (packet[i+2].toInt() and 255)
                                        "H=" + (hs shr 7) + " S=" + (hs and 127) +
                                            " V=" + (packet[i+3].toInt() and 255)
                                    }
                                }.joinToString(" | ")
                        } else ""
                } ?: "")
        )
    )

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "status" -> result.success(status(includeColorDiagnostics = true))
                "scan" -> {
                    if (!permitted()) {
                        if (Build.VERSION.SDK_INT >= 23)
                            activity.requestPermissions(permissions(), 8956)
                        state = "Grant Bluetooth permission, then scan again"
                    } else startScan()
                    result.success(status())
                }
                "stopScan" -> { stopScan(); result.success(status()) }
                "disconnect" -> { disconnect(); result.success(status()) }
                "connect" -> {
                    val a = call.argument<String>("address") ?: ""
                    val p = call.argument<String>("protocol") ?: "symphony"
                    if (!permitted()) {
                        if (Build.VERSION.SDK_INT >= 23)
                            activity.requestPermissions(permissions(), 8956)
                        state = "Grant Bluetooth permission, then connect again"
                    } else connect(a, p, true)
                    result.success(status())
                }
                "color" -> {
                    val a = call.argument<String>("address") ?: ""
                    val p = call.argument<String>("protocol") ?: "symphony"
                    val manual = call.argument<Boolean>("manual") == true
                    val base = intArrayOf(
                        (call.argument<Int>("r") ?: 0).coerceIn(0,255),
                        (call.argument<Int>("g") ?: 0).coerceIn(0,255),
                        (call.argument<Int>("b") ?: 0).coerceIn(0,255),
                        (call.argument<Int>("brightness") ?: 30).coerceIn(1,100))
                    val segments = call.argument<List<Int>>("segments")
                    // Restore the established 20-entry E1 03 format for
                    // every gradient. Never transmit a partial color table.
                    val rgb = if (p == "segment" && segments?.size == 20)
                        base + segments.map { it and 0xffffff }.toIntArray()
                    else if (p == "symphony")
                        base + intArrayOf((call.argument<Int>("fadeMs") ?: 500).coerceIn(0,5000) / 10)
                    else base
                    var accepted = false
                    if (permitted() && a.isNotEmpty() && scan == null) {
                        if (address != a || protocol != p || (gatt == null && !reconnectPending)) connect(a, p, false)
                        if (address == a && protocol == p && (gatt != null || reconnectPending)) {
                            // Compare with the in-flight command first. If A
                            // is acknowledged, B is in flight and A is requested
                            // again, A must remain queued as the newest target.
                            val effective = inFlight ?: lastSent
                            if (manual) lastSent = null
                            pending = if (!manual && effective?.contentEquals(rgb) == true) null else rgb
                            accepted = true
                            flush()
                        }
                    }
                    result.success(status() + ("accepted" to accepted))
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            detail = e.javaClass.simpleName + ": " + (e.message ?: "")
            result.error("ambient", detail, null)
        }
    }

    private fun stopScan() {
        val cb = scan
        scan = null
        try { if (cb != null) scanner?.stopScan(cb) } catch (_: Exception) {}
        scanner = null
        if (state == "Scanning") state = "Scan complete"
    }

    private fun startScan() {
        stopScan()
        val a = adapter
        if (a == null || !a.isEnabled) { state = "Bluetooth unavailable or off"; return }
        val sc = a.bluetoothLeScanner ?: run { state = "BLE scanner unavailable"; return }
        devices.clear()
        detail = ""
        val cb = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                main.post {
                    if (scan !== this) return@post
                    val record = result.scanRecord
                    val addr = result.device.address
                    val previous = devices[addr]
                    val advertised = record?.deviceName.orEmpty()
                    val cachedName = runCatching { result.device.name }.getOrNull().orEmpty()
                    val name = advertised.ifBlank { cachedName.ifBlank { previous?.get("name")?.toString().orEmpty() } }
                    val ids = record?.manufacturerSpecificData
                    var vendor = false
                    if (ids != null) for (i in 0 until ids.size())
                        if (ids.keyAt(i) in 0x5a00..0x5aff) vendor = true
                    val serviceData = record?.serviceData?.keys?.any {
                        it.uuid.toString().startsWith("00005a", ignoreCase = true)
                    } == true
                    val known = vendor || serviceData || record?.serviceUuids?.any { it.uuid == serviceId } == true ||
                        name.startsWith("IOTBT", true) || name.startsWith("LEDnet", true) ||
                        name.startsWith("Controller", true) || name.startsWith("Zengge", true)
                    if (known || name.isNotBlank() || previous != null) devices[addr] = mapOf(
                        "address" to addr, "name" to name.ifBlank { "BLE light candidate" },
                        "rssi" to result.rssi, "candidate" to known,
                        "protocol" to if (name.startsWith("IOTBT", true) || serviceData ||
                            previous?.get("protocol") == "segment") "segment" else "symphony"
                    )
                }
            }
            override fun onScanFailed(errorCode: Int) {
                main.post { if (scan === this) { stopScan(); state = "Scan failed: $errorCode" } }
            }
        }
        scan = cb
        scanner = sc
        state = "Scanning"
        sc.startScan(null, ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), cb)
        main.postDelayed({ if (scan === cb) stopScan() }, 10000)
    }

    private fun disconnect() {
        connectGeneration++
        reconnectPending = false
        stopScan()
        val old = gatt
        gatt = null
        writer = null
        ready = false
        emptyDiscoveryRetried = false
        busy = false
        pending = null
        lastSent = null
        inFlight = null
        address = ""
        mtu = 23
        state = "Disconnected"
        try { old?.disconnect() } catch (_: Exception) {}
        try { old?.close() } catch (_: Exception) {}
    }

    private fun fail(connection: BluetoothGatt, message: String) {
        if (gatt !== connection) return
        lastColorResult = message
        val oldAddress = address
        disconnect()
        address = oldAddress
        state = message
        detail = "Connection released. Connect saved to retry."
        discoveryReport += "\nResult: " + message
    }

    private fun connect(a: String, p: String, explicit: Boolean) {
        if (closed || !BluetoothAdapter.checkBluetoothAddress(a) || p !in listOf("symphony", "segment")) return
        if (!permitted()) return
        if (gatt != null && address == a && protocol == p &&
            (ready || !explicit)) return
        if (!explicit && (reconnectPending || scan != null)) return
        val now = SystemClock.elapsedRealtime()
        if (!explicit && now - lastAttempt < 12000) return
        lastAttempt = now
        disconnect()
        val ad = adapter
        if (ad == null || !ad.isEnabled) { state = "Bluetooth unavailable or off"; return }
        address = a
        protocol = p
        state = "Connecting"
        detail = ""
        discoveryReport = "Device: " + Build.MANUFACTURER + " " + Build.MODEL + "\nAndroid SDK: " + Build.VERSION.SDK_INT + "\nController: " + a + "\nProtocol: " + p + "\nConnecting with TRANSPORT_LE"
        val generation = connectGeneration
        reconnectPending = true
        // Older vendor Bluetooth stacks need time to release a closed GATT
        // client before a fresh connection. Manual retry bypasses backoff.
        main.postDelayed({
            if (closed || generation != connectGeneration) return@postDelayed
            reconnectPending = false
            try {
                val dev = ad.getRemoteDevice(a)
                gatt = if (Build.VERSION.SDK_INT >= 23)
                    dev.connectGatt(activity.applicationContext, false, callback, BluetoothDevice.TRANSPORT_LE)
                else dev.connectGatt(activity.applicationContext, false, callback)
                val connection = gatt
                if (connection == null) {
                    state = "Connection could not start — retry"
                    pending = null
                } else main.postDelayed({
                    if (gatt === connection && !ready)
                        fail(connection, "Connection timed out")
                }, 15000)
            } catch (e: Exception) {
                state = "Connection failed — retry"
                detail = e.javaClass.simpleName + ": " + (e.message ?: "")
                pending = null
                discoveryReport += "\n" + detail
            }
        }, if (Build.VERSION.SDK_INT <= 29) 600L else 0L)
    }

    private val callback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            main.post {
                if (gatt !== g) return@post
                discoveryReport += "\nConnection callback: status=$status state=$newState"
                if (status != BluetoothGatt.GATT_SUCCESS || newState == BluetoothProfile.STATE_DISCONNECTED) {
                    fail(g, "Disconnected (GATT $status)"); return@post
                }
                if (newState == BluetoothProfile.STATE_CONNECTED) {
                    state = "Discovering services"
                    // Some older vendor BLE stacks report CONNECTED before
                    // their GATT database is ready. Leave modern Android alone.
                    if (Build.VERSION.SDK_INT <= 29) {
                        discoveryReport += "\nLegacy Android: wait 800 ms before discovery"
                        main.postDelayed({
                            if (gatt === g && !ready && !g.discoverServices())
                                fail(g, "Service discovery could not start")
                        }, 800L)
                    } else if (!g.discoverServices()) fail(g, "Service discovery could not start")
                }
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            main.post {
                if (gatt !== g) return@post
                val services = g.services
                discoveryReport += "\nDiscovery callback: status=$status service count=${services.size}"
                for (service in services) {
                    discoveryReport += "\nService ${service.uuid}"
                    for (characteristic in service.characteristics) {
                        discoveryReport += "\n  Characteristic ${characteristic.uuid} properties=0x${characteristic.properties.toString(16)}"
                    }
                }
                if (status != BluetoothGatt.GATT_SUCCESS) { fail(g, "Service discovery failed: $status"); return@post }
                if (services.isEmpty() && Build.VERSION.SDK_INT <= 29 && !emptyDiscoveryRetried) {
                    emptyDiscoveryRetried = true
                    state = "Rediscovering empty GATT database"
                    discoveryReport += "\nEmpty successful discovery: one delayed rediscovery"
                    main.postDelayed({
                        if (gatt === g && !ready && !g.discoverServices())
                            fail(g, "Service rediscovery could not start")
                    }, 1000L)
                    return@post
                }
                writer = services.asSequence().flatMap { it.characteristics.asSequence() }
                    .firstOrNull { it.uuid == writeId && it.properties and
                        (BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE) != 0 }
                if (writer == null) {
                    val found = services.any { service -> service.characteristics.any { it.uuid == writeId } }
                    fail(g, if (found) "FF01 found but not writable" else "FF01 missing from ${services.size} discovered services")
                    return@post
                }
                state = "Negotiating packet size"
                if (!g.requestMtu(185)) finishReady(g)
            }
        }

        override fun onMtuChanged(g: BluetoothGatt, newMtu: Int, status: Int) {
            main.post {
                if (gatt !== g) return@post
                discoveryReport += "\nMTU callback: status=$status mtu=$newMtu"
                if (status == BluetoothGatt.GATT_SUCCESS) mtu = newMtu
                finishReady(g)
            }
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            main.post {
                if (gatt !== g || c.uuid != writeId || !busy) return@post
                val completed = inFlight
                inFlight = null
                busy = false
                lastColorResult = "GATT write callback status=$status"
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    fail(g, "Color write failed: $status")
                } else {
                    lastSent = completed
                    detail = "Color command sent; confirm the light changed"
                    flush()
                }
            }
        }
    }

    private fun finishReady(g: BluetoothGatt) {
        if (gatt !== g) return
        val requiredMtu = if (protocol == "segment") 98 else 24
        if (mtu < requiredMtu) {
            fail(g, "MTU $mtu too small for $protocol (needs $requiredMtu)")
            return
        }
        ready = true
        state = "Connected"
        detail = "Ready for color test ($protocol, MTU $mtu)"
        discoveryReport += "\nResult: " + detail
        flush()
    }

    private fun packet(rgb: IntArray): ByteArray {
        val hsv = FloatArray(3)
        Color.RGBToHSV(rgb[0], rgb[1], rgb[2], hsv)
        val hs = (hsv[0].roundToInt().coerceIn(0,360) shl 7) or
            (hsv[1] * 100).roundToInt().coerceIn(0,100)
        // Brightness is an output ceiling. Preserve the RGB mix's value
        // so intermediate gradient/fade colors match the preview instead
        // of being forced to full value after HSV conversion.
        val v = (rgb[3] * hsv[2]).roundToInt().coerceIn(1,100)
        val payload = if (protocol == "segment") {
            // E1 03: 20 sections, one HSV entry per section. With no
            // gradient, preserve the original proven repeated-color packet.
            val gradient = rgb.size == 24
            val entries = ByteArray(80)
            for (i in 0 until 20) {
                val packed = if (gradient) {
                    val c = rgb[4+i]
                    Color.RGBToHSV((c shr 16) and 255, (c shr 8) and 255, c and 255, hsv)
                    (hsv[0].roundToInt().coerceIn(0,360) shl 7) or
                        (hsv[1] * 100).roundToInt().coerceIn(0,100)
                } else hs
                entries[i*4] = 0xa1.toByte()
                entries[i*4+1] = (packed shr 8).toByte()
                entries[i*4+2] = packed.toByte()
                val sectionValue = if (gradient)
                    (rgb[3] * hsv[2]).roundToInt().coerceIn(1,100)
                else v
                entries[i*4+3] = sectionValue.toByte()
            }
            byteArrayOf(0xe1.toByte(),3,0,20,0,0,20) + entries
        } else {
            // 3B A1 native fade, 24-bit big-endian in 10 ms units.
            val fade = rgb.getOrElse(4) { 50 }
            val b = byteArrayOf(0x3b,0xa1.toByte(),(hs shr 8).toByte(),hs.toByte(),
                v.toByte(),0,0,(fade shr 16).toByte(),(fade shr 8).toByte(),fade.toByte(),0,0,0)
            b[12] = b.take(12).sumOf { it.toInt() and 255 }.toByte()
            b
        }
        seq = (seq + 1) and 255
        return byteArrayOf(0,seq.toByte(),0x80.toByte(),0,0,payload.size.toByte(),
            (payload.size + 1).toByte(),0x0b) + payload
    }

    private fun flush() {
        val g = gatt ?: return
        val c = writer ?: return
        val rgb = pending ?: return
        if (!ready || busy) return
        if (lastSent?.contentEquals(rgb) == true) { pending = null; return }
        pending = null
        val bytes = packet(rgb)
        lastColorPacket = bytes
        lastColorResult = "Submitted to GATT; awaiting callback"
        if (bytes.size > mtu - 3) { fail(g, "Color packet exceeds MTU"); return }
        c.writeType = if (c.properties and BluetoothGattCharacteristic.PROPERTY_WRITE != 0)
            BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT else BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
        c.value = bytes
        busy = true
        inFlight = rgb
        try {
            if (!g.writeCharacteristic(c)) { fail(g, "Color write could not start"); return }
            main.postDelayed({
                if (gatt === g && busy && inFlight === rgb) {
                    fail(g, "Color write timed out")
                }
            }, 4000)
        } catch (e: Exception) {
            fail(g, "Color write error: " + e.javaClass.simpleName)
        }
    }

    fun close() { closed = true; disconnect(); main.removeCallbacksAndMessages(null) }
}

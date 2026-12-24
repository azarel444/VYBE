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
    private val notifyId = UUID.fromString("0000ff02-0000-1000-8000-00805f9b34fb")
    private val cccdId = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    private var productId = -1
    private var bleVersion = -1
    private var identitySource = "Unknown"
    private var stateReply = ""
    private var notifier: BluetoothGattCharacteristic? = null
    private var handshake = false
    private var queryWriting = false
    private var paletteNotifications = false
    private var skipStateQueryFor = ""
    private var fallbackReport = ""
    private var actualSections = -1
    private var ledsPerSection = -1
    private fun hex(bytes: ByteArray) = bytes.joinToString(" ") { "%02X".format(it.toInt() and 255) }
    private fun u(bytes: ByteArray, i: Int) = bytes[i].toInt() and 255
    private fun family(id: Int) = when (id) {
        121, 170, 173, 83, 86, 101, 103, 104, 105, 106, 107, 110, 119, 133, 171, 175, 181, 183, 184, 188, 193, 182, 242, 243, 520, 530, 533, 539, 556, 558, 559, 560, 563, 578, 602, 604, 609 -> "E1 segment"
        100, 197, 253, 134, 87, 88, 195, 132, 203, 224, 231, 232, 245, 252, 257, 519, 527, 528, 541, 552, 553, 554, 557, 576, 577, 579, 580, 586, 514 -> "E0 01 string lights"
        62 -> "E0 01 v3"
        194 -> "E0 02 curtain"
        else -> "Unverified"
    }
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
    // A saved connection is an intent, not the lifetime of one GATT client.
    // All retry and callback state is confined to the main handler.
    private var desiredColor: IntArray? = null
    private var closed = false
    private var reconnectPending = false
    private var connectGeneration = 0
    private var retryAttempt = 0
    private var nextRetryAt = 0L
    private var lastFailure = ""
    private val retryDelays = longArrayOf(1200L, 2500L, 5000L, 8000L, 12000L)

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
        "reconnecting" to reconnectPending,
        "retryInMs" to (if (reconnectPending) (nextRetryAt - SystemClock.elapsedRealtime()).coerceAtLeast(0L) else 0L),
        "devices" to devices.values.toList(), "productId" to productId, "bleVersion" to bleVersion,
        "controllerFamily" to family(productId), "actualSections" to actualSections, "ledsPerSection" to ledsPerSection,
        "discoveryReport" to (if (!includeColorDiagnostics) discoveryReport else
            discoveryReport + "\nController product ID: $productId ($identitySource); family: ${family(productId)}; BLE version: $bleVersion" +
                "\nController state: $stateReply\nReported sections: $actualSections; LEDs per section: $ledsPerSection" +
                "\nLatest color write: " + lastColorResult +
                (lastColorPacket?.let { packet ->
                    "\nLatest color packet: " + packet.joinToString(" ") { "%02X".format(it.toInt() and 255) } +
                        colorPacketDiagnostics(packet)
                } ?: "")
        )
    )

    // Decode both verified E1 palette formats only when diagnostics are requested.
    private fun colorPacketDiagnostics(packet: ByteArray): String {
        if (packet.isEmpty()) return ""
        val offset = if (u(packet,0) and 3 == 1) 9 else 8
        if (packet.size <= offset + 1 || u(packet,offset) != 0xe1) return ""
        val mode = u(packet,offset+1)
        val countOffset = when (mode) { 1 -> 14; 3 -> 6; else -> return "" }
        if (packet.size <= offset + countOffset) return ""
        val count = u(packet,offset+countOffset)
        val meta = if (mode == 1) "\nNative effect: " + u(packet,offset+4) +
            "; scene brightness: " + u(packet,offset+3) else ""
        return meta + "\nHSV entries (" + count + "): " +
            (0 until count).mapNotNull { index ->
                val i = offset + countOffset + 1 + index * 4
                if (i + 3 >= packet.size) null else {
                    val hs = (u(packet,i+1) shl 8) or u(packet,i+2)
                    "H=" + (hs shr 7) + " S=" + (hs and 127) + " V=" + u(packet,i+3)
                }
            }.joinToString(" | ")
    }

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
                // Silent and idempotent: the Flutter heartbeat restores saved
                // zones even while playback is paused or no palette is known.
                "ensureConnection" -> {
                    val a = call.argument<String>("address") ?: ""
                    val p = call.argument<String>("protocol") ?: "symphony"
                    if (permitted()) connect(a, p, false)
                    else if (a.isNotEmpty()) {
                        state = "Bluetooth permission required"
                        detail = "Use Connect saved to grant permission."
                    }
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
                    val rgb = if (p == "palette") {
                        val stops = segments?.takeIf { it.size in 1..6 } ?: listOf((base[0] shl 16) or (base[1] shl 8) or base[2])
                        val requested = call.argument<Int>("effect") ?: 0x66
                        // Single-color packet is exactly the captured mode; never run a one-color meteor.
                        val effect = if (stops.size > 1 && requested in listOf(0x65,0x66,2)) requested else 0x66
                        val speed = if (stops.size > 1) (call.argument<Int>("effectSpeed") ?: 80).coerceIn(1,100) else 80
                        base + intArrayOf(effect,speed) + stops.map { it and 0xffffff }.toIntArray()
                    }
                    else if (p == "segment" && segments?.size == 20)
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
                            // Retain the latest requested output across the
                            // loss of a GATT client, even if it was acknowledged.
                            desiredColor = rgb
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
        if (state == "Scanning") state = when {
            ready -> "Connected"
            reconnectPending -> "Reconnecting"
            gatt != null -> "Connecting"
            else -> "Scan complete"
        }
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
                        if (ids.keyAt(i) in 0x5a00..0x5cff || ids.keyAt(i) == 0x1102) vendor = true
                    val serviceEntry = record?.serviceData?.entries?.firstOrNull {
                        val uuid = it.key.uuid.toString().lowercase()
                        uuid.take(6) in setOf("00005a","00005b","00005c","00005d","00005e") && it.value.size in setOf(14,27)
                    }
                    val serviceData = serviceEntry != null
                    val manufacturer = if (ids == null) null else (0 until ids.size()).mapNotNull { i ->
                        if (ids.keyAt(i) in 0x5a00..0x5cff) ids.valueAt(i) else null
                    }.firstOrNull { it.size == 27 && u(it,1) in 1..15 }
                    val identity = serviceEntry?.value ?: if (previous?.get("identitySource") == "service data") null else manufacturer
                    val pid = identity?.let { (u(it,8) shl 8) or u(it,9) } ?: (previous?.get("productId") as? Int ?: -1)
                    val ver = identity?.let { u(it,1) } ?: (previous?.get("bleVersion") as? Int ?: -1)
                    val source = if (serviceEntry != null) "service data" else if (identity != null) "manufacturer data" else previous?.get("identitySource")?.toString() ?: "Unknown"
                    val known = vendor || serviceData || record?.serviceUuids?.any { it.uuid == serviceId } == true ||
                        name.startsWith("IOTBT", true) || name.startsWith("LEDnet", true) ||
                        name.startsWith("Controller", true) || name.startsWith("Zengge", true)
                    if (known || name.isNotBlank() || previous != null) devices[addr] = mapOf(
                        "address" to addr, "name" to name.ifBlank { "BLE light candidate" },
                        "rssi" to result.rssi, "candidate" to known,
                        "productId" to pid, "bleVersion" to ver, "identitySource" to source,
                        "advertisement" to (identity?.let { hex(it) } ?: previous?.get("advertisement")?.toString().orEmpty()),
                        "protocol" to if (pid == 173 || name.equals("IOTBT362", true)) "palette"
                        else if (name.startsWith("IOTBT", true) || serviceData ||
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

    // Release only the transport. Delayed callbacks from a closed client
    // must never affect its replacement. Keep the saved address and last
    // desired color until an explicit disconnect or controller change.
    private fun releaseGatt() {
        connectGeneration++
        reconnectPending = false
        nextRetryAt = 0L
        val old = gatt
        gatt = null
        writer = null
        notifier = null
        handshake = false
        queryWriting = false
        paletteNotifications = false
        actualSections = -1
        ledsPerSection = -1
        stateReply = ""
        ready = false
        emptyDiscoveryRetried = false
        busy = false
        pending = null
        lastSent = null
        inFlight = null
        mtu = 23
        try { old?.disconnect() } catch (_: Exception) {}
        try { old?.close() } catch (_: Exception) {}
    }

    private fun disconnect() {
        address = ""
        desiredColor = null
        retryAttempt = 0
        lastFailure = ""
        releaseGatt()
        stopScan()
        state = "Disconnected"
        detail = ""
    }

    private fun fail(connection: BluetoothGatt, message: String) {
        if (gatt !== connection) return
        lastColorResult = message
        retryAfterFailure(message)
    }

    private fun retryAfterFailure(message: String) {
        val failedPhase = state
        releaseGatt()
        lastFailure = "$message during $failedPhase"
        // Preserve the latest requested target, never just an older in-flight
        // fade step. A fresh client must resend it after service negotiation.
        pending = desiredColor
        state = message
        if (closed || address.isEmpty()) return
        val delay = retryDelays[retryAttempt.coerceAtMost(retryDelays.lastIndex)]
        retryAttempt = (retryAttempt + 1).coerceAtMost(retryDelays.size)
        detail = "Automatic reconnect in ${(delay + 999) / 1000}s."
        discoveryReport = (discoveryReport + "\nRecovery: $lastFailure; reconnect in ${delay}ms").takeLast(12000)
        scheduleAttempt(delay)
    }

    private fun scheduleAttempt(delayMs: Long) {
        if (closed || address.isEmpty() || gatt != null || reconnectPending) return
        val generation = connectGeneration
        reconnectPending = true
        nextRetryAt = SystemClock.elapsedRealtime() + delayMs
        main.postDelayed({
            if (closed || generation != connectGeneration || address.isEmpty()) return@postDelayed
            reconnectPending = false
            nextRetryAt = 0L
            // Never cancel a user's discovery scan just to reconnect a saved
            // device. Resume promptly once the scan ends.
            if (scan != null) {
                scheduleAttempt(750L)
                return@postDelayed
            }
            beginConnection()
        }, delayMs)
    }

    private fun connect(a: String, p: String, explicit: Boolean) {
        if (closed || !BluetoothAdapter.checkBluetoothAddress(a) || p !in listOf("symphony", "segment", "palette")) return
        if (!permitted() || (!explicit && scan != null)) return
        val sameTarget = address == a && protocol == p
        if (sameTarget && gatt != null) return
        if (sameTarget && reconnectPending && !explicit) return

        if (!sameTarget) {
            disconnect()
            address = a
            protocol = p
        } else if (explicit) {
            // Connect saved accelerates a waiting retry; it must not abort
            // an in-progress discovery or discard queued lighting output.
            releaseGatt()
            stopScan()
            retryAttempt = 0
        }
        pending = desiredColor
        state = "Connecting"
        detail = ""
        // Some vendor Bluetooth stacks need a short settle interval even
        // on recent Android releases before reopening a closed GATT client.
        scheduleAttempt(if (Build.VERSION.SDK_INT <= 29) 600L else 350L)
    }

    private fun beginConnection() {
        if (closed || address.isEmpty()) return
        val a = address
        val p = protocol
        if (!permitted()) {
            retryAfterFailure("Bluetooth permission required")
            return
        }
        val ad = runCatching { adapter?.takeIf { it.isEnabled } }.getOrNull()
        if (ad == null) {
            retryAfterFailure("Bluetooth unavailable or off")
            return
        }
        seq = 0
        val identity = devices[a]
        productId = identity?.get("productId") as? Int ?: -1
        bleVersion = identity?.get("bleVersion") as? Int ?: -1
        identitySource = identity?.get("identitySource")?.toString() ?: "Unknown"
        state = "Connecting"
        detail = if (lastFailure.isNotEmpty()) "Reconnecting to saved controller" else ""
        discoveryReport = "Device: " + Build.MANUFACTURER + " " + Build.MODEL + "\nAndroid SDK: " + Build.VERSION.SDK_INT + "\nController: " + a + "\nProtocol: " + p + "\nConnecting with TRANSPORT_LE"
        discoveryReport += "\nAdvertised identity: $productId, BLE $bleVersion, $identitySource; ${identity?.get("advertisement") ?: "not captured"}"
        if (lastFailure.isNotEmpty()) discoveryReport += "\nPrevious connection failure: $lastFailure"
        if (fallbackReport.isNotEmpty() && skipStateQueryFor == a) discoveryReport += "\nPrevious optional handshake: " + fallbackReport
        pending = desiredColor
        try {
            val dev = ad.getRemoteDevice(a)
            gatt = if (Build.VERSION.SDK_INT >= 23)
                dev.connectGatt(activity.applicationContext, false, callback, BluetoothDevice.TRANSPORT_LE)
            else dev.connectGatt(activity.applicationContext, false, callback)
            val connection = gatt
            if (connection == null) {
                retryAfterFailure("Connection could not start")
            } else main.postDelayed({
                if (gatt === connection && !ready)
                    fail(connection, "Connection timed out")
            }, 15000L)
        } catch (e: Exception) {
            retryAfterFailure("Connection failed: " + e.javaClass.simpleName + ": " + (e.message ?: ""))
        }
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
                    // Head-unit vendor BLE stacks may report CONNECTED before
                    // their GATT database is ready, including on Android 13.
                    val settle = if (Build.VERSION.SDK_INT <= 29) 800L else 350L
                    discoveryReport += "\nWait ${settle}ms before service discovery"
                    main.postDelayed({
                        if (gatt === g && !ready &&
                            !runCatching { g.discoverServices() }.getOrDefault(false))
                            fail(g, "Service discovery could not start")
                    }, settle)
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
                val ordered = if (protocol == "palette") services.sortedBy { if (it.uuid == serviceId) 0 else 1 } else services
                writer = ordered.asSequence().flatMap { it.characteristics.asSequence() }
                    .firstOrNull { it.uuid == writeId && it.properties and
                        (if (protocol == "palette") BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE else
                            (BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE)) != 0 }
                if (writer == null) {
                    val found = services.any { service -> service.characteristics.any { it.uuid == writeId } }
                    fail(g, if (found) "FF01 found but not writable" else "FF01 missing from ${services.size} discovered services")
                    return@post
                }
                notifier = writer?.service?.getCharacteristic(notifyId)
                    ?: ordered.asSequence().flatMap { it.characteristics.asSequence() }.firstOrNull { it.uuid == notifyId }
                state = "Negotiating packet size"
                if (!g.requestMtu(if (protocol == "palette" || bleVersion >= 8) 512 else 186)) startHandshake(g)
            }
        }

        override fun onMtuChanged(g: BluetoothGatt, newMtu: Int, status: Int) {
            main.post {
                if (gatt !== g) return@post
                discoveryReport += "\nMTU callback: status=$status mtu=$newMtu"
                if (status == BluetoothGatt.GATT_SUCCESS) mtu = newMtu
                startHandshake(g)
            }
        }

        override fun onDescriptorWrite(g: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) {
            main.post {
                if (gatt !== g || !handshake || descriptor.uuid != cccdId) return@post
                discoveryReport += "\nNotification subscription: GATT $status"
                if (status == BluetoothGatt.GATT_SUCCESS) {
                    paletteNotifications = protocol == "palette"
                    queryState(g)
                } else if (protocol == "palette") fallbackHandshake(g, "Notification subscription failed") else finishReady(g)
            }
        }

        override fun onCharacteristicChanged(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            val value = characteristic.value?.copyOf() ?: return
            main.post { if (gatt === g && characteristic.uuid == notifyId) receiveState(g,value) }
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            main.post {
                if (gatt !== g || c.uuid != writeId) return@post
                if (protocol == "palette" && paletteNotifications) {
                    // The captured controller acknowledges via FF02, not an ATT write response.
                    // A successful local write callback does not establish delivery.
                    if (status != BluetoothGatt.GATT_SUCCESS) {
                        if (handshake) fallbackHandshake(g, "State query submission failed: $status")
                        else if (busy) fail(g, "Palette write failed: $status")
                    }
                    return@post
                }
                if (queryWriting) {
                    queryWriting = false
                    discoveryReport += "\nRead-only state query write: GATT $status"
                    if (status != BluetoothGatt.GATT_SUCCESS || stateReply.isNotEmpty()) finishReady(g)
                    return@post
                }
                if (!busy) return@post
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

    private fun startHandshake(g: BluetoothGatt) {
        if (gatt !== g || ready || handshake) return
        // Restore the previously working legacy connection path. Optional
        // identification is never a prerequisite for lighting control.
        if ((protocol != "palette" && Build.VERSION.SDK_INT <= 29) || skipStateQueryFor == address) {
            discoveryReport += "\nOptional state handshake skipped; using saved protocol"
            finishReady(g); return
        }
        handshake = true
        state = "Reading controller identity"
        val n = notifier
        val descriptor = n?.getDescriptor(cccdId)
        if (n == null || descriptor == null || !g.setCharacteristicNotification(n,true)) {
            discoveryReport += "\nFF02 notification unavailable; preserving configured protocol"
            finishReady(g); return
        }
        descriptor.value = if (n.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY != 0)
            BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE else BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
        if (!g.writeDescriptor(descriptor)) { finishReady(g); return }
        main.postDelayed({ if (gatt === g && handshake && !queryWriting) fallbackHandshake(g, "Notification/state handshake timed out") }, 3500)
    }

    private fun queryState(g: BluetoothGatt) {
        if (gatt !== g || !handshake) return
        val c = writer ?: run { finishReady(g); return }
        // Read-only EA 81 query. Never change LED count, chip type or RGB order.
        val bytes = frame(if (protocol == "palette") byteArrayOf(0xea.toByte(),0x81.toByte())
            else byteArrayOf(0xea.toByte(),0x81.toByte(),0x8a.toByte(),0x8b.toByte()),0x0a)
        discoveryReport += "\nState query packet: " + hex(bytes)
        c.writeType = if (protocol == "palette") BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
            else if (c.properties and BluetoothGattCharacteristic.PROPERTY_WRITE != 0)
                BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT else BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
        c.value = bytes
        queryWriting = true
        if (!g.writeCharacteristic(c)) { queryWriting = false; finishReady(g); return }
        main.postDelayed({
            if (gatt === g && handshake) {
                if (queryWriting) { fallbackHandshake(g,"State query write timed out"); return@postDelayed }
                finishReady(g)
            }
        }, 2200)
    }

    private fun fallbackHandshake(g: BluetoothGatt, reason: String) {
        if (gatt !== g || ready) return
        skipStateQueryFor = address
        fallbackReport = reason + "\n" + discoveryReport
        // Do not reuse a GATT client with an outstanding write. Reconnect
        // without the optional handshake after the normal settle/backoff.
        retryAfterFailure(reason)
    }

    private fun receiveState(g: BluetoothGatt, bytes: ByteArray) {
        if (bytes.size < 8 || (u(bytes,0) and 0x40) != 0) return
        val start = if ((u(bytes,0) and 3) == 1) 9 else 8
        if (bytes.size < start+6 || u(bytes,start) != 0xea || u(bytes,start+1) != 0x81) return
        val payload = bytes.copyOfRange(start,bytes.size)
        productId = (u(payload,3) shl 8) or u(payload,4)
        identitySource = "EA 81 response"
        stateReply = hex(payload)
        if (protocol != "palette" && family(productId) == "E1 segment" && payload.size >= 19) {
            ledsPerSection = (u(payload,17) shl 8) or u(payload,18)
            actualSections = if (payload.size > 23) u(payload,23) else 1
        }
        if (protocol == "palette" && paletteNotifications) {
            // Each captured EA81 notification echoed its command sequence.
            if (u(bytes,1) != seq) return
            if (handshake) {
                queryWriting = false
                finishReady(g)
            } else if (busy) {
                lastSent = inFlight
                inFlight = null
                busy = false
                lastColorResult = "Controller acknowledged palette (FF02, sequence $seq)"
                detail = "Palette acknowledged; confirm physical lights"
                flush()
            }
            return
        }
        if (handshake && !queryWriting) finishReady(g)
    }

    private fun finishReady(g: BluetoothGatt) {
        if (gatt !== g || ready) return
        handshake = false
        queryWriting = false
        val requiredMtu = if (protocol == "palette") 38 else
            (if (protocol == "segment") 98 else 24) + if (bleVersion >= 8) 1 else 0
        if (mtu < requiredMtu) {
            fail(g, "MTU $mtu too small for $protocol (needs $requiredMtu)")
            return
        }
        ready = true
        state = "Connected"
        detail = "Ready for color test ($protocol, MTU $mtu)"
        discoveryReport += "\nResult: " + detail
        // Only reset backoff after a stable connection. Rapid connect/drop
        // loops must slow down rather than hammering a powered-down controller.
        main.postDelayed({
            if (gatt === g && ready) {
                retryAttempt = 0
                lastFailure = ""
            }
        }, 20000L)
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
        val payload = if (protocol == "palette") {
            // Captured Zengge E1 01 native palette mode (product 00AD).
            // Native scene brightness is independent of HSV entry value.
            // E1 01 format: observed modes 65/66; documented meteor mode 2.
            // Never send physical sections or controller configuration writes.
            val count = (rgb.size - 6).coerceIn(1,6)
            val entries = ByteArray(count * 4)
            for (i in 0 until count) {
                val c = rgb.getOrElse(6+i) { (rgb[0] shl 16) or (rgb[1] shl 8) or rgb[2] }
                Color.RGBToHSV((c shr 16) and 255, (c shr 8) and 255, c and 255, hsv)
                val packed = (hsv[0].roundToInt().coerceIn(0,360) shl 7) or
                    (hsv[1] * 100).roundToInt().coerceIn(0,100)
                entries[i*4] = 0xa1.toByte()
                entries[i*4+1] = (packed shr 8).toByte()
                entries[i*4+2] = packed.toByte()
                entries[i*4+3] = (100 * hsv[2]).roundToInt().coerceIn(0,100).toByte()
            }
            byteArrayOf(0xe1.toByte(),1,0,rgb[3].toByte(),rgb[4].toByte(),0,1,100,rgb[5].toByte(),0,0xa1.toByte(),0,0,0,count.toByte()) + entries
        } else if (protocol == "segment") {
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
        return frame(payload,0x0b)
    }

    private fun frame(payload: ByteArray, command: Int): ByteArray {
        seq = (seq + 1) and 255
        val size = payload.size
        return if (protocol != "palette" && bleVersion >= 8) byteArrayOf(1,seq.toByte(),0x80.toByte(),0,
            (size shr 8).toByte(),size.toByte(),((size+1) shr 8).toByte(),(size+1).toByte(),command.toByte()) + payload
        else byteArrayOf(0,seq.toByte(),0x80.toByte(),0,(size shr 8).toByte(),size.toByte(),(size+1).toByte(),command.toByte()) + payload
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
        c.writeType = if (protocol == "palette") BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
            else if (c.properties and BluetoothGattCharacteristic.PROPERTY_WRITE != 0)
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

package com.conjure.now_playing

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.AtomicFile
import java.io.File
import java.util.Date
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Local-only foreground hang watchdog. A worker checks independent Android
 * and Dart heartbeats. No sampling, disk writes or network on healthy ticks.
 * Java stacks cannot reveal the Dart isolate's executing Dart function.
 */
internal class FreezeWatchdog(context: Context) {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadScheduledExecutor { task ->
        Thread(task, "VYBE-freeze-watchdog").apply { isDaemon = true }
    }
    private val file = AtomicFile(File(app.filesDir, "vybe_last_freeze.txt"))
    private val pulsePending = AtomicBoolean(false)
    @Volatile private var foreground = false
    @Volatile private var stopped = false
    @Volatile private var resumedAt = 0L
    @Volatile private var nativeBeat = 0L
    @Volatile private var dartBeat = 0L
    @Volatile private var dartContext = "Waiting for Flutter heartbeat"
    @Volatile var nativePhase = "Idle / Android main loop"
    private var reported = false

    init {
        worker.scheduleWithFixedDelay({
            try { check() } catch (error: Exception) {
                android.util.Log.w("VybeFreeze", "Watchdog check failed", error)
            }
        }, 2, 2, TimeUnit.SECONDS)
    }

    fun resume() {
        val now = SystemClock.elapsedRealtime()
        resumedAt = now
        nativeBeat = now
        dartBeat = now
        foreground = true
    }

    fun pause() { foreground = false }

    fun heartbeat(context: String) {
        dartContext = context.take(1800)
        dartBeat = SystemClock.elapsedRealtime()
    }

    private fun check() {
        if (stopped || !foreground) { reported = false; return }
        val now = SystemClock.elapsedRealtime()
        // Only one pending main-thread probe. Never pile up callbacks.
        if (pulsePending.compareAndSet(false, true)) {
            val posted = main.post {
                nativeBeat = SystemClock.elapsedRealtime()
                pulsePending.set(false)
            }
            if (!posted) pulsePending.set(false)
        }
        // Startup/resume and ordinary frame stalls are not freeze reports.
        if (now - resumedAt < 12000) { reported = false; return }
        val mainAge = now - nativeBeat
        val dartAge = now - dartBeat
        if (mainAge < 7000 && dartAge < 10000) { reported = false; return }
        if (reported) return
        reported = true
        val report = buildString {
            appendLine("VYBE foreground freeze report")
            appendLine("Captured: " + Date())
            appendLine("Device: " + Build.MANUFACTURER + " " + Build.MODEL)
            appendLine("Android SDK: " + Build.VERSION.SDK_INT)
            appendLine("Process ID: " + android.os.Process.myPid())
            try {
                val info = app.packageManager.getPackageInfo(app.packageName, 0)
                appendLine("App version: " + info.versionName + " / " + info.versionCode)
            } catch (_: Exception) {}
            appendLine("Android main heartbeat age: ${mainAge} ms")
            appendLine("Flutter UI heartbeat age: ${dartAge} ms")
            appendLine("Classification: " + if (mainAge >= 7000)
                "Android main thread stalled (Flutter delivery may also stall)"
                else "Flutter heartbeat stalled while Android main thread responds")
            appendLine("Last native operation: " + nativePhase)
            appendLine("Last Flutter context (before stall): " + dartContext)
            val runtime = Runtime.getRuntime()
            appendLine("Java heap used/max bytes: " +
                (runtime.totalMemory() - runtime.freeMemory()) + "/" + runtime.maxMemory())
            appendLine("Native heap allocated bytes: " + android.os.Debug.getNativeHeapAllocatedSize())
            appendLine()
            appendLine("Android main thread stack:")
            Looper.getMainLooper().thread.stackTrace.take(70).forEach { appendLine("  at " + it) }
            appendLine()
            appendLine("Other selected Java thread stacks (not Dart stacks):")
            val threads = Thread.getAllStackTraces().entries.filter {
                val name = it.key.name.lowercase()
                it.key !== Looper.getMainLooper().thread &&
                    (name.contains("flutter") || name.contains("binder") ||
                     name.contains("vybe") || name.contains("render") ||
                     name.contains("pool") || name.contains("media"))
            }.take(12)
            for ((thread, stack) in threads) {
                appendLine(thread.name + " [" + thread.state + "]")
                stack.take(20).forEach { appendLine("  at " + it) }
            }
            appendLine("This is a sampled hang, not a confirmed crash or Dart stack trace.")
        }.take(30000)
        // Atomic commit on the worker so a later force-stop preserves it.
        var out: java.io.FileOutputStream? = null
        try {
            val stream = file.startWrite()
            out = stream
            stream.write(report.toByteArray(Charsets.UTF_8))
            file.finishWrite(stream)
            out = null
        } catch (error: Exception) {
            out?.let { file.failWrite(it) }
            android.util.Log.w("VybeFreeze", "Could not persist report", error)
        }
    }

    fun read(callback: (String) -> Unit) {
        if (stopped) { callback("Stability monitor unavailable."); return }
        worker.execute {
            val report = buildString {
                try {
                    appendLine(file.readFully().toString(Charsets.UTF_8))
                } catch (_: java.io.FileNotFoundException) {
                    appendLine("No foreground freeze captured yet.")
                } catch (error: Exception) {
                    appendLine("Could not read saved freeze: " + error.javaClass.simpleName)
                }
                appendLine()
                appendLine("Android process-exit history:")
                if (Build.VERSION.SDK_INT >= 30) {
                    try {
                        val am = app.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                        val exits = am.getHistoricalProcessExitReasons(app.packageName, 0, 6)
                        if (exits.isEmpty()) appendLine("No recorded exits.")
                        for (exit in exits) {
                            val reason = when (exit.reason) {
                                ApplicationExitInfo.REASON_ANR -> "ANR"
                                ApplicationExitInfo.REASON_CRASH -> "Java crash"
                                ApplicationExitInfo.REASON_CRASH_NATIVE -> "Native crash"
                                ApplicationExitInfo.REASON_LOW_MEMORY -> "Low memory"
                                ApplicationExitInfo.REASON_USER_REQUESTED -> "User requested / force-stop"
                                ApplicationExitInfo.REASON_SIGNALED -> "Signal"
                                else -> "Other (" + exit.reason + ")"
                            }
                            appendLine(Date(exit.timestamp).toString() + " — " + reason +
                                ", status=" + exit.status + ", PSS KB=" + exit.pss + ", RSS KB=" + exit.rss)
                        }
                        val anr = exits.firstOrNull { it.reason == ApplicationExitInfo.REASON_ANR }
                        if (anr != null) {
                            appendLine("Most recent recorded ANR trace: " + Date(anr.timestamp))
                            anr.traceInputStream?.use { input ->
                                val bytes = ByteArray(24000)
                                var count = 0
                                while (count < bytes.size) {
                                    val n = input.read(bytes, count, bytes.size - count)
                                    if (n <= 0) break
                                    count += n
                                }
                                appendLine(String(bytes, 0, count, Charsets.UTF_8))
                                if (count == bytes.size) appendLine("[Trace truncated]")
                            } ?: appendLine("Android retained no trace.")
                        }
                    } catch (error: Exception) {
                        appendLine("Exit history unavailable: " + error.javaClass.simpleName)
                    }
                } else appendLine("Android process-exit history requires Android 11 or newer.")
                appendLine("Reports remain on this device unless copied/shared by you.")
            }
            main.post { callback(report) }
        }
    }

    fun close() {
        stopped = true
        foreground = false
        worker.shutdown()
    }
}

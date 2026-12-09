package com.conjure.now_playing

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.util.Log

/** Recover an enabled but disconnected system listener; use authorized
 * MediaSession polling only while the listener is unavailable. */
object AutoLaunchRecovery {
    private val main = Handler(Looper.getMainLooper())
    private var app: Context? = null
    private var running = false
    private var lastRebind = -60000L
    private var lastLaunch = -60000L
    private var lastStatus = ""
    private data class Track(val key: String, val state: Int, val pos: Long,
        val duration: Long, val stamp: Long, val speed: Float, val pauseAt: Long,
        val skipping: Boolean)
    private val observed = mutableMapOf<String, Track>()

    fun hasAccess(context: Context): Boolean {
        val component = ComponentName(context, MediaListenerService::class.java)
        return Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners")
            ?.split(':')?.any { ComponentName.unflattenFromString(it) == component } == true
    }

    private fun trace(context: Context, source: String, detail: String) {
        val p = context.getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
        val date = java.text.SimpleDateFormat("MM-dd HH:mm:ss.SSS", java.util.Locale.US).format(java.util.Date())
        val line = "$date [$source] $detail"
        val old = p.getString("launch_diagnostics", "").orEmpty()
        p.edit().putString("launch_diagnostics",
            (old.lineSequence().filter { it.isNotBlank() }.toList() + line).takeLast(120).joinToString("\n")).apply()
        Log.d("VYBE-Launch",line)
    }

    fun start(context: Context) {
        val c = context.applicationContext
        main.post {
            app = c
            if (!running) {
                running = true
                main.post(check)
            }
        }
    }

    private fun status(c: Context, value: String) {
        if (lastStatus != value) {
            lastStatus = value
            trace(c,"recovery",value)
        }
    }

    fun requestReconnect(context: Context) {
        val c = context.applicationContext
        main.post {
            if (Build.VERSION.SDK_INT < 24 || !hasAccess(c) || MediaListenerService.instance != null) return@post
            val now = SystemClock.elapsedRealtime()
            if (now-lastRebind < 30000L) return@post
            lastRebind = now
            try {
                NotificationListenerService.requestRebind(ComponentName(c,MediaListenerService::class.java))
                trace(c,"recovery","Requested notification listener rebind")
            } catch (e: Exception) {
                trace(c,"recovery","Rebind request failed: ${e.javaClass.simpleName}")
            }
        }
    }

    private val check = object : Runnable {
        override fun run() {
            val c = app ?: run { running = false; return }
            val prefs = c.getSharedPreferences(PlayerFilter.PREFS,Context.MODE_PRIVATE)
            val enabled = prefs.getBoolean("openOnMusic",true)
            var delay = 8000L
            try {
                if (!enabled) {
                    observed.clear()
                    status(c,"Auto-launch disabled")
                } else if (!hasAccess(c)) {
                    observed.clear()
                    status(c,"Notification access not granted")
                } else if (MediaListenerService.instance != null) {
                    observed.clear()
                    status(c,"Notification listener connected; normal event detection active")
                } else {
                    delay = 2500L
                    requestReconnect(c)
                    status(c,"Notification listener disconnected; authorized MediaSession fallback active")
                    poll(c)
                }
            } catch (e: Exception) {
                status(c,"Fallback unavailable: ${e.javaClass.simpleName}")
            } finally {
                // This lightweight process-local check also runs while the
                // existing Connect foreground service keeps the app alive.
                main.postDelayed(this,delay)
            }
        }
    }

    private fun poll(c: Context) {
        val prefs = c.getSharedPreferences(PlayerFilter.PREFS,Context.MODE_PRIVATE)
        val mgr = c.getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager
        val sessions = mgr.getActiveSessions(ComponentName(c,MediaListenerService::class.java))
        val now = SystemClock.elapsedRealtime()
        val seen = HashSet<String>()
        for (session in sessions) {
            val pkg = session.packageName
            if (!seen.add(pkg)) continue
            val md = session.metadata
            val st = session.playbackState ?: continue
            if (!PlayerFilter.allowed(prefs,pkg,PlayerFilter.classify(c,pkg,md))) continue
            val title = md?.getString(MediaMetadata.METADATA_KEY_TITLE).orEmpty()
            val artist = md?.getString(MediaMetadata.METADATA_KEY_ARTIST).orEmpty()
            if (title.isBlank()) continue
            val key = "$title|$artist" // album metadata can arrive late; not a new song.
            val dur = md?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: 0L
            val playing = st.state == PlaybackState.STATE_PLAYING
            val paused = st.state == PlaybackState.STATE_PAUSED ||
                st.state == PlaybackState.STATE_STOPPED || st.state == PlaybackState.STATE_NONE
            val skip = st.state == PlaybackState.STATE_SKIPPING_TO_NEXT ||
                st.state == PlaybackState.STATE_SKIPPING_TO_PREVIOUS ||
                st.state == PlaybackState.STATE_SKIPPING_TO_QUEUE_ITEM
            val old = observed[pkg]
            val position = st.position.coerceAtLeast(0L)
            val pauseAt = if (paused && old?.state != st.state) now else old?.pauseAt ?: 0L
            val rememberedSkip = skip || (old?.skipping == true && !playing && now-old.stamp < 5000L)
            observed[pkg] = Track(key,st.state,position,dur,now,st.playbackSpeed,pauseAt,rememberedSkip)
            if (!playing || MainActivity.visible) continue
            val recent = now-st.lastPositionUpdateTime in 0L..5000L
            val nearStart = position in 0L..5000L && st.playbackSpeed > 0f
            val previousPos = old?.let { it.pos + if (it.state == PlaybackState.STATE_PLAYING)
                ((now-it.stamp)*it.speed).toLong() else 0L } ?: 0L
            val natural = old != null && old.duration > 0 && previousPos >= old.duration-4500L
            val changed = old != null && old.key != key
            val deliberate = changed && old != null && (old.skipping ||
                (old.duration > 0 && !natural))
            val resumed = old != null && (old.state == PlaybackState.STATE_PAUSED ||
                old.state == PlaybackState.STATE_STOPPED || old.state == PlaybackState.STATE_NONE)
            val grace = prefs.getInt("graceSec",0)*1000L
            val graceOk = old == null || old.pauseAt == 0L || now-old.pauseAt >= grace
            // Never open on a known natural next track. When duration is
            // missing, only an explicit skip or fresh play transition is safe.
            if (deliberate || (resumed && !natural && graceOk) ||
                (old == null && nearStart && recent)) {
                trace(c,pkg,"Fallback detected ${if (deliberate) "selected track" else "fresh playback"}")
                requestLaunch(c,pkg)
            }
        }
        observed.keys.retainAll(seen)
    }

    fun launchRemote(context: Context) {
        val c = context.applicationContext
        main.post {
            if (MediaListenerService.instance != null) {
                MediaListenerService.instance?.launchFromConnect()
            } else {
                requestReconnect(c)
                requestLaunch(c,"VYBE Connect")
            }
        }
    }

    private fun requestLaunch(c: Context, source: String) {
        val prefs = c.getSharedPreferences(PlayerFilter.PREFS,Context.MODE_PRIVATE)
        if (!prefs.getBoolean("openOnMusic",true)) return
        if (MainActivity.visible) return
        // Active guidance can only be verified using the connected listener.
        // Respect the user's navigation protection instead of guessing.
        if (prefs.getBoolean("avoidNav",true) &&
            (MediaListenerService.instance?.navActiveNow() != false)) {
            trace(c,source,"Fallback suppressed: navigation protection cannot be verified")
            return
        }
        val audio = c.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (audio.mode in listOf(AudioManager.MODE_IN_CALL,AudioManager.MODE_IN_COMMUNICATION,
                AudioManager.MODE_RINGTONE)) {
            trace(c,source,"Fallback suppressed: call")
            return
        }
        if (Build.VERSION.SDK_INT >= 23 && !Settings.canDrawOverlays(c)) {
            trace(c,source,"Fallback suppressed: overlay permission missing")
            return
        }
        val now = SystemClock.elapsedRealtime()
        if (now-lastLaunch < 3000L) return
        lastLaunch = now
        try {
            val intent = Intent(c,MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }
            trace(c,source,"Fallback requesting foreground (listener disconnected)")
            c.startActivity(intent)
            main.postDelayed({
                trace(c,source,if(MainActivity.visible) "Fallback foreground confirmed" else
                    "Fallback foreground not confirmed; Android may have blocked the launch")
            },1500L)
        } catch (e: Exception) {
            trace(c,source,"Fallback launch failed: ${e.javaClass.simpleName}: ${e.message}")
        }
    }
}

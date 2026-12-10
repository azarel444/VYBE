package com.conjure.now_playing

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.content.res.Configuration
import android.content.Intent
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Android only lets an app read other apps' media sessions if it owns an
 * enabled notification listener, so this service gives MainActivity that
 * permission.
 *
 * It also stays alive while notification access is on, even with the app
 * screen closed. That lets it open VYBE, and it hosts the Drive overlay.
 *
 * When VYBE opens by itself:
 *  - The person starts music, or picks or skips to another track. These all
 *    open VYBE.
 *  - A track that simply ends and rolls into the next one never does.
 *  - A short pause followed by play (a navigation voice prompt, say) never
 *    does. How short is a setting.
 *  - Only music players, unless video or navigation audio is switched on.
 *  - Never while navigation is guiding, during a call, or when VYBE is
 *    already on screen.
 */
class MediaListenerService : NotificationListenerService() {

    private class Watch(val c: MediaController, val cb: MediaController.Callback)

    /** What we last knew about a player's current track. */
    private class Snap(
        var key: String,
        var durationMs: Long,
        var posMs: Long,
        var stamp: Long,
        var speed: Float,
        var isPlaying: Boolean,
        var endedNaturally: Boolean = false,
    ) {
        /** Where the track is now, worked out from the last report. */
        fun estimate(now: Long): Long {
            var p = posMs
            if (isPlaying) p += ((now - stamp) * speed).toLong()
            if (durationMs > 0 && p > durationMs) p = durationMs
            return if (p < 0) 0 else p
        }
    }

    private var manager: MediaSessionManager? = null
    private var watches = ArrayList<Watch>()

    /** Packages that are playing right now, and when each last stopped. */
    private val playing = HashSet<String>()
    private val pausedAt = HashMap<String, Long>()
    private val snaps = HashMap<String, Snap>()
    private val userChangeAt = HashMap<String, Long>()
    private val endedAt = HashMap<String, Long>()
    private var lastLaunch = 0L
    private fun trace(pkg: String, detail: String) {
        val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
        val old = prefs.getString("launch_diagnostics", "") ?: ""
        val line = "${java.text.SimpleDateFormat("MM-dd HH:mm:ss.SSS", java.util.Locale.US).format(java.util.Date())} [$pkg] $detail"
        val lines = (old.lineSequence().filter { it.isNotBlank() }.toList() + line).takeLast(120)
        prefs.edit().putString("launch_diagnostics", lines.joinToString("\n")).apply()
        Log.d("VYBE-Launch", line)
    }

    private val main = Handler(Looper.getMainLooper())
    private var drive: DriveOverlay? = null
    private var navSeen = false
    private var lastArtKey = ""
    private var lastArt: android.graphics.Bitmap? = null

    private val autoClose = Runnable {
        if (drive?.running == true && !navigationNotificationActive()) stopDrive()
    }

    private val sessionsListener =
        MediaSessionManager.OnActiveSessionsChangedListener { list -> attach(list) }

    // Some music players skip tracks without a metadata-change callback.
    // Check the current media sessions while VYBE is off screen.
    private val missedTrackCheck = object : Runnable {
        override fun run() {
            if (instance !== this@MediaListenerService) return
            if (!MainActivity.visible) {
                try {
                    val component = ComponentName(
                        this@MediaListenerService, MediaListenerService::class.java)
                    manager?.getActiveSessions(component)?.let { attach(it) }
                    for (watch in watches.toList()) {
                        val c = watch.c
                        handleMetadata(c, c.metadata)
                        val state = c.playbackState
                        trackState(c, state)
                        handleState(c, state, false)
                    }
                } catch (e: Exception) {
                    Log.w("VYBE", "Missed-track check unavailable", e)
                }
            }
            main.postDelayed(this, 1800L)
        }
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        AutoLaunchRecovery.start(this)
        trace("service", "Notification listener connected; watching media sessions")
        drive = DriveOverlay(this).also {
            it.controllerProvider = { pickController() }
            it.onClose = { stopDrive() }
        }
        try {
            val m = getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager
            val cn = ComponentName(this, MediaListenerService::class.java)
            manager = m
            m.addOnActiveSessionsChangedListener(sessionsListener, cn)
            attach(m.getActiveSessions(cn))
        } catch (_: Exception) {
        }
        main.removeCallbacks(missedTrackCheck)
        main.postDelayed(missedTrackCheck, 1800L)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        // The service-hosted FlutterView has no Activity to recreate it on
        // rotation; explicitly resize its overlay window to current metrics.
        main.post { flutterProbe?.relayout() }
    }

    override fun onListenerDisconnected() {
        if (instance === this) instance = null
        trace("service", "Notification listener disconnected")
        main.removeCallbacks(missedTrackCheck)
        main.removeCallbacks(autoClose)
        bubble?.hide()
        bubble = null
        flutterProbe?.hide()
        flutterProbe = null
        drive?.stop()
        drive = null
        for (w in watches) {
            try {
                w.c.unregisterCallback(w.cb)
            } catch (_: Exception) {
            }
        }
        watches = ArrayList()
        playing.clear()
        try {
            manager?.removeOnActiveSessionsChangedListener(sessionsListener)
        } catch (_: Exception) {
        }
        super.onListenerDisconnected()
        AutoLaunchRecovery.start(this)
        AutoLaunchRecovery.requestReconnect(this)
    }

    // ------------------------------------------------------------ sessions

    /**
     * Called whenever the set of active sessions changes. A session that is
     * new to us is checked right away: a player that appears already playing
     * produces no state change, which used to make auto-open miss.
     */
    private fun attach(list: List<MediaController>?) {
        val now = SystemClock.elapsedRealtime()
        val keep = ArrayList<Watch>()
        val fresh = ArrayList<Watch>()
        for (c in list ?: emptyList()) {
            val existing = watches.firstOrNull { it.c.sessionToken == c.sessionToken }
            if (existing != null) {
                keep.add(existing)
                continue
            }
            val cb = object : MediaController.Callback() {
                override fun onPlaybackStateChanged(state: PlaybackState?) {
                    // Some players announce a skip explicitly; others only
                    // change their metadata while remaining in PLAYING.
                    when (state?.state) {
                        PlaybackState.STATE_SKIPPING_TO_NEXT,
                        PlaybackState.STATE_SKIPPING_TO_PREVIOUS,
                        PlaybackState.STATE_SKIPPING_TO_QUEUE_ITEM ->
                            userChangeAt[c.packageName] = SystemClock.elapsedRealtime()
                    }
                    // Read metadata before the new playback position overwrites
                    // the old track's end-position evidence. Also covers players
                    // that don't deliver a separate metadata callback.
                    trace(c.packageName, "state callback=${state?.state} pos=${state?.position}")
                    handleMetadata(c, c.metadata)
                    trackState(c, state)
                    handleState(c, state, true)
                    if (drive?.running == true) pushOverlay()
                }

                override fun onMetadataChanged(metadata: MediaMetadata?) {
                    trace(c.packageName, "metadata callback track=${keyOf(metadata)}")
                    handleMetadata(c, metadata)
                    if (drive?.running == true) pushOverlay()
                }
            }
            val w = Watch(c, cb)
            try {
                c.registerCallback(cb)
            } catch (_: Exception) {
                continue
            }
            keep.add(w)
            fresh.add(w)
        }
        for (old in watches) {
            if (keep.none { it.c.sessionToken == old.c.sessionToken }) {
                try {
                    old.c.unregisterCallback(old.cb)
                } catch (_: Exception) {
                }
                // The session went away: treat it as a stop.
                val pkg = old.c.packageName
                if (playing.remove(pkg)) pausedAt[pkg] = now
            }
        }
        watches = keep
        for (w in fresh) {
            remember(w.c)
            trace(w.c.packageName, "session attached state=${w.c.playbackState?.state} track=${keyOf(w.c.metadata)}")
            if (!snaps.containsKey(w.c.packageName)) {
                snaps[w.c.packageName] = newSnap(w.c, w.c.metadata)
            }
            handleState(w.c, w.c.playbackState, false)
            // Some players publish their PLAYING state after the session
            // appears, without delivering a callback to a newly registered
            // listener. Re-read the state briefly during session startup.
            val token = w.c.sessionToken
            for (delay in listOf(350L, 1000L, 2200L)) {
                main.postDelayed({
                    if (watches.any { it.c.sessionToken == token }) {
                        handleState(w.c, w.c.playbackState, false)
                    }
                }, delay)
            }
        }
        if (drive?.running == true) pushOverlay()
    }

    private fun remember(c: MediaController) {
        try {
            val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
            val kind = PlayerFilter.classify(this, c.packageName, c.metadata)
            PlayerFilter.remember(this, prefs, c.packageName, kind)
        } catch (_: Exception) {
        }
    }

    private fun keyOf(md: MediaMetadata?): String {
        if (md == null) return ""
        val t = md.getString(MediaMetadata.METADATA_KEY_TITLE) ?: ""
        val a = md.getString(MediaMetadata.METADATA_KEY_ARTIST)
            ?: md.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST) ?: ""
        val al = md.getString(MediaMetadata.METADATA_KEY_ALBUM) ?: ""
        return if (t.isEmpty() && a.isEmpty() && al.isEmpty()) "" else "$t|$a|$al"
    }

    private fun newSnap(c: MediaController, md: MediaMetadata?): Snap {
        val st = c.playbackState
        val now = SystemClock.elapsedRealtime()
        val lu = st?.lastPositionUpdateTime ?: 0L
        return Snap(
            key = keyOf(md),
            durationMs = md?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: 0L,
            posMs = maxOf(0L, st?.position ?: 0L),
            stamp = if (lu > 0L) lu else now,
            speed = st?.playbackSpeed ?: 1f,
            isPlaying = st?.state == PlaybackState.STATE_PLAYING,
        )
    }

    /**
     * Keeps the snapshot current, and notices when the position jumps back
     * from the very end of a track: that is a track finishing on its own.
     */
    private fun trackState(c: MediaController, st: PlaybackState?) {
        val s = snaps[c.packageName] ?: return
        if (st == null) return
        val now = SystemClock.elapsedRealtime()
        val newPos = st.position
        val explicitSkip = userChangeAt[c.packageName]?.let {
            now - it in 0L..4000L
        } == true
        if (s.durationMs > 0 && s.isPlaying && newPos >= 0L && !explicitSkip) {
            val est = s.estimate(now)
            if (est >= s.durationMs - END_WINDOW_MS && newPos < est - 5000L) {
                s.endedNaturally = true
                endedAt[c.packageName] = now
            }
        }
        s.posMs = if (newPos < 0) 0L else newPos
        s.stamp = if (st.lastPositionUpdateTime > 0L) st.lastPositionUpdateTime else now
        s.speed = st.playbackSpeed
        s.isPlaying = st.state == PlaybackState.STATE_PLAYING
    }

    /**
     * A different track is now loaded. If the old one had just run out, this
     * is the player rolling on by itself and VYBE stays put. Otherwise the
     * person picked or skipped to it, and VYBE opens.
     */
    private fun handleMetadata(c: MediaController, md: MediaMetadata?) {
        val pkg = c.packageName
        val now = SystemClock.elapsedRealtime()
        val key = keyOf(md)
        val dur = md?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: 0L
        val prev = snaps[pkg]
        if (prev == null) {
            snaps[pkg] = newSnap(c, md)
            return
        }
        if (key.isEmpty()) return // metadata is being cleared
        if (prev.key.isEmpty()) {
            prev.key = key; prev.durationMs = dur
            val current = c.playbackState
            if (current?.state == PlaybackState.STATE_PLAYING && current.position in 0L..5000L) {
                userChangeAt[pkg] = now
                launchVybe(c)
            }
            return
        }
        if (key == prev.key) {
            if (dur > 0) prev.durationMs = dur // the length often arrives late
            return
        }
        // A published SKIPPING state is stronger evidence of a deliberate
        // change than proximity to the previous song's end.
        val explicitSkip = userChangeAt[pkg]?.let {
            now - it in 0L..4000L
        } == true
        val ended = !explicitSkip && (
            prev.endedNaturally ||
                (prev.isPlaying && prev.durationMs > 0 &&
                    prev.estimate(now) >= prev.durationMs - END_WINDOW_MS)
            )
        trace(pkg, "track changed old=${prev.key} new=$key explicitSkip=$explicitSkip naturalEnd=$ended")
        prev.key = key
        prev.durationMs = dur
        prev.posMs = 0L
        prev.stamp = now
        prev.endedNaturally = false
        if (ended) {
            trace(pkg, "suppressed: natural progression")
            endedAt[pkg] = now
            userChangeAt.remove(pkg)
            return
        }

        // Deliberate selection/skip in players such as Samsung Music does
        // not necessarily change the PLAYING state. The changed track is
        // therefore the launch event, not a subsequent PLAYING transition.
        endedAt.remove(pkg)
        userChangeAt[pkg] = now
        val st = c.playbackState?.state
        val going = st == PlaybackState.STATE_PLAYING ||
            st == PlaybackState.STATE_BUFFERING ||
            st == PlaybackState.STATE_CONNECTING ||
            st == PlaybackState.STATE_SKIPPING_TO_NEXT ||
            st == PlaybackState.STATE_SKIPPING_TO_PREVIOUS ||
            st == PlaybackState.STATE_SKIPPING_TO_QUEUE_ITEM
        if (going && (explicitSkip || st == PlaybackState.STATE_PLAYING)) launchVybe(c)
        // When still paused, the next PLAYING event handles the launch.
    }

    /**
     * [live] is true for a state change reported by the player, and false
     * for the first look at a session we just discovered.
     */
    private fun handleState(c: MediaController, st: PlaybackState?, live: Boolean) {
        val pkg = c.packageName
        val now = SystemClock.elapsedRealtime()
        when (st?.state ?: PlaybackState.STATE_NONE) {
            PlaybackState.STATE_PLAYING -> {
                if (playing.add(pkg)) {
                    // A just-found session only counts as a fresh start if
                    // its state was set a moment ago. Otherwise the music has
                    // been going for a while (service restarted, say).
                    // Some players retain an older position timestamp when
                    // they start playing. For newly observed playback, use
                    // position near the beginning as additional evidence.
                    // Do not treat an already-running session as a new start.
                    val position = st?.position ?: -1L
                    val timestampRecent = st != null &&
                        now - st.lastPositionUpdateTime in 0L..5000L
                    val nearStart = position in 0L..4000L &&
                        (st?.playbackSpeed ?: 0f) > 0f
                    // A callback alone is not proof of a fresh play action:
                    // some players re-publish an old PLAYING state when a dormant
                    // session is reattached. Preserve explicit skips and real
                    // pause-to-play transitions even when the player reports an
                    // old position timestamp.
                    val resumed = pausedAt.containsKey(pkg)
                    val selected = userChangeAt[pkg]?.let {
                        now - it in 0L..10000L
                    } == true
                    // Polling must recognize a real observed pause-to-play
                    // transition too. Some car players publish no callbacks
                    // and retain stale timestamps even when starting a song.
                    val recent = timestampRecent || resumed || selected ||
                        (nearStart && (live || position in 0L..1800L))
                    trace(pkg, "PLAYING live=$live recent=$recent position=$position timestampRecent=$timestampRecent resumed=$resumed selected=$selected nearStart=$nearStart")
                    onStart(c, recent)
                }
            }
            PlaybackState.STATE_PAUSED,
            PlaybackState.STATE_STOPPED,
            PlaybackState.STATE_NONE,
            PlaybackState.STATE_ERROR -> {
                val wasPlaying = playing.remove(pkg)
                // A session first attached while paused is real evidence for
                // the subsequent PLAYING transition, even at mid-track with
                // a stale timestamp. Do not refresh this on every poll.
                if (wasPlaying || !pausedAt.containsKey(pkg)) pausedAt[pkg] = now
                if (wasPlaying) {
                    val s = snaps[pkg]
                    if (s != null && s.durationMs > 0 &&
                        (s.endedNaturally || s.estimate(now) >= s.durationMs - END_WINDOW_MS)
                    ) {
                        endedAt[pkg] = now
                    }
                }
            }
            else -> {
                // Buffering, connecting, skipping and so on: not a change.
            }
        }
    }

    private fun onStart(c: MediaController, recent: Boolean) {
        if (!recent) { trace(c.packageName, "suppressed: stale PLAYING"); return }
        val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
        val pkg = c.packageName
        val now = SystemClock.elapsedRealtime()

        // A deliberate selection overrides stale natural-end / pause
        // suppression from the previous track.
        val byPerson = userChangeAt[pkg]?.let { now - it in 0L..10000L } == true
        if (!byPerson) {
            val e = endedAt[pkg]
            if (e != null && now - e < 8000L) { trace(pkg, "suppressed: natural-end cooldown"); return }
            val graceMs = prefs.getInt("graceSec", 0) * 1000L
            val last = pausedAt[pkg]
            if (last != null && now - last < graceMs) { trace(pkg, "suppressed: pause grace"); return }
        }
        launchVybe(c)
    }

    private fun launchVybe(c: MediaController) {
        val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
        val pkg = c.packageName
        val kind = PlayerFilter.classify(this, pkg, c.metadata)
        if (!PlayerFilter.allowed(prefs, pkg, kind)) { trace(pkg, "blocked: player filter kind=$kind"); return }
        requestForeground(pkg, c)
    }

    // Remote playback does not require a working head-unit Bluetooth session.
    fun launchFromConnect() { requestForeground("VYBE Connect") }

    private fun requestForeground(pkg: String, source: MediaController? = null) {
        val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
        val now = SystemClock.elapsedRealtime()
        if (!prefs.getBoolean("openOnMusic", true)) { trace(pkg, "blocked: auto launch off"); return }
        if (MainActivity.visible) { trace(pkg, "skipped: VYBE visible"); return }
        if (prefs.getBoolean("avoidNav", true) && navigationActive(prefs)) { trace(pkg, "blocked: navigation"); return }
        if (inCall()) { trace(pkg, "blocked: call"); return }
        if (now - lastLaunch < 3000L) { trace(pkg, "blocked: launch cooldown"); return }
        val track = source?.let { keyOf(it.metadata) }
        lastLaunch = now
        try {
            val i = Intent(this, MainActivity::class.java)
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            trace(pkg, "attempting launch; overlayPermission=${android.os.Build.VERSION.SDK_INT < 23 || android.provider.Settings.canDrawOverlays(this)}")
            startActivity(i)
            trace(pkg, "startActivity returned (foreground not guaranteed)")
            userChangeAt.remove(pkg)
        } catch (error: Exception) {
            trace(pkg, "launch exception: ${error.message}")
            Log.w("VYBE", "Automatic launch rejected for $pkg", error)
        }
        main.postDelayed({
            if (instance !== this@MediaListenerService || lastLaunch != now) return@postDelayed
            if (MainActivity.visible) { trace(pkg, "foreground confirmed"); return@postDelayed }
            if (!prefs.getBoolean("openOnMusic", true) || inCall() ||
                (prefs.getBoolean("avoidNav", true) && navigationActive(prefs))) return@postDelayed
            // Local retries are limited to the same still-playing media session.
            // Remote launches remain one-shot because the service has no remote state.
            val current = source?.let { s -> watches.firstOrNull { it.c.sessionToken == s.sessionToken }?.c }
            if (current == null || track.isNullOrEmpty() || keyOf(current.metadata) != track ||
                current.playbackState?.state != PlaybackState.STATE_PLAYING ||
                !PlayerFilter.allowed(prefs, pkg, PlayerFilter.classify(this,pkg,current.metadata))) {
                trace(pkg, "foreground not confirmed; retry not eligible"); return@postDelayed
            }
            try {
                val launcher = packageManager.getLaunchIntentForPackage(packageName) ?: Intent(this,MainActivity::class.java)
                launcher.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
                trace(pkg, "foreground not confirmed; retrying once via launcher intent")
                startActivity(launcher)
            } catch (e: Exception) { trace(pkg,"foreground retry exception: ${e.message}") }
            main.postDelayed({ trace(pkg, if (MainActivity.visible) "foreground confirmed after retry" else "foreground still not confirmed") }, 1200L)
        }, 1200L)
    }

    // ----------------------------------------------------------- navigation

    private fun isNavNotification(sbn: StatusBarNotification, navPkg: String): Boolean {
        val n = sbn.notification
        val ongoing = (n.flags and Notification.FLAG_ONGOING_EVENT) != 0
        if (!ongoing) return false
        return n.category == "navigation" ||
            (navPkg.isNotEmpty() && sbn.packageName == navPkg) ||
            sbn.packageName in PlayerFilter.navApps
    }

    /**
     * Navigation apps show an ongoing notification while guiding. This looks
     * for one in the "navigation" category, or an ongoing one from the
     * navigation app the user picked in settings.
     */
    private fun navigationActive(prefs: android.content.SharedPreferences): Boolean {
        return try {
            val navPkg = prefs.getString("navPkg", "") ?: ""
            val list = activeNotifications ?: return false
            list.any { sbn -> isNavNotification(sbn, navPkg) }
        } catch (_: Exception) {
            false
        }
    }

    /** True while the navigation app shows its guidance notification. */
    fun navActiveNow(): Boolean = navigationNotificationActive()

    private var bubble: ReturnBubble? = null
    private var flutterProbe: FlutterDriveProbe? = null

    /**
     * Opt-in, diagnostic FlutterView overlay (hold the Return tab for 1.6 s).
     * Maps remains the foreground activity. This is deliberately not the full
     * Drive theme and never replaces the normal tap action.
     */
    fun showFlutterDriveProbe() {
        main.post {
            // The return tab is the explicit opt-in. On memory-constrained
            // head units Android may reclaim the hidden DriveActivity while
            // Maps stays in front. The Flutter overlay is service-hosted and
            // must not require that Activity to remain alive.
            if (bubble == null && !DriveActivity.alive) return@post
            val probe = flutterProbe ?: FlutterDriveProbe(
                this,
                ::hideFlutterDriveProbe,
                ::probeTrackSnapshot,
                ::probeArtworkSnapshot,
                ::probeTransport,
            ).also { flutterProbe = it }
            // Maps' directions are on the right in the tested layouts.
            // Keep the experimental music panel on the left; a legacy
            // driveSwap preference must not obscure the navigation area.
            if (probe.show()) {
                drive?.stop()
                bubble?.hide()
            }
        }
    }

    fun hideFlutterDriveProbe() {
        main.post {
            flutterProbe?.hide()
            // Restore the existing return tab even if Android reclaimed the
            // DriveActivity during the probe. Do not create a new tab after
            // an explicitly ended Drive session.
            if (bubble != null) bubble?.show()
            else if (DriveActivity.alive) showBubble()
        }
    }

    /** Activity-independent media bridge for the opt-in FlutterView test.
     * Keep this deliberately small: the production Drive screen still needs
     * its artwork, preferences, visualizer and Connect channels migrated.
     */
    /** Read only the same ongoing guidance notification used by native Drive.
     * This is a snapshot, not a background Maps activity or a location API.
     * Polling in the isolated Flutter probe also notices turn changes without
     * requiring a second notification listener or foreground transition.
     */
    private fun probeNavigationSnapshot(): Map<String, String> {
        return try {
            val navPkg = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
                .getString("navPkg", "") ?: ""
            val guidance = activeNotifications
                ?.firstOrNull { isNavNotification(it, navPkg) }
            val extras = guidance?.notification?.extras
            val title = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
            val detail = listOfNotNull(
                extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
                extras?.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString(),
            ).filter { it.isNotBlank() }.distinct().joinToString("  ·  ")
            mapOf("navTitle" to title, "navText" to detail)
        } catch (_: Exception) {
            mapOf("navTitle" to "", "navText" to "")
        }
    }

    private fun probeTrackSnapshot(): Map<String, Any?> {
        val controller = pickController() ?: return mapOf(
            "title" to "Nothing playing", "artist" to "", "playing" to false,
        ) + probeNavigationSnapshot()
        val md = controller.metadata
        val title = md?.getString(MediaMetadata.METADATA_KEY_TITLE) ?: ""
        val artist = md?.getString(MediaMetadata.METADATA_KEY_ARTIST)
            ?: md?.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST) ?: ""
        val album = md?.getString(MediaMetadata.METADATA_KEY_ALBUM) ?: ""
        val artUri = md?.getString(MediaMetadata.METADATA_KEY_ALBUM_ART_URI)
            ?: md?.getString(MediaMetadata.METADATA_KEY_ART_URI) ?: ""
        return mapOf(
            "title" to title,
            "artist" to artist,
            "playing" to (controller.playbackState?.state == PlaybackState.STATE_PLAYING),
            // The Dart probe only fetches bytes when the track/art source changes.
            "artKey" to listOf(controller.packageName, title, artist, album, artUri)
                .joinToString("\\u001f"),
        ) + probeNavigationSnapshot()
    }

    /** Probe-only, on-demand session artwork. Do not fetch network art or
     * replace the production local-artwork/fanart selection pipeline.
     * Keep the payload small for the low-memory ATOTO Flutter engine.
     */
    private fun probeArtworkSnapshot(): ByteArray? {
        val bitmap = MediaArt.bitmap(this, pickController()?.metadata) ?: return null
        val edge = maxOf(bitmap.width, bitmap.height)
        val scale = if (edge > 320) 320f / edge else 1f
        val scaled = if (scale < 1f) android.graphics.Bitmap.createScaledBitmap(
            bitmap,
            maxOf(1, (bitmap.width * scale).toInt()),
            maxOf(1, (bitmap.height * scale).toInt()),
            true,
        ) else bitmap
        return try {
            val output = java.io.ByteArrayOutputStream()
            if (scaled.compress(android.graphics.Bitmap.CompressFormat.JPEG, 78, output))
                output.toByteArray() else null
        } finally {
            if (scaled !== bitmap) scaled.recycle()
        }
    }

    private fun probeTransport(command: String): Boolean {
        val controller = pickController() ?: return false
        return try {
            when (command) {
                "previous" -> controller.transportControls.skipToPrevious()
                "next" -> controller.transportControls.skipToNext()
                "toggle" -> {
                    if (controller.playbackState?.state == PlaybackState.STATE_PLAYING)
                        controller.transportControls.pause()
                    else controller.transportControls.play()
                }
                else -> return false
            }
            true
        } catch (_: Exception) {
            false
        }
    }


    /** Shows the small "return to VYBE" button, if the Drive window exists. */
    fun showBubble() {
        main.post {
            if (!DriveActivity.alive || flutterProbe?.showing == true) return@post
            if (bubble == null) bubble = ReturnBubble(this)
            bubble?.show()
        }
    }

    fun hideBubble() {
        main.post { bubble?.hide() }
    }

    private fun navigationNotificationActive(): Boolean {
        val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
        return navigationActive(prefs)
    }

    private fun inCall(): Boolean {
        return try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            am.mode == AudioManager.MODE_IN_CALL ||
                am.mode == AudioManager.MODE_IN_COMMUNICATION ||
                am.mode == AudioManager.MODE_RINGTONE
        } catch (_: Exception) {
            false
        }
    }

    // -------------------------------------------------------- Drive overlay

    fun driveRunning(): Boolean = drive?.running == true

    fun startDrive(mapSafePreview: Boolean = false) {
        val d = drive ?: return
        val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
        navSeen = false
        main.removeCallbacks(autoClose)
        d.start(
            prefs.getBoolean("driveSwap", false),
            prefs.getFloat("driveCenter", 0.5f),
            prefs.getBoolean("driveControls", true),
            mapSafePreview,
        )
        d.setSuppressed(MainActivity.visible)
        pushOverlay()
        scanNavigation()
    }

    fun stopDrive() {
        main.removeCallbacks(autoClose)
        drive?.stop()
    }

    /** VYBE itself came on or off screen. The overlay steps aside for it. */
    fun vybeVisible(visible: Boolean) {
        drive?.setSuppressed(visible)
    }

    private fun pickController(): MediaController? {
        val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
        fun isMusic(c: MediaController) =
            PlayerFilter.classify(this, c.packageName, c.metadata) == PlayerFilter.Kind.MUSIC ||
                PlayerFilter.modeOf(prefs, c.packageName) == "allow"
        fun isPlaying(c: MediaController) = c.playbackState?.state == PlaybackState.STATE_PLAYING
        val list = watches.map { it.c }
        return list.firstOrNull { isMusic(it) && isPlaying(it) }
            ?: list.firstOrNull { isMusic(it) }
            ?: list.firstOrNull { isPlaying(it) }
            ?: list.firstOrNull()
    }

    private fun pushOverlay() {
        val d = drive ?: return
        val c = pickController()
        if (c == null) {
            d.update("Nothing playing", "", null, false)
            return
        }
        val md = c.metadata
        val title = md?.getString(MediaMetadata.METADATA_KEY_TITLE) ?: ""
        val artist = md?.getString(MediaMetadata.METADATA_KEY_ARTIST)
            ?: md?.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST) ?: ""
        val key = keyOf(md)
        if (key != lastArtKey) {
            lastArtKey = key
            lastArt = MediaArt.bitmap(this, md)
        }
        d.update(
            if (title.isEmpty()) "Nothing playing" else title,
            artist,
            lastArt,
            c.playbackState?.state == PlaybackState.STATE_PLAYING,
        )
    }

    /** Reads the guidance notification that is already showing, if any. */
    private fun scanNavigation() {
        try {
            val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
            val navPkg = prefs.getString("navPkg", "") ?: ""
            val list = activeNotifications ?: return
            val sbn = list.firstOrNull { isNavNotification(it, navPkg) }
            if (sbn != null) showDirections(sbn) else drive?.setDirections(null, null)
        } catch (_: Exception) {
        }
    }

    /**
     * The next turn comes from the text of the navigation app's own
     * notification. What it says depends on the app, so it is shown as is.
     */
    private fun showDirections(sbn: StatusBarNotification) {
        navSeen = true
        main.removeCallbacks(autoClose)
        val ex = sbn.notification.extras
        val title = ex?.getCharSequence(Notification.EXTRA_TITLE)?.toString()
        val text = listOfNotNull(
            ex?.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
            ex?.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString(),
        ).filter { it.isNotBlank() }.joinToString("  ·  ")
        drive?.setDirections(title, text)
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null || drive?.running != true) return
        val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
        if (isNavNotification(sbn, prefs.getString("navPkg", "") ?: "")) showDirections(sbn)
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        if (sbn == null || drive?.running != true) return
        val prefs = getSharedPreferences(PlayerFilter.PREFS, Context.MODE_PRIVATE)
        if (!isNavNotification(sbn, prefs.getString("navPkg", "") ?: "")) return
        if (navigationNotificationActive()) return
        drive?.setDirections(null, null)
        // Guidance ended. Close the overlay after a short wait, if asked to.
        if (navSeen && prefs.getBoolean("driveAutoClose", true)) {
            main.removeCallbacks(autoClose)
            main.postDelayed(autoClose, 20000L)
        }
    }

    companion object {
        /** The track counts as finished when this close to its end. */
        private const val END_WINDOW_MS = 4500L

        @Volatile
        var instance: MediaListenerService? = null
    }
}

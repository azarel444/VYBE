package com.conjure.now_playing

import android.content.Context
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

/** Silent local H.264 decoder. No WebView, no shader frame capture, no audio focus. */
class GoldenHourVideoHost(
    private val context: Context,
    private val registry: TextureRegistry
) {
    private val main = Handler(Looper.getMainLooper())
    private val sessions = mutableMapOf<Int, Session>()
    private var resumed = true
    private var closed = false

    private class Session(
        val texture: TextureRegistry.SurfaceTextureEntry,
        val surface: Surface,
        val player: MediaPlayer,
        var opening: MethodChannel.Result?
    ) {
        var prepared = false
        var desiredPlaying = false
        var speed = 1f
        var appliedSpeed = 1f
        var timeout: Runnable? = null
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<Int>("id")
        if (id == null || closed) {
            result.error("video", "Video host unavailable", null)
            return
        }
        when (call.method) {
            "create" -> {
                val asset = call.argument<String>("asset") ?: ""
                val scene = asset.removeSuffix("_landscape.mp4").removeSuffix("_portrait.mp4")
                if (scene !in setOf("golden_hour", "neon_ribbons", "club_stage", "lightstorm", "neon_club") ||
                    (asset != "${scene}_landscape.mp4" && asset != "${scene}_portrait.mp4")) {
                    result.error("video", "Unknown background asset", null)
                } else open(id, asset, result)
            }
            "control" -> {
                val s = sessions[id]
                if (s == null || !s.prepared) { result.success(false); return }
                s.desiredPlaying = call.argument<Boolean>("playing") == true
                s.speed = (call.argument<Double>("speed") ?: 1.0).toFloat().coerceIn(.25f, 1.54f)
                try { reconcile(s); result.success(true) }
                catch (e: Exception) { release(id, e.toString()); result.success(false) }
            }
            "status" -> result.success(sessions[id]?.prepared == true)
            "release" -> { release(id); result.success(null) }
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun open(id: Int, asset: String, result: MethodChannel.Result) {
        release(id)
        var entry: TextureRegistry.SurfaceTextureEntry? = null
        var surface: Surface? = null
        var player: MediaPlayer? = null
        try {
            val e = registry.createSurfaceTexture()
            entry = e
            val portrait = asset.endsWith("_portrait.mp4")
            e.surfaceTexture().setDefaultBufferSize(if (portrait) 720 else 1280, if (portrait) 1280 else 720)
            val output = Surface(e.surfaceTexture())
            surface = output
            val mp = MediaPlayer()
            player = mp
            val s = Session(e, output, mp, result)
            sessions[id] = s
            mp.setSurface(output)
            mp.setVolume(0f, 0f)
            mp.setOnPreparedListener {
                if (sessions[id] !== s) return@setOnPreparedListener
                try {
                    s.prepared = true
                    mp.isLooping = true
                    mp.setVolume(0f, 0f)
                    s.timeout?.let { main.removeCallbacks(it) }
                    s.timeout = null
                    val waiting = s.opening
                    s.opening = null
                    waiting?.success(mapOf("texture" to e.id()))
                } catch (ex: Exception) { release(id, ex.toString()) }
            }
            mp.setOnErrorListener { _, what, extra ->
                if (sessions[id] === s) release(id, "MediaPlayer error $what/$extra")
                true
            }
            context.assets.openFd("flutter_assets/assets/background_loops/$asset").use { afd ->
                mp.setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
            }
            val timeout = Runnable {
                if (sessions[id] === s && !s.prepared) release(id, "Video preparation timed out")
            }
            s.timeout = timeout
            main.postDelayed(timeout, 12000)
            mp.prepareAsync()
        } catch (ex: Exception) {
            if (sessions.containsKey(id)) release(id, ex.toString())
            else {
                try { player?.release() } catch (_: Exception) {}
                try { surface?.release() } catch (_: Exception) {}
                try { entry?.release() } catch (_: Exception) {}
                result.error("video", ex.toString(), null)
            }
        }
    }

    private fun reconcile(s: Session) {
        if (!s.prepared) return
        if (!resumed || !s.desiredPlaying) {
            if (s.player.isPlaying) s.player.pause()
            return
        }
        if (!s.player.isPlaying) s.player.start()
        if (Build.VERSION.SDK_INT >= 23 && s.appliedSpeed != s.speed) {
            s.player.playbackParams = s.player.playbackParams.setSpeed(s.speed)
            s.appliedSpeed = s.speed
        }
    }

    fun setHostResumed(value: Boolean) {
        resumed = value
        for ((id, s) in sessions.toMap()) {
            try { reconcile(s) } catch (e: Exception) { release(id, e.toString()) }
        }
    }

    private fun release(id: Int, reason: String = "Video released") {
        val s = sessions.remove(id) ?: return
        s.timeout?.let { main.removeCallbacks(it) }
        val waiting = s.opening
        s.opening = null
        try { s.player.release() } catch (_: Exception) {}
        try { s.surface.release() } catch (_: Exception) {}
        try { s.texture.release() } catch (_: Exception) {}
        waiting?.error("video", reason, null)
    }

    fun close() {
        closed = true
        for (id in sessions.keys.toList()) release(id)
    }
}

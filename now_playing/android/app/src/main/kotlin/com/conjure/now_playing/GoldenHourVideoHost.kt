package com.conjure.now_playing

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Surface
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.Executors

/**
 * Backgrounds are visual effects, never music players. Decode ONLY the H.264
 * video track onto a Flutter texture. No MediaPlayer, AudioTrack, audio
 * attributes, audio focus, media session, or audio route manipulation.
 * All codec/extractor operations run on one serial worker to prevent
 * multiple hardware decoders competing during scene/orientation changes.
 */
class GoldenHourVideoHost(
    private val context: Context,
    private val registry: TextureRegistry
) {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val sessions = mutableMapOf<Int, Session>()
    @Volatile private var resumed = true
    private var closed = false
    private val originalScenes = setOf("golden_hour", "neon_ribbons", "club_stage", "lightstorm", "neon_club",
        "electric_storm", "ocean_abyss", "prism", "lightshow", "lightshow_banks")
    private val extendedScenes = setOf(
        "liquid_chrome", "aurora", "deep_space",
        "ember", "hyperspace", "bioluminescence", "digital_rain"
    )

    private class Session(
        val texture: TextureRegistry.SurfaceTextureEntry,
        val surface: Surface,
        val asset: String,
        var opening: MethodChannel.Result?
    ) {
        @Volatile var cancelled = false
        @Volatile var prepared = false
        @Volatile var desiredPlaying = false
        @Volatile var speed = 1.0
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
                if ((scene !in originalScenes && scene !in extendedScenes) ||
                    (asset != "${scene}_landscape.mp4" && asset != "${scene}_portrait.mp4")) {
                    result.error("video", "Unknown background asset", null)
                } else open(id, asset, result)
            }
            "control" -> {
                val s = sessions[id]
                if (s == null || !s.prepared || s.cancelled) {
                    result.success(false); return
                }
                s.speed = (call.argument<Double>("speed") ?: 1.0).coerceIn(.25, 1.54)
                s.desiredPlaying = call.argument<Boolean>("playing") == true
                result.success(true)
            }
            "status" -> result.success(sessions[id]?.let { it.prepared && !it.cancelled } == true)
            "release" -> { release(id); result.success(null) }
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun open(id: Int, asset: String, result: MethodChannel.Result) {
        release(id)
        var entry: TextureRegistry.SurfaceTextureEntry? = null
        var surface: Surface? = null
        try {
            val e = registry.createSurfaceTexture()
            entry = e
            val portrait = asset.endsWith("_portrait.mp4")
            val scene = asset.removeSuffix("_landscape.mp4").removeSuffix("_portrait.mp4")
            val width = if (scene in extendedScenes) 960 else 1280
            val height = if (scene in extendedScenes) 540 else 720
            e.surfaceTexture().setDefaultBufferSize(if (portrait) height else width,
                if (portrait) width else height)
            val output = Surface(e.surfaceTexture())
            surface = output
            val s = Session(e, output, asset, result)
            sessions[id] = s
            val timeout = Runnable {
                if (sessions[id] === s && !s.prepared) release(id, "Video preparation timed out")
            }
            s.timeout = timeout
            main.postDelayed(timeout, 12000)
            worker.execute { decode(id, s) }
        } catch (e: Exception) {
            val s = sessions.remove(id)
            s?.timeout?.let { main.removeCallbacks(it) }
            try { surface?.release() } catch (_: Exception) {}
            try { entry?.release() } catch (_: Exception) {}
            result.error("video", e.toString(), null)
        }
    }

    private fun decode(id: Int, s: Session) {
        var extractor: MediaExtractor? = null
        var codec: MediaCodec? = null
        var failure: String? = null
        try {
            if (s.cancelled) return
            val ex = MediaExtractor()
            extractor = ex
            context.assets.openFd("flutter_assets/assets/background_loops/${s.asset}").use { afd ->
                ex.setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
            }
            val tracks = (0 until ex.trackCount).filter {
                ex.getTrackFormat(it).getString("mime")?.startsWith("video/") == true
            }
            require(tracks.size == 1) { "Expected exactly one video track" }
            val track = tracks.first()
            val format = ex.getTrackFormat(track)
            val mime = format.getString("mime") ?: error("Missing video MIME")
            require(mime == "video/avc") { "Unexpected background codec: $mime" }
            ex.selectTrack(track)
            val decoder = MediaCodec.createDecoderByType(mime)
            codec = decoder
            decoder.configure(format, s.surface, null, 0)
            decoder.start()
            if (s.cancelled) return
            main.post {
                if (sessions[id] === s && !s.cancelled) {
                    s.prepared = true
                    s.timeout?.let { main.removeCallbacks(it) }
                    s.timeout = null
                    val waiting = s.opening
                    s.opening = null
                    waiting?.success(mapOf("texture" to s.texture.id()))
                    Log.i("VYBE", "Video-only background ready: ${s.asset}")
                }
            }
            val info = MediaCodec.BufferInfo()
            var inputEnded = false
            var held = -1
            var rendered = false
            var previousPts = -1L
            var remainingUs = 0.0
            var lastNs = SystemClock.elapsedRealtimeNanos()
            while (!s.cancelled) {
                val nowNs = SystemClock.elapsedRealtimeNanos()
                val playing = resumed && s.desiredPlaying
                if (playing) {
                    remainingUs -= (nowNs-lastNs).coerceAtLeast(0L) / 1000.0 * s.speed
                }
                lastNs = nowNs
                // Produce one still frame even when animation speed is zero.
                // Once paused, keep that frame and stop feeding the decoder.
                if (!playing && rendered) {
                    remainingUs = remainingUs.coerceAtLeast(0.0)
                    Thread.sleep(20)
                    continue
                }
                if (!inputEnded) {
                    val index = decoder.dequeueInputBuffer(0)
                    if (index >= 0) {
                        val input = decoder.getInputBuffer(index) ?: error("No decoder input")
                        input.clear()
                        val size = ex.readSampleData(input, 0)
                        if (size < 0) {
                            decoder.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputEnded = true
                        } else {
                            decoder.queueInputBuffer(index, 0, size, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                if (held < 0) {
                    val index = decoder.dequeueOutputBuffer(info, 0)
                    if (index >= 0) {
                        held = index
                        if (info.size > 0 && previousPts >= 0) {
                            remainingUs += (info.presentationTimeUs-previousPts)
                                .coerceIn(0L, 100000L).toDouble()
                        }
                    }
                }
                if (held >= 0 && (!rendered || remainingUs <= 0.0 || info.size == 0)) {
                    val end = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                    val draw = info.size > 0
                    decoder.releaseOutputBuffer(held, draw)
                    held = -1
                    if (draw) {
                        previousPts = info.presentationTimeUs
                        rendered = true
                        // Bound catch-up after a long OS stall.
                        remainingUs = remainingUs.coerceAtLeast(-33333.0)
                    }
                    if (end) {
                        decoder.flush()
                        ex.seekTo(0, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                        inputEnded = false
                        previousPts = -1L
                        remainingUs += 1000000.0/30.0
                    }
                }
                Thread.sleep(if (held >= 0) 3 else 2)
            }
        } catch (e: Exception) {
            failure = e.toString()
            Log.w("VYBE", "Video-only decoder failed: ${s.asset}", e)
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
            try { extractor?.release() } catch (_: Exception) {}
            val reason = failure ?: "Video released"
            main.post {
                if (sessions[id] === s) release(id, reason)
                try { s.surface.release() } catch (_: Exception) {}
                try { s.texture.release() } catch (_: Exception) {}
            }
        }
    }

    fun setHostResumed(value: Boolean) { resumed = value }

    private fun release(id: Int, reason: String = "Video released") {
        val s = sessions.remove(id) ?: return
        s.cancelled = true
        s.prepared = false
        s.timeout?.let { main.removeCallbacks(it) }
        val waiting = s.opening
        s.opening = null
        waiting?.error("video", reason, null)
        // Worker releases codec first, then posts texture/surface disposal.
    }

    fun close() {
        closed = true
        for (id in sessions.keys.toList()) release(id)
        worker.shutdown()
    }
}

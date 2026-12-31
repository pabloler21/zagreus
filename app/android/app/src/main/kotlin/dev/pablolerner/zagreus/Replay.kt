package dev.pablolerner.zagreus

import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File

class Replay(private val textures: TextureRegistry) : MethodChannel.MethodCallHandler {
    private var player: MediaPlayer? = null
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var pending: MethodChannel.Result? = null

    fun close() {
        pending?.error("cancelled", "Playback cancelled", null)
        pending = null
        player?.release()
        player = null
        producer?.release()
        producer = null
    }

    private fun videoQuarterTurns(path: String): Int {
        val reader = MediaMetadataRetriever()
        try {
            reader.setDataSource(path)
            val degrees = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
            return (degrees?.toIntOrNull() ?: 0) / 90
        } finally {
            reader.release()
        }
    }

    private fun open(call: MethodCall, reply: MethodChannel.Result) {
        close()
        val path = requireNotNull(call.argument<String>("path"))
        require(File(path).isFile)
        val texture = textures.createSurfaceProducer()
        producer = texture
        // The pose track already uses display dimensions. Only raw buffers need correction.
        val turns = if (texture.handlesCropAndRotation()) 0 else videoQuarterTurns(path)
        val width = requireNotNull(call.argument<Int>("width"))
        val height = requireNotNull(call.argument<Int>("height"))
        if (turns % 2 == 0) texture.setSize(width, height) else texture.setSize(height, width)
        val video = MediaPlayer()
        player = video
        video.setDataSource(path)
        video.setVolume(0f, 0f)
        video.setSurface(texture.surface)
        texture.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
            override fun onSurfaceAvailable() {
                if (video === player) video.setSurface(texture.surface)
            }
            override fun onSurfaceCleanup() {
                if (video === player) video.setSurface(null)
            }
        })
        video.setOnPreparedListener {
            if (it === player) {
                it.seekTo(0)
                pending?.success(mapOf(
                    "id" to texture.id(),
                    "duration" to it.duration,
                    "quarterTurns" to turns,
                ))
                pending = null
            }
        }
        video.setOnCompletionListener {
            // Android can reset the clock while leaving the last frame on the surface.
            if (it === player) it.seekTo(0)
        }
        video.setOnErrorListener { failed, _, _ ->
            if (failed === player) close()
            true
        }
        video.prepareAsync()
        pending = reply
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            if (call.method == "open") return open(call, result)
            if (call.method == "close") {
                close()
                return result.success(null)
            }
            val video = checkNotNull(player)
            when (call.method) {
                "play" -> video.start()
                "pause" -> video.pause()
                "seek" -> {
                    val target = (call.arguments as Number).toInt().coerceIn(0, video.duration)
                    if (Build.VERSION.SDK_INT >= 26) {
                        video.seekTo(target.toLong(), MediaPlayer.SEEK_CLOSEST)
                    } else {
                        video.seekTo(target)
                    }
                }
                "position" -> return result.success(listOf(video.currentPosition, video.isPlaying))
                else -> return result.notImplemented()
            }
            result.success(null)
        } catch (_: Exception) {
            close()
            result.error("playback", "Cannot play this recording", null)
        }
    }
}

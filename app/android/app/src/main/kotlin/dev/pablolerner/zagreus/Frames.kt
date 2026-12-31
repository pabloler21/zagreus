package dev.pablolerner.zagreus

import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** One frame at a time, decoded off the UI thread. */
class Frames : MethodChannel.MethodCallHandler {
    private val queue = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var video: MediaMetadataRetriever? = null

    fun dispose() {
        queue.execute { close() }
        queue.shutdown()
    }

    private fun close() {
        val current = video
        video = null
        current?.release()
    }

    override fun onMethodCall(call: MethodCall, reply: MethodChannel.Result) {
        queue.execute {
            try {
                val value = when (call.method) {
                    "open" -> {
                        close()
                        val path = call.arguments as String
                        require(File(path).isFile)
                        val reader = MediaMetadataRetriever()
                        video = reader
                        reader.setDataSource(path)
                        requireNotNull(reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)).toInt()
                    }
                    "frame" -> {
                        val reader = checkNotNull(video)
                        val us = (call.arguments as Number).toLong() * 1000
                        val mode = MediaMetadataRetriever.OPTION_CLOSEST
                        val bitmap = if (Build.VERSION.SDK_INT >= 27) {
                            reader.getScaledFrameAtTime(us, mode, 640, 640)
                        } else {
                            reader.getFrameAtTime(us, mode)
                        }
                        bitmap?.let {
                            val width = it.width
                            val height = it.height
                            val pixels = IntArray(width * height)
                            it.getPixels(pixels, 0, width, 0, 0, width, height)
                            it.recycle()
                            val rgba = ByteArray(pixels.size * 4)
                            for ((i, color) in pixels.withIndex()) {
                                rgba[4*i] = (color shr 16).toByte()
                                rgba[4*i+1] = (color shr 8).toByte()
                                rgba[4*i+2] = color.toByte()
                                rgba[4*i+3] = 255.toByte()
                            }
                            listOf(width, height, rgba)
                        }
                    }
                    "close" -> { close(); null }
                    else -> throw IllegalArgumentException()
                }
                main.post { reply.success(value) }
            } catch (_: Exception) {
                runCatching { close() }
                main.post { reply.error("video", "Frame unavailable", null) }
            }
        }
    }
}

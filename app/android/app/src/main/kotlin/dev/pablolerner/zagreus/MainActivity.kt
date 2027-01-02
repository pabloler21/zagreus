package dev.pablolerner.zagreus

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var replay: Replay? = null
    private var frames: Frames? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        // Recordings outlive the app if the system kills it. Once per process: a second
        // activity must not delete the one that the first is still showing.
        if (!cleared) {
            cleared = true
            runCatching {
                cacheDir.listFiles()?.filter { it.isFile && it.extension == "mp4" }?.forEach { it.delete() }
            }
        }
        frames = Frames()
        MethodChannel(engine.dartExecutor.binaryMessenger, "zagreus/frames")
            .setMethodCallHandler(frames)
        replay = Replay(engine.renderer)
        MethodChannel(engine.dartExecutor.binaryMessenger, "zagreus/replay")
            .setMethodCallHandler(replay)
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        replay?.close()
        frames?.dispose()
        frames = null
        replay = null
        super.cleanUpFlutterEngine(engine)
    }

    private companion object {
        var cleared = false
    }
}

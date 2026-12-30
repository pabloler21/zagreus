package dev.pablolerner.zagreus

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var replay: Replay? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        replay = Replay(engine.renderer)
        MethodChannel(engine.dartExecutor.binaryMessenger, "zagreus/replay")
            .setMethodCallHandler(replay)
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        replay?.close()
        replay = null
        super.cleanUpFlutterEngine(engine)
    }
}

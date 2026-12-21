package dev.opencam.opencam

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var cameraPlugin: CameraPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val plugin = CameraPlugin(this, flutterEngine.renderer)
        cameraPlugin = plugin
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "opencam/camera")
            .setMethodCallHandler(plugin)
    }

    override fun onDestroy() {
        cameraPlugin?.stopCamera()
        super.onDestroy()
    }
}

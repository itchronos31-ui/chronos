package com.chronos.chronos_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var clockWifi: ClockWifi? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val wifi = ClockWifi(applicationContext)
        clockWifi = wifi
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chronos/clock_wifi")
            .setMethodCallHandler(wifi::handle)
    }

    override fun onDestroy() {
        clockWifi?.disconnect()
        super.onDestroy()
    }
}

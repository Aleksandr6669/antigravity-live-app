package com.antigravity.antigravity_live_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        const val TV_CHANNEL = "com.antigravity.live/tv"
        const val ACTION_BLUE_TOGGLE = "com.antigravity.live.BLUE_TOGGLE"
    }

    private var tvChannel: MethodChannel? = null
    private var blueReceiverRegistered = false

    private val blueReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == ACTION_BLUE_TOGGLE) {
                val fromBg = intent.getBooleanExtra("overlay_mode", false)
                tvChannel?.invokeMethod("blue_toggle", fromBg)
            }
        }
    }

    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.transparent

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        tvChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TV_CHANNEL)
        tvChannel?.setMethodCallHandler { call, result ->
            if (call.method == "minimize") {
                moveTaskToBack(true)
                result.success(null)
            } else if (call.method == "exit") {
                finishAndRemoveTask()
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        if (!blueReceiverRegistered) {
            val filter = IntentFilter(ACTION_BLUE_TOGGLE)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(blueReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(blueReceiver, filter)
            }
            blueReceiverRegistered = true
        }
        if (intent?.getBooleanExtra("blue_toggle", false) == true) {
            val fromBg = intent.getBooleanExtra("overlay_mode", false)
            tvChannel?.invokeMethod("blue_toggle", fromBg)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra("blue_toggle", false)) {
            val fromBg = intent.getBooleanExtra("overlay_mode", false)
            tvChannel?.invokeMethod("blue_toggle", fromBg)
        }
    }

    override fun onDestroy() {
        if (blueReceiverRegistered) {
            try { unregisterReceiver(blueReceiver) } catch (_: Exception) {}
            blueReceiverRegistered = false
        }
        super.onDestroy()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode == KeyEvent.KEYCODE_PROG_BLUE) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                tvChannel?.invokeMethod("blue_toggle", false)
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onBackPressed() {
        tvChannel?.invokeMethod("back", null)
        super.onBackPressed()
    }
}

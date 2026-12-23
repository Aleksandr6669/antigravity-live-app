package com.antigravity.antigravity_live_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        const val TV_CHANNEL = "com.antigravity.live/tv"
        const val ACTION_BLUE_DOWN = "com.antigravity.live.BLUE_DOWN"
        const val ACTION_BLUE_UP = "com.antigravity.live.BLUE_UP"
    }

    private var tvChannel: MethodChannel? = null
    private var blueReceiverRegistered = false

    private val blueReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                ACTION_BLUE_DOWN -> tvChannel?.invokeMethod("blue_down", null)
                ACTION_BLUE_UP -> tvChannel?.invokeMethod("blue_up", null)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        tvChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TV_CHANNEL)
        if (!blueReceiverRegistered) {
            val filter = IntentFilter().apply {
                addAction(ACTION_BLUE_DOWN)
                addAction(ACTION_BLUE_UP)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(blueReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(blueReceiver, filter)
            }
            blueReceiverRegistered = true
        }
        if (intent?.getBooleanExtra("blue_ptt", false) == true) {
            tvChannel?.invokeMethod("blue_down", null)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra("blue_ptt", false)) {
            tvChannel?.invokeMethod("blue_down", null)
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
                tvChannel?.invokeMethod("blue_down", null)
                return true
            }
            if (event.action == KeyEvent.ACTION_UP) {
                tvChannel?.invokeMethod("blue_up", null)
                return true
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

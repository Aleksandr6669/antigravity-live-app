package com.antigravity.antigravity_live_app

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent

class TvBlueKeyService : AccessibilityService() {
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}

    override fun onInterrupt() {}

    override fun onKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode == KeyEvent.KEYCODE_PROG_BLUE) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                val launch = Intent(this, MainActivity::class.java).apply {
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
                    )
                    putExtra("blue_toggle", true)
                    putExtra("overlay_mode", true)
                }
                startActivity(launch)
                sendBroadcast(
                    Intent(MainActivity.ACTION_BLUE_TOGGLE)
                        .setPackage(packageName)
                        .putExtra("overlay_mode", true)
                )
            }
            return true
        }
        return super.onKeyEvent(event)
    }
}

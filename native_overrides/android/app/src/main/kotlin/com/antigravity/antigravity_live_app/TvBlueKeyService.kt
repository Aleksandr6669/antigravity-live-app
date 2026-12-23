package com.antigravity.antigravity_live_app

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent

class TvBlueKeyService : AccessibilityService() {
    private var blueHeld = false

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}

    override fun onInterrupt() {}

    override fun onKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode == KeyEvent.KEYCODE_PROG_BLUE) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0 && !blueHeld) {
                blueHeld = true
                val launch = Intent(this, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                    putExtra("blue_ptt", true)
                }
                startActivity(launch)
                sendBroadcast(Intent(MainActivity.ACTION_BLUE_DOWN).setPackage(packageName))
                return true
            }
            if (event.action == KeyEvent.ACTION_UP && blueHeld) {
                blueHeld = false
                sendBroadcast(Intent(MainActivity.ACTION_BLUE_UP).setPackage(packageName))
                return true
            }
            return true
        }
        return super.onKeyEvent(event)
    }
}

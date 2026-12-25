package com.burpeebata.app

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val reminder = MorningReminder(applicationContext)
        // Android can restore the settings on a new phone without the schedule.
        if (reminder.isEnabled) reminder.schedule()

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.burpeebata.app/morning_reminder")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSettings" -> result.success(
                        mapOf(
                            "enabled" to reminder.isEnabled,
                            "hour" to reminder.wakeUpHour,
                            "minute" to reminder.wakeUpMinute,
                            "canNotify" to reminder.canNotify
                        )
                    )
                    "setEnabled" -> {
                        reminder.setEnabled(call.arguments as Boolean)
                        result.success(null)
                    }
                    "setWakeUpTime" -> {
                        reminder.setWakeUpTime(call.argument<Int>("hour")!!, call.argument<Int>("minute")!!)
                        result.success(null)
                    }
                    "requestPermission" -> requestNotificationPermission(reminder, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun requestNotificationPermission(reminder: MorningReminder, result: MethodChannel.Result) {
        val needsPrompt = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        if (!needsPrompt || pendingPermissionResult != null) {
            result.success(reminder.canNotify)
            return
        }
        pendingPermissionResult = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_PERMISSION_REQUEST)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST) {
            pendingPermissionResult?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            pendingPermissionResult = null
        }
    }

    private companion object {
        const val NOTIFICATION_PERMISSION_REQUEST = 7001
    }
}

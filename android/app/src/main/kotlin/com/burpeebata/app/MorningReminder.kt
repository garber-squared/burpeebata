package com.burpeebata.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import java.util.Calendar
import java.util.concurrent.TimeUnit

/** Settings, scheduling and display of the once-a-day reminder to exercise. */
class MorningReminder(private val context: Context) {

    private val prefs = context.getSharedPreferences("morning_reminder", Context.MODE_PRIVATE)

    val isEnabled: Boolean get() = prefs.getBoolean(KEY_ENABLED, false)
    val wakeUpHour: Int get() = prefs.getInt(KEY_HOUR, 6)
    val wakeUpMinute: Int get() = prefs.getInt(KEY_MINUTE, 0)
    val canNotify: Boolean get() = NotificationManagerCompat.from(context).areNotificationsEnabled()

    fun setEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_ENABLED, enabled).apply()
        if (enabled) schedule() else WorkManager.getInstance(context).cancelUniqueWork(WORK_NAME)
    }

    fun setWakeUpTime(hour: Int, minute: Int) {
        prefs.edit().putInt(KEY_HOUR, hour).putInt(KEY_MINUTE, minute).apply()
    }

    /** Safe to call repeatedly: an existing schedule is kept. WorkManager restores it after a reboot. */
    fun schedule() {
        val work = PeriodicWorkRequest.Builder(MorningReminderWorker::class.java, 15, TimeUnit.MINUTES)
            .setInitialDelay(1, TimeUnit.MINUTES)
            .build()
        WorkManager.getInstance(context)
            .enqueueUniquePeriodicWork(WORK_NAME, ExistingPeriodicWorkPolicy.KEEP, work)
    }

    fun showIfDue(now: Calendar = Calendar.getInstance()) {
        if (!isEnabled || !canNotify) return
        val morning = ReminderWindow.morningOf(now, wakeUpHour, wakeUpMinute) ?: return
        if (prefs.getString(KEY_LAST_SHOWN, null) == morning) return
        if (ReminderWindow.hasWorkoutSince(savedWorkouts(), morning)) return

        show()
        prefs.edit().putString(KEY_LAST_SHOWN, morning).commit()
    }

    /** Written by Flutter's shared_preferences plugin, which prefixes its keys with "flutter.". */
    private fun savedWorkouts(): String? =
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.workouts", null)

    private fun show() {
        val manager = NotificationManagerCompat.from(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "Morning reminder",
                    NotificationManager.IMPORTANCE_DEFAULT
                ).apply { description = "A daily reminder to do your burpees" }
            )
        }

        // Brings an open app forward without clearing it, so a running workout isn't lost.
        val openApp = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Time for your burpees!")
            .setContentText("Start the day with a workout")
            .setAutoCancel(true)
            .setContentIntent(openApp)
            .build()

        manager.notify(NOTIFICATION_ID, notification)
    }

    private companion object {
        const val KEY_ENABLED = "enabled"
        const val KEY_HOUR = "wake_up_hour"
        const val KEY_MINUTE = "wake_up_minute"
        const val KEY_LAST_SHOWN = "last_shown"
        const val WORK_NAME = "morning_reminder"
        const val CHANNEL_ID = "morning_reminder"
        const val NOTIFICATION_ID = 1
    }
}

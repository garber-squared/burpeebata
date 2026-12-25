package com.burpeebata.app

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters

class MorningReminderWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        MorningReminder(applicationContext).showIfDue()
        return Result.success()
    }
}

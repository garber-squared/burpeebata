package com.burpeebata.app

import java.util.Calendar
import java.util.Locale
import org.json.JSONArray
import org.json.JSONException

object ReminderWindow {
    private const val DURATION_HOURS = 4

    /**
     * The date (yyyy-mm-dd) of the reminder window containing [now], or null outside it.
     *
     * The window opens at wake-up time. One that runs past midnight keeps the date it
     * opened on, so it still counts as a single morning.
     */
    fun morningOf(now: Calendar, wakeUpHour: Int, wakeUpMinute: Int): String? {
        val start = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, wakeUpHour)
            set(Calendar.MINUTE, wakeUpMinute)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        if (now.before(start)) start.add(Calendar.DAY_OF_MONTH, -1)

        val end = (start.clone() as Calendar).apply { add(Calendar.HOUR_OF_DAY, DURATION_HOURS) }
        if (!now.before(end)) return null

        return String.format(
            Locale.ROOT, "%04d-%02d-%02d",
            start.get(Calendar.YEAR), start.get(Calendar.MONTH) + 1, start.get(Calendar.DAY_OF_MONTH)
        )
    }

    /**
     * Whether [workoutsJson], the list saved by StorageService in Dart, has a workout on or
     * after [day] (yyyy-mm-dd). One abandoned before finishing a set doesn't count.
     */
    fun hasWorkoutSince(workoutsJson: String?, day: String): Boolean {
        if (workoutsJson == null) return false
        return try {
            val workouts = JSONArray(workoutsJson)
            (0 until workouts.length()).map(workouts::getJSONObject).any {
                it.getInt("completedSets") > 0 && it.getString("date").take(10) >= day
            }
        } catch (e: JSONException) {
            false
        }
    }
}

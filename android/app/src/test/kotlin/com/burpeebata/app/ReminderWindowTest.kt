package com.burpeebata.app

import java.util.Calendar
import java.util.GregorianCalendar
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ReminderWindowTest {
    private fun at(day: Int, hour: Int, minute: Int) =
        GregorianCalendar(2026, Calendar.DECEMBER, day, hour, minute)

    @Test
    fun opensAtWakeUpTimeAndClosesFourHoursLater() {
        assertNull(ReminderWindow.morningOf(at(25, 6, 29), 6, 30))
        assertEquals("2026-12-25", ReminderWindow.morningOf(at(25, 6, 30), 6, 30))
        assertEquals("2026-12-25", ReminderWindow.morningOf(at(25, 10, 29), 6, 30))
        assertNull(ReminderWindow.morningOf(at(25, 10, 30), 6, 30))
    }

    @Test
    fun windowPastMidnightKeepsTheDateItOpenedOn() {
        assertEquals("2026-12-25", ReminderWindow.morningOf(at(25, 23, 0), 22, 0))
        assertEquals("2026-12-25", ReminderWindow.morningOf(at(26, 1, 59), 22, 0))
        assertNull(ReminderWindow.morningOf(at(26, 2, 0), 22, 0))
    }

    @Test
    fun datesArePaddedSoTheyCompareInOrder() {
        val now = GregorianCalendar(2027, Calendar.JANUARY, 5, 7, 0)
        assertEquals("2027-01-05", ReminderWindow.morningOf(now, 6, 0))
    }

    @Test
    fun findsAWorkoutOnTheSameDayOrLater() {
        val workouts = """[
            {"date":"2026-12-24T18:00:00.000","completedSets":7},
            {"date":"2026-12-25T05:40:12.345678","completedSets":3}
        ]"""
        assertTrue(ReminderWindow.hasWorkoutSince(workouts, "2026-12-25"))
        assertFalse(ReminderWindow.hasWorkoutSince(workouts, "2026-12-26"))
    }

    @Test
    fun ignoresAbandonedMissingAndUnreadableWorkouts() {
        val abandoned = """[{"date":"2026-12-25T05:40:12.345678","completedSets":0}]"""
        assertFalse(ReminderWindow.hasWorkoutSince(abandoned, "2026-12-25"))
        assertFalse(ReminderWindow.hasWorkoutSince(null, "2026-12-25"))
        assertFalse(ReminderWindow.hasWorkoutSince("not json", "2026-12-25"))
    }
}

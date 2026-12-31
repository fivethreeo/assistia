package no.assistia.android

import com.google.gson.Gson
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class ScheduleTest {
    @Test fun dragStepsDependOnElapsedTimeAndStopAtDayEdges() {
        assertEquals(615, dragTime(600, 1, 100))
        assertEquals(645, dragTime(615, 1, 800))
        assertEquals(585, dragTime(645, -1, 1800))
        assertEquals(1425, dragTime(1395, 2, 2000))
        assertEquals(0, dragTime(15, -3, 100))
    }

    private val gson = Gson()
    private val plan = gson.fromJson(File("../../server/seed.json").readText(), Plan::class.java)

    @Test fun newShiftUsesSavedTypeTimesWithoutChangingRoster() {
        val type = plan.types.first().copy(start = 465, end = 945)
        val saved = gson.fromJson(gson.toJson(plan.copy(types = listOf(type))), Plan::class.java)
        assertEquals("07:45–15:45", saved.types.first().shift().hours())
        assertEquals("10:00–22:00", saved.official(0).first().hours())
    }

    @Test fun overnightApprovalSurvivesSyncAndLeavesOfficialUntouched() {
        val original = plan.official(-1)
        val night = original.last()
        assertEquals("22:00–10:00 (+1)", night.hours())
        val split = night.split(240, "Sara", "Liv")!!
        assertEquals(listOf("Sara", "Liv"), split.map { it.person })
        assertTrue(split.last().nextDay)
        assertEquals(split.first().id, split.last().splitFrom)
        assertNull(night.split(600, null, "Liv"))
        val change = Change(author = "Liv", note = "", before = mapOf(-1 to original),
            after = mapOf(-1 to (original.dropLast(1) + split)))
        val pending = plan.copy(requests = listOf(change))
        assertEquals(original, pending.working(-1))
        val approved = pending.copy(requests = listOf(change.copy(status = APPROVED)), internalDays = change.after)
        val saved = gson.fromJson(gson.toJson(approved), Plan::class.java)
        assertEquals(original, saved.official(-1))
        assertEquals("Liv", saved.working(-1).last().person)
    }

    @Test fun draftStartsMidweekAndPreservesOtherExceptions() {
        val draft = plan.base.copy(id = uid(), start = 9).replace(2, emptyList())
        val published = plan.copy(scheduled = listOf(draft), exceptions = mapOf(8 to emptyList()))
        assertEquals(plan.base, published.active(8))
        assertTrue(published.official(9).isEmpty())
        assertEquals(setOf(8), published.exceptions.keys)
        assertEquals(plan.official(7), published.official(14))
    }
}

package no.assistia.android

import com.google.gson.Gson
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class ScheduleTest {
    private val gson = Gson()
    private val plan = gson.fromJson(File("src/main/assets/demo.json").readText(), Plan::class.java)

    @Test fun overnightApprovalSurvivesSyncAndLeavesOfficialUntouched() {
        val original = plan.official(-1)
        val night = original.last()
        assertEquals("22:00–10:00 (+1)", night.hours())
        val split = night.split(240, "Liv")!!
        assertTrue(split.last().nextDay)
        assertNull(night.split(600, "Liv"))
        val change = Change(author = "Liv", note = "", before = mapOf(-1 to original),
            after = mapOf(-1 to (original.dropLast(1) + split)))
        val pending = plan.copy(requests = listOf(change))
        assertEquals(original, pending.working(-1))
        val saved = gson.fromJson(gson.toJson(pending.decide(change, true)), Plan::class.java)
        assertEquals(original, saved.official(-1))
        assertEquals("Liv", saved.working(-1).last().person)
        val edited = saved.copy(exceptions = mapOf(-1 to emptyList())).reconcile()
        assertEquals(OUTDATED, edited.requests.single().status)
        assertTrue(edited.working(-1).isEmpty())
    }

    @Test fun draftStartsMidweekAndPreservesOtherExceptions() {
        val draft = plan.base.copy(id = uid(), start = 9).replace(2, emptyList())
        val changed = plan.copy(drafts = listOf(draft), exceptions = mapOf(8 to emptyList(), 9 to plan.official(0)))
        val published = changed.publish(draft, all = false, keep = false)
        assertEquals(plan.base, published.active(8))
        assertTrue(published.official(9).isEmpty())
        assertEquals(setOf(8), published.exceptions.keys)
        assertEquals(plan.official(7), published.official(14))
    }
}

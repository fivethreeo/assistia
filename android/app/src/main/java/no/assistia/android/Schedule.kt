package no.assistia.android

import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import java.util.UUID

private val epoch = LocalDate.of(2024, 1, 1)
fun today() = ChronoUnit.DAYS.between(epoch, LocalDate.now()).toInt()
fun monday(day: Int) = day - Math.floorMod(day, 7)
fun date(day: Int) = epoch.plusDays(day.toLong())
fun label(day: Int, pattern: String = "EEEE d. MMM yyyy"): String =
    date(day).format(DateTimeFormatter.ofPattern(pattern, Locale.forLanguageTag("nb-NO")))
fun clock(minutes: Int) = "%02d:%02d".format(Locale.ROOT, minutes / 60, minutes % 60)
fun uid() = UUID.randomUUID().toString().uppercase(Locale.ROOT)

data class ShiftType(val code: String, val name: String, val night: Boolean,
                     val start: Int = if (night) 1320 else 600, val end: Int = if (night) 600 else 1320) {
    fun shift() = Shift(code = code, start = start, end = end)
}

data class Shift(
    val id: String = uid(), val code: String, val person: String? = null,
    val start: Int, val end: Int, val nextDay: Boolean = false, val splitFrom: String? = null
) {
    fun hours() = (if (nextDay) "+1 " else "") + clock(start) + "–" + clock(end) +
        (if (end < start) " (+1)" else "")
    fun duration() = Math.floorMod(end - start, 1440)
    fun split(at: Int, first: String?, second: String?): List<Shift>? {
        if (Math.floorMod(at - start, 1440) !in 1 until duration()) return null
        return listOf(copy(end = at, person = first),
            copy(id = uid(), start = at, person = second, nextDay = nextDay || at < start, splitFrom = id))
    }
}

data class Rotation(val id: String = uid(), val name: String, val start: Int, val days: List<List<Shift>>) {
    fun slot(day: Int) = Math.floorMod(day - monday(start), days.size)
    fun replace(index: Int, shifts: List<Shift>) = copy(days = days.mapIndexed { i, old ->
        if (i == index) shifts else old
    })
}

const val PENDING = "Venter på svar"
const val APPROVED = "Godkjent"
const val OUTDATED = "Utgått"

data class Change(
    val id: String = uid(), val author: String, val note: String, val before: Map<Int, List<Shift>>,
    val after: Map<Int, List<Shift>>, val status: String = PENDING,
    val direct: Boolean = false, val official: Boolean = false, val revised: Boolean = false,
    val recipient: String? = null
) {
    fun summary() = when {
        status != APPROVED -> status
        official -> "Godkjent · offisiell turnus"
        direct -> "Direkte endring · kun internt"
        else -> "Godkjent · kun internt"
    }
}

data class Plan(
    val base: Rotation, val scheduled: List<Rotation>, val drafts: List<Rotation>,
    val exceptions: Map<Int, List<Shift>>, val requests: List<Change>, val internalDays: Map<Int, List<Shift>>,
    val people: List<String>, val types: List<ShiftType>, val colors: Map<String, Int>? = null,
    val swapPartners: List<String>? = null
) {
    fun active(day: Int) = scheduled.lastOrNull { it.start <= day } ?: base
    fun template(day: Int) = active(day).let { it.days[it.slot(day)] }
    fun official(day: Int) = exceptions[day] ?: template(day)
    fun working(day: Int) = internalDays[day] ?: official(day)
}

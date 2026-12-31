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

data class ShiftType(val code: String, val name: String, val night: Boolean) {
    fun shift() = Shift(code = code, start = if (night) 1320 else 600, end = if (night) 600 else 1320)
}

data class Shift(
    val id: String = uid(), val code: String, val person: String? = null,
    val start: Int, val end: Int, val nextDay: Boolean = false
) {
    fun hours() = (if (nextDay) "+1 " else "") + clock(start) + "–" + clock(end) +
        (if (end < start) " (+1)" else "")
    fun duration() = Math.floorMod(end - start, 1440)
    fun split(at: Int, second: String?): List<Shift>? {
        if (Math.floorMod(at - start, 1440) !in 1 until duration()) return null
        return listOf(copy(end = at), copy(id = uid(), start = at, person = second, nextDay = nextDay || at < start))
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
    val after: Map<Int, List<Shift>>, val status: String = PENDING
)

data class Plan(
    val base: Rotation, val scheduled: List<Rotation>, val drafts: List<Rotation>,
    val exceptions: Map<Int, List<Shift>>, val requests: List<Change>, val internalDays: Map<Int, List<Shift>>,
    val people: List<String>, val types: List<ShiftType>
) {
    fun active(day: Int) = scheduled.lastOrNull { it.start <= day } ?: base
    fun template(day: Int) = active(day).let { it.days[it.slot(day)] }
    fun official(day: Int) = exceptions[day] ?: template(day)
    fun working(day: Int) = internalDays[day] ?: official(day)

    fun replace(rotation: Rotation) = copy(
        base = if (base.id == rotation.id) rotation else base,
        scheduled = scheduled.map { if (it.id == rotation.id) rotation else it },
        drafts = drafts.map { if (it.id == rotation.id) rotation else it }
    )

    fun publish(draft: Rotation, all: Boolean, keep: Boolean): Plan {
        val remaining = drafts.filterNot { it.id == draft.id }
        val next = if (all) copy(base = draft, scheduled = emptyList(), drafts = remaining + base + scheduled)
        else copy(
            scheduled = (scheduled.filterNot { it.start == draft.start } + draft).sortedBy { it.start },
            drafts = remaining + scheduled.filter { it.start == draft.start }
        )
        return if (keep) next else next.copy(exceptions = exceptions.filterKeys { next.active(it).id != draft.id })
    }

    fun decide(request: Change, approve: Boolean): Plan {
        val status = if (approve) APPROVED else "Avslått"
        return copy(requests = requests.filterNot { it.id == request.id } + request.copy(status = status)).reconcile()
    }

    fun reconcile(): Plan {
        val changes = mutableMapOf<Int, List<Shift>>()
        fun matches(r: Change) = r.before.all { (day, shifts) -> (changes[day] ?: official(day)) == shifts }
        val processed = requests.map { r ->
            if (r.status != APPROVED) return@map r
            if (!matches(r)) return@map r.copy(status = OUTDATED)
            r.after.forEach { (day, shifts) ->
                if (shifts == official(day)) changes.remove(day) else changes[day] = shifts
            }
            r
        }
        return copy(internalDays = changes, requests = processed.map {
            if (it.status == PENDING && !matches(it)) it.copy(status = OUTDATED) else it
        })
    }

    fun editAll(transform: (Shift) -> Shift): Plan {
        fun Rotation.edit() = copy(days = days.map { it.map(transform) })
        fun Map<Int, List<Shift>>.edit() = mapValues { it.value.map(transform) }
        return copy(base = base.edit(), scheduled = scheduled.map { it.edit() }, drafts = drafts.map { it.edit() },
            exceptions = exceptions.edit(), requests = requests.map {
                it.copy(before = it.before.edit(), after = it.after.edit())
            })
    }
}

package no.assistia.android

import android.app.DatePickerDialog
import android.content.Intent
import android.os.Bundle
import androidx.fragment.app.FragmentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.temporal.ChronoUnit

class MainActivity : FragmentActivity() {
    val store by viewModels<Store>()
    private var active by mutableStateOf(false)

    override fun onResume() {
        super.onResume()
        active = true
    }

    override fun onPause() {
        active = false
        super.onPause()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) openInvite(intent)
        setContent {
            if (active && store.online && store.editors == 0) {
                LaunchedEffect(store) {
                    while (true) {
                        store.poll()
                        delay(if (store.syncPaused) 12000L else 3000L)
                    }
                }
            }
            MaterialTheme(colorScheme = lightColorScheme(primary = Color(0xff006b64),
                primaryContainer = Color(0xffc2f4e9), background = Color(0xfff5f8fa))) {
                Assistia(store)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        openInvite(intent)
    }

    private fun openInvite(intent: Intent) {
        if (intent.action == Intent.ACTION_VIEW) {
            val link = intent.dataString.orEmpty()
            store.invitation = if (inviteCode(link) == null) "" else link
            intent.data = null
        }
    }
}

private const val EPOCH_PAGE = 365000 / 7

@Composable
private fun Assistia(store: Store) {
    var tab by remember { mutableIntStateOf(0) }
    val weeks = rememberPagerState(initialPage = EPOCH_PAGE + monday(today()) / 7) { 2 * EPOCH_PAGE + 1 }
    var official by remember { mutableStateOf(false) }
    val tabs = listOf("Turnus", "Mine", "Bytter", "Innstillinger")
    if (!store.online) {
        Surface(Modifier.fillMaxSize()) {
            Column(Modifier.safeDrawingPadding().imePadding().verticalScroll(rememberScrollState()).padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Assistia", style = MaterialTheme.typography.headlineLarge)
                SignIn(store)
                if (store.busy) LinearProgressIndicator()
            }
        }
    } else Scaffold(bottomBar = {
        NavigationBar {
            tabs.forEachIndexed { i, title ->
                NavigationBarItem(selected = tab == i, onClick = { tab = i },
                    icon = { Text(listOf("▦", "◉", "⇄", "⚙")[i], style = MaterialTheme.typography.titleLarge) },
                    label = { Text(title) })
            }
        }
    }) { padding ->
        Column(Modifier.padding(padding).padding(horizontal = 16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                Text(tabs[tab], Modifier.weight(1f), style = MaterialTheme.typography.headlineSmall)
                Text(if (store.admin) "Administrator" else "Felles",
                    color = MaterialTheme.colorScheme.primary)
                if (store.online) TextButton(onClick = store::refresh, enabled = !store.busy) { Text("Oppdater") }
            }
            if (store.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            if (store.syncPaused) Text("Synkronisering satt på pause. Sjekk nettverk eller innlogging.",
                color = MaterialTheme.colorScheme.error)
            key(store.online, tab) {
                when (tab) {
                    0, 1 -> Week(store, tab == 1, weeks, official, { official = it }) { tab = 2 }
                    2 -> Requests(store)
                    else -> Settings(store)
                }
            }
        }
    }
    store.invitation?.let { link ->
        Panel("Invitasjon", { if (!store.busy) store.invitation = null }) {
            if (store.online) {
                Text("Logg ut før du bruker en invitasjon til en ny konto.")
                Button(onClick = store::logout, enabled = !store.busy) { Text("Logg ut") }
            } else key(link) { SignIn(store, link) }
        }
    }
    store.message?.let {
        AlertDialog(onDismissRequest = { store.message = null }, text = { Text(it) },
            confirmButton = { TextButton(onClick = { store.message = null }) { Text("OK") } })
    }
}

@Composable
fun Panel(title: String, close: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val store = (LocalActivity.current as MainActivity).store
    DisposableEffect(store) {
        store.editors++
        onDispose { store.editors-- }
    }
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false)) {
        Surface(Modifier.fillMaxSize()) {
            Column(Modifier.safeDrawingPadding().imePadding().padding(16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                    TextButton(onClick = close) { Text("Lukk") }
                }
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp),
                    content = content)
            }
        }
    }
}

@Composable
fun Choice(title: String, labels: List<String>, select: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(onClick = { open = true }) { Text("$title ▾") }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            labels.forEachIndexed { i, name ->
                DropdownMenuItem(text = { Text(name) }, onClick = { open = false; select(i) })
            }
        }
    }
}

@Composable
fun DateButton(day: Int, title: String = label(day), select: (Int) -> Unit) {
    val context = LocalContext.current
    val current = date(day)
    TextButton(onClick = {
        DatePickerDialog(context, { _, year, month, d ->
            select(ChronoUnit.DAYS.between(date(0), LocalDate.of(year, month + 1, d)).toInt())
        }, current.year, current.monthValue - 1, current.dayOfMonth).show()
    }) { Text(title) }
}

@Composable
fun ShiftLine(shift: Shift, plan: Plan, modifier: Modifier = Modifier) {
    val night = plan.types.firstOrNull { it.code == shift.code }?.night == true
    Row(modifier.fillMaxWidth().padding(vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        Text((if (night) "☾ " else "☀ ") + shift.code, Modifier.widthIn(min = 70.dp),
            color = if (night) Color(0xff424792) else Color(0xff8b5500))
        Text(shift.person ?: "Ledig", Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
        Text(shift.hours(), style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
fun SelectableShift(day: Int, shift: Shift, plan: Plan, selected: MutableMap<SwapPick, Shift>, enabled: Boolean = true) {
    val pick = SwapPick(day, shift.id)
    val chosen = pick in selected
    val accent = MaterialTheme.colorScheme.primary
    val highlight = if (chosen) Modifier.background(accent.copy(alpha = .12f)).border(2.dp, accent) else Modifier
    ShiftLine(shift, plan, highlight.alpha(if (enabled) 1f else .45f)
        .toggleable(value = chosen, enabled = enabled) {
            if (it) selected[pick] = shift else selected.remove(pick)
        })
}

@Composable
fun Replacement(store: Store, selected: Map<SwapPick, Shift>, scope: String, cancel: () -> Unit, apply: (String) -> Unit) {
    var review by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        TextButton(onClick = cancel) { Text("Avbryt") }
        Button(enabled = selected.isNotEmpty(), onClick = { review = true }) { Text("Erstatt assistent (${selected.size})") }
    }
    if (review) {
        var target by remember { mutableStateOf<String?>(null) }
        Panel("Erstatt assistent · $scope", { review = false }) {
            Choice(target?.ifEmpty { "Ledig" } ?: "Velg assistent", listOf("Ledig") + store.plan.people) {
                target = store.plan.people.getOrNull(it - 1).orEmpty()
            }
            selected.entries.sortedBy { it.key.day }.forEach { (pick, shift) ->
                val date = if (scope == "Utkast") "Uke ${pick.day / 7 + 1} · ${label(pick.day, "EEEE")}" else label(pick.day)
                Text("$date · ${shift.person ?: "Ledig"} · ${shift.code} ${shift.hours()}")
            }
            Button(enabled = !store.busy && target != null && selected.values.any { it.person.orEmpty() != target },
                onClick = { target?.let(apply) }) { Text("Bekreft · $scope") }
        }
    }
}

@Composable
private fun Week(store: Store, mine: Boolean, weeks: PagerState, official: Boolean, mode: (Boolean) -> Unit,
                 requests: () -> Unit) {
    val plan = store.plan
    val week = (weeks.currentPage - EPOCH_PAGE) * 7
    val scope = rememberCoroutineScope()
    fun navigate(day: Int) {
        val target = (EPOCH_PAGE + day / 7).coerceIn(0, weeks.pageCount - 1)
        scope.launch {
            if (kotlin.math.abs(target - weeks.currentPage) == 1) weeks.animateScrollToPage(target)
            else weeks.scrollToPage(target)
        }
    }
    var editing by remember { mutableStateOf<Int?>(null) }
    var swapping by remember(plan, official) { mutableStateOf(false) }
    var replacing by remember(plan, official) { mutableStateOf(false) }
    var reviewing by remember(plan, official) { mutableStateOf(false) }
    val selected = remember(plan, official) { mutableStateMapOf<SwapPick, Shift>() }
    val parties = (listOfNotNull(store.employee.takeUnless { store.admin }) +
        selected.values.map { it.person.orEmpty() }).distinct().sortedBy { it.isEmpty() }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
        FilterChip(selected = !official, onClick = { mode(false) }, label = { Text("Arbeidsplan") })
        FilterChip(selected = official, onClick = { mode(true) }, label = { Text("Offisiell") })
        TextButton(onClick = { navigate(monday(today())) }) { Text("I dag") }
    }
    if (store.admin) Text(if (official) "Redigerer offisiell turnus" else "Redigerer kun intern arbeidsplan",
        fontWeight = FontWeight.Bold, color = if (official) Color(0xff424792) else Color(0xff8b5500))
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        TextButton(onClick = { navigate(week - 7) }) { Text("‹ Uke") }
        DateButton(week, label(week, "d. MMM") + " – " + label(week + 6, "d. MMM yyyy")) { navigate(monday(it)) }
        TextButton(onClick = { navigate(week + 7) }) { Text("Uke ›") }
    }
    val rotation = plan.active(week)
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text("${rotation.name} · Uke ${rotation.slot(week) / 7 + 1} av ${rotation.days.size / 7}",
            Modifier.weight(1f), style = MaterialTheme.typography.labelLarge)
        if (!mine) {
            var exportWeek by rememberSaveable { mutableIntStateOf(week) }
            var exportOfficial by rememberSaveable { mutableStateOf(official) }
            val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/pdf")) { uri ->
                if (uri != null) store.exportPDF(uri, exportWeek, exportOfficial)
            }
            TextButton(enabled = !store.busy && !weeks.isScrollInProgress, onClick = {
                exportWeek = week
                exportOfficial = official
                val title = if (official) "Offisiell-turnus" else "Arbeidsplan"
                save.launch("$title-${date(week)}.pdf")
            }) { Text("PDF · 6 uker") }
        }
    }
    if (mine && !swapping) Choice(store.person ?: "Velg medarbeider", plan.people) { store.person = plan.people[it] }
    if (replacing) {
        fun finish() { selected.clear(); replacing = false; swapping = false }
        Replacement(store, selected, if (official) "Offisiell" else "Internt", ::finish) { target ->
            store.save(Edit("reassign", id = uid(), official = official, recipient = target,
                picks = selected.keys.toList()), ::finish)
        }
    } else if (swapping) {
        Text(if (selected.isEmpty()) {
            if (store.admin) "Velg vakter for to assistenter, eller bytt med Ledig" else "Trykk på egne vakter og en kollegas vakter"
        } else parties.joinToString(" ↔ ") { name -> "${name.ifEmpty { "Ledig" }}: ${selected.values.count { it.person.orEmpty() == name }}" })
        Row {
            TextButton(onClick = { selected.clear(); swapping = false }) { Text("Avbryt") }
            Button(enabled = parties.size == 2 && parties.all { name -> selected.values.any { it.person.orEmpty() == name } },
                onClick = { reviewing = true }) { Text("Se bytte (${selected.size})") }
        }
        if (reviewing) Panel("Bytt vakter", { reviewing = false }) {
            selected.entries.sortedBy { it.key.day }.forEach { (pick, shift) ->
                val destination = parties.first { it != shift.person.orEmpty() }
                Text("${shift.person ?: "Ledig"} → ${destination.ifEmpty { "Ledig" }}", fontWeight = FontWeight.Bold)
                Text("${label(pick.day)} · ${shift.code} ${shift.hours()}")
            }
            Button(enabled = !store.busy, onClick = {
                store.save(Edit("swap", id = uid(), original = parties.first(), official = official,
                    recipient = parties.last(), picks = selected.keys.toList())) {
                    reviewing = false
                    swapping = false
                    selected.clear()
                }
            }) { Text(if (!store.admin) "Send forespørsel" else if (official) "Bytt offisielt" else "Bytt internt") }
        }
    } else if (store.admin || store.employee != null) {
        val count = plan.requests.count { it.status == PENDING && (store.admin || it.recipient == store.employee) }
        Row {
            if (!official || store.admin) Button(onClick = { swapping = true }) { Text("Bytt vakter") }
            if (store.admin) TextButton(onClick = { swapping = true; replacing = true }) { Text("Erstatt assistent") }
        }
        if (mine) TextButton(onClick = requests) { Text("Forespørsler ($count)") }
    }
    HorizontalPager(state = weeks, modifier = Modifier.fillMaxSize(), pageSpacing = 16.dp,
        verticalAlignment = Alignment.Top) { page ->
        val start = (page - EPOCH_PAGE) * 7
        val days = (start..start + 6).associateWith { day ->
            (if (official) plan.official(day) else plan.working(day)).filter {
                swapping || !mine || (store.person != null && it.person == store.person)
            }
        }.filterValues { !mine || it.isNotEmpty() }
        if (days.isEmpty()) Text("Ingen vakter å vise", Modifier.padding(20.dp))
        else LazyColumn(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(vertical = 8.dp)) {
            items(days.keys.toList()) { day ->
                val internal = !official && plan.internalDays.containsKey(day)
                Card(Modifier.fillMaxWidth().clickable(enabled = !swapping && (!official || store.admin)) { editing = day },
                    colors = CardDefaults.cardColors(containerColor = when {
                        internal -> Color(0xffffedce)
                        day == today() -> MaterialTheme.colorScheme.primaryContainer
                        else -> Color.White
                    })) {
                    Column(Modifier.padding(12.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(label(day, "EEEE d. MMM"), fontWeight = FontWeight.Bold)
                            Text(when {
                                internal -> "Internt endret"
                                day in plan.exceptions -> "Datoendring"
                                swapping -> ""
                                store.admin -> if (official) "Rediger offisielt" else "Rediger internt"
                                !official -> "Foreslå"
                                else -> ""
                            }, color = MaterialTheme.colorScheme.primary)
                        }
                        if (plan.active(day).id != plan.active(start).id) Text(plan.active(day).name)
                        if (days.getValue(day).isEmpty()) Text("Ingen vakter")
                        days.getValue(day).forEach { shift ->
                            if (!swapping) ShiftLine(shift, plan)
                            else {
                                val owner = shift.person.orEmpty()
                                val enabled = (parties.size < 2 || owner in parties) &&
                                    (store.admin || (owner.isNotEmpty() && (owner == store.employee || owner in plan.swapPartners.orEmpty())))
                                SelectableShift(day, shift, plan, selected, replacing || enabled)
                            }
                        }
                    }
                }
            }
        }
    }
    editing?.let { day ->
        if (official) OfficialEditor(store, day) { editing = null }
        else Proposal(store, day) { editing = null }
    }
}

@Composable
private fun OfficialEditor(store: Store, day: Int, close: () -> Unit) {
    val plan = store.plan
    var repeating by remember { mutableStateOf(false) }
    var shifts by remember { mutableStateOf(plan.official(day)) }
    val original = if (repeating) plan.template(day) else plan.official(day)
    Panel(label(day), close) {
        val scope = if (repeating) "Offisiell · fast turnus" else "Offisiell · kun denne datoen"
        Text(scope, fontWeight = FontWeight.Bold, color = Color(0xff424792))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Switch(checked = repeating, enabled = shifts == original, onCheckedChange = {
                repeating = it
                shifts = if (it) plan.template(day) else plan.official(day)
            })
            Text(if (repeating) " Fast turnus · ${plan.active(day).name}" else " Kun denne datoen")
        }
        ShiftList(plan, shifts, scope) { shifts = it }
        Button(enabled = shifts != original && !store.busy, onClick = {
            store.save(Edit(if (repeating) "template" else "date", day = day, shifts = shifts), close)
        }) { Text(if (repeating) "Lagre fast turnus" else "Lagre offisielt") }
        if (!repeating && day in plan.exceptions) {
            TextButton(onClick = { store.save(Edit("reset", day = day), close) }) {
                Text("Gjenopprett fast turnus")
            }
        }
    }
}

@Composable
fun ShiftList(plan: Plan, shifts: List<Shift>, scope: String = "Utkast · ikke publisert", update: (List<Shift>) -> Unit) {
    var editing by remember { mutableStateOf<Shift?>(null) }
    shifts.forEach { shift ->
        Card(Modifier.clickable { editing = shift }) {
            Box(Modifier.padding(10.dp)) { ShiftLine(shift, plan) }
        }
    }
    OutlinedButton(onClick = { editing = plan.types.first().shift() }) { Text("+ Legg til vakt") }
    editing?.let { shift ->
        val existing = shift in shifts
        ShiftEditor(plan, shift, existing, scope, { editing = null }) { parts ->
            update(if (existing) shifts.flatMap { if (it.id == shift.id) parts else listOf(it) } else shifts + parts)
            editing = null
        }
    }
}

@Composable
private fun ShiftEditor(plan: Plan, initial: Shift, existing: Boolean, scope: String, close: () -> Unit, apply: (List<Shift>) -> Unit) {
    var shift by remember { mutableStateOf(initial) }
    var split by remember { mutableStateOf(false) }
    var cut by remember(shift.start, shift.end) { mutableIntStateOf((shift.start + shift.duration() / 2) % 1440) }
    var first by remember { mutableStateOf(shift.person) }
    var second by remember { mutableStateOf<String?>(null) }
    val parts = if (split) shift.split(cut, first, second) else listOf(shift)
    Panel("Vakt", close) {
        Text(scope, fontWeight = FontWeight.Bold)
        Choice(shift.code, plan.types.map { "${it.code} · ${it.name} · ${it.shift().hours()}" }) { i ->
            val defaults = plan.types.first { it.code == shift.code }
            val type = plan.types[i]
            shift = if (!shift.nextDay && shift.splitFrom == null && shift.start == defaults.start && shift.end == defaults.end)
                shift.copy(code = type.code, start = type.start, end = type.end) else shift.copy(code = type.code)
        }
        if (!split) Choice(shift.person ?: "Ledig", listOf("Ledig") + plan.people) {
            shift = shift.copy(person = plan.people.getOrNull(it - 1))
        }
        TimeSlider("Fra", shift.start) { shift = shift.copy(start = it) }
        TimeSlider("Til", shift.end) { shift = shift.copy(end = it) }
        FilterChip(shift.nextDay, { shift = shift.copy(nextDay = !shift.nextDay) }, { Text("Starter neste dag") })
        FilterChip(split, {
            if (!split) { first = shift.person; second = null }
            split = !split
        }, { Text("Del vakt") })
        if (split) {
            TimeSlider("Bytte", cut) { cut = it }
            Choice("Første del · ${first ?: "Ledig"}", listOf("Ledig") + plan.people) { first = plan.people.getOrNull(it - 1) }
            Choice("Andre del · ${second ?: "Ledig"}", listOf("Ledig") + plan.people) { second = plan.people.getOrNull(it - 1) }
        }
        if (parts == null || shift.duration() == 0) Text("Sjekk klokkeslettene.")
        else {
            parts.forEach { ShiftLine(it, plan) }
            Button(onClick = { apply(parts) }) { Text("Ferdig") }
        }
        if (existing) TextButton(onClick = { apply(emptyList()) }) { Text("Slett vakt") }
    }
}

@Composable
private fun Proposal(store: Store, first: Int, request: Change? = null, close: () -> Unit) {
    val plan = store.plan
    val direct = store.admin && request == null
    val author = request?.author ?: store.employee.orEmpty()
    var note by remember { mutableStateOf(request?.note.orEmpty()) }
    var changes by remember { mutableStateOf(request?.after ?: mapOf(first to plan.working(first))) }
    var resetDay by remember { mutableStateOf<Int?>(null) }
    val scope = if (direct) "Kun intern arbeidsplan" else "Forslag · ikke godkjent"
    Panel(if (request != null) "Rediger forslag" else scope, close) {
        Text(if (direct) "Lagres direkte i arbeidsplanen og historikken. Offisiell turnus endres ikke."
            else "Foreslått av $author. Ingen vakter endres før godkjenning.", fontWeight = FontWeight.Bold)
        OutlinedTextField(note, { note = it }, label = { Text("Kommentar") })
        changes.toSortedMap().forEach { (day, shifts) ->
            key(day) {
                Text(label(day), fontWeight = FontWeight.Bold)
                ShiftList(plan, shifts, scope) { changes = changes + (day to it) }
                if (shifts != plan.working(day)) {
                    TextButton(onClick = { changes = changes + (day to plan.working(day)) }) { Text("Angre denne dagen") }
                }
                if (direct && day in plan.internalDays) {
                    TextButton(onClick = { resetDay = day }) { Text("Tilbakestill til offisiell") }
                }
            }
        }
        DateButton(first + 1, "+ Legg til dato") { if (it !in changes) changes = changes + (it to plan.working(it)) }
        val after = changes.filter { (day, shifts) -> shifts != plan.working(day) }
        Button(enabled = after.isNotEmpty() && !store.busy, onClick = {
            store.propose(Change(id = request?.id ?: uid(), author = author, note = note,
                before = emptyMap(), after = after), request != null, close)
        }) { Text(if (direct) "Lagre internt" else if (request != null) "Lagre forslag" else "Send til godkjenning") }
        resetDay?.let { day ->
            AlertDialog(onDismissRequest = { resetDay = null }, title = { Text("Tilbakestill til offisiell turnus?") },
                text = { Text("Kun ${label(day)}. Andre datoer beholdes.") },
                confirmButton = {
                    Button(enabled = !store.busy, onClick = {
                        resetDay = null
                        store.save(Edit("resetInternal", id = uid(), day = day)) {
                            changes = changes + (day to store.plan.working(day))
                            if (changes.size == 1 && note.isEmpty()) close()
                        }
                    }) { Text("Tilbakestill") }
                }, dismissButton = { TextButton(onClick = { resetDay = null }) { Text("Avbryt") } })
        }
    }
}

@Composable
private fun Requests(store: Store) {
    val plan = store.plan
    var editing by remember { mutableStateOf<Change?>(null) }
    var confirming by remember { mutableStateOf<Change?>(null) }
    editing?.let { request ->
        Proposal(store, request.after.keys.min(), request) { editing = null }
    }
    confirming?.let { request ->
        AlertDialog(onDismissRequest = { confirming = null }, title = { Text("Endre offisiell turnus?") },
            text = { Text("Kun foreslåtte vakter på " + request.after.keys.sorted().joinToString { label(it) } +
                ". Fast turnus endres ikke.") },
            confirmButton = {
                Button(onClick = {
                    confirming = null
                    if (request == store.plan.requests.firstOrNull { it.id == request.id }) {
                        store.save(Edit("decision", id = request.id, approve = true, official = true))
                    } else store.message = "Forslaget er endret. Les det på nytt."
                }) { Text("Bekreft offisiell endring") }
            }, dismissButton = { TextButton(onClick = { confirming = null }) { Text("Avbryt") } })
    }
    if (plan.requests.isEmpty()) Text(if (store.admin) "Velg en dag i Arbeidsplan for å gjøre en intern endring."
        else "Velg en dag i Arbeidsplan for å foreslå et bytte.")
    LazyColumn(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        items(plan.requests.reversed().sortedBy { it.status != PENDING }, key = { it.id }) { r ->
            Card {
                Column(Modifier.fillMaxWidth().padding(12.dp)) {
                    val parties = r.recipient?.let { "${r.author} → ${it.ifEmpty { "Ledig" }}" } ?: r.author
                    Text("$parties · ${r.summary()}", fontWeight = FontWeight.Bold)
                    if (r.revised) Text("Forslaget er redigert.")
                    if (r.note.isNotBlank()) Text(r.note)
                    r.after.toSortedMap().forEach { (day, shifts) ->
                        Text(label(day) + " · Før")
                        r.before[day]?.forEach { ShiftLine(it, plan) }
                        Text(if (r.status == APPROVED) "Etter" else "Forslag", color = MaterialTheme.colorScheme.primary)
                        if (shifts.isEmpty()) Text("Ingen vakter")
                        shifts.forEach { ShiftLine(it, plan) }
                    }
                    if (r.recipient != null && r.recipient == store.employee && r.status == PENDING && !store.admin) {
                        Button(onClick = { store.save(Edit("answerSwap", id = r.id, approve = true)) }) {
                            Text("Godkjenn alle · kun internt")
                        }
                        TextButton(onClick = { store.save(Edit("answerSwap", id = r.id, approve = false)) }) { Text("Avslå") }
                    }
                    if (store.admin && r.status == PENDING) {
                        if (r.recipient == null) TextButton(onClick = { editing = r }) { Text("Rediger forslag") }
                        Button(onClick = { store.save(Edit("decision", id = r.id, approve = true, official = false)) }) {
                            Text("Godkjenn kun internt")
                        }
                        OutlinedButton(onClick = { confirming = r }) { Text("Godkjenn som offisiell") }
                        TextButton(onClick = { store.save(Edit("decision", id = r.id, approve = false)) }) { Text("Avslå") }
                    }
                }
            }
        }
    }
}

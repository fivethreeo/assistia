package no.assistia.android

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

@Composable
fun Settings(store: Store) {
    val plan = store.plan
    var draft by remember { mutableStateOf<Rotation?>(null) }
    var person by remember { mutableStateOf<String?>(null) }
    var type by remember { mutableStateOf<ShiftType?>(null) }
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).imePadding(),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(store.employee ?: "Felles turnus · Administrator")
        if (store.admin) InviteEmployee(store)
        ChangePassword(store)
        ForgetLogin()
        OutlinedButton(onClick = store::logout, enabled = !store.busy) { Text("Logg ut") }
        if (store.admin) {
            Text("Publiserte turnuser", fontWeight = FontWeight.Bold)
            (listOf(plan.base) + plan.scheduled).forEach { rotation ->
                Text("${rotation.name} · ${label(rotation.start)}")
                Row {
                    OutlinedButton(onClick = {
                        draft = rotation.copy(id = uid(), name = rotation.name + " – kopi", start = today())
                    }) { Text("Kopier til utkast") }
                    if (rotation != plan.base) TextButton(onClick = {
                        store.save(Edit("withdraw", id = rotation.id))
                    }) { Text("Til utkast") }
                }
            }
            Text("Utkast", fontWeight = FontWeight.Bold)
            plan.drafts.forEach { item -> TextButton(onClick = { draft = item }) { Text(item.name) } }
            OutlinedButton(onClick = {
                draft = Rotation(name = "Ny turnus", start = today(), days = List(7) { emptyList() })
            }) { Text("+ Nytt utkast") }
            Text("Medarbeidere", fontWeight = FontWeight.Bold)
            plan.people.forEach { p -> TextButton(onClick = { person = p }) { Text(p) } }
            OutlinedButton(onClick = { person = "" }) { Text("+ Ny medarbeider") }
            Text("Vakttyper", fontWeight = FontWeight.Bold)
            plan.types.forEach { t ->
                TextButton(onClick = { type = t }) { Text("${t.code} · ${t.name} · ${t.shift().hours()}") }
            }
            OutlinedButton(onClick = { type = ShiftType("", "", false) }) { Text("+ Ny vakttype") }
        }
    }
    draft?.let { Draft(store, it) { draft = null } }
    if (person != null || type != null) Entry(store, person, type) { person = null; type = null }
}

@Composable
private fun Entry(store: Store, original: String?, type: ShiftType?, close: () -> Unit) {
    val plan = store.plan
    var name by remember { mutableStateOf(type?.name ?: original.orEmpty()) }
    var code by remember { mutableStateOf(type?.code.orEmpty()) }
    var night by remember { mutableStateOf(type?.night ?: false) }
    var start by remember { mutableIntStateOf(type?.start ?: 600) }
    var end by remember { mutableIntStateOf(type?.end ?: 1320) }
    val colors = listOf("Blå", "Grønn", "Gul", "Rød", "Lilla", "Turkis", "Oransje", "Rosa")
    var color by remember { mutableIntStateOf(plan.colors?.get(original.orEmpty()) ?: (plan.people.size % colors.size)) }
    var confirm by remember { mutableStateOf(false) }
    val valid = name.isNotBlank() && if (type != null) start != end && code.isNotBlank() && plan.types.none {
        it != type && it.code.equals(code.trim(), true)
    } else plan.people.none { it != original && it.equals(name.trim(), true) }
    val canDelete = if (type == null) !original.isNullOrEmpty() else {
        val rotations = listOf(plan.base) + plan.scheduled + plan.drafts
        val days = rotations.flatMap { it.days } + plan.exceptions.values + plan.requests.flatMap { it.after.values }
        type.code.isNotBlank() && plan.types.size > 1 && days.none { shifts -> shifts.any { it.code == type.code } }
    }
    fun save(delete: Boolean) {
        val next = Edit(if (type == null) "person" else "type",
            original = (type?.code ?: original)?.takeIf { it.isNotEmpty() },
            name = name.trim(), code = code.trim(), night = night, delete = delete, color = if (type == null) color else null,
            start = type?.let { start }, end = type?.let { end })
        store.save(next, close)
    }
    Panel(if (type == null) "Medarbeider" else "Vakttype", close) {
        OutlinedTextField(name, { name = it }, label = { Text("Navn") })
        if (type != null) {
            OutlinedTextField(code, { code = it.uppercase() }, label = { Text("Kode") })
            FilterChip(night, {
                if (start == (if (night) 1320 else 600) && end == (if (night) 600 else 1320)) {
                    start = if (night) 600 else 1320
                    end = if (night) 1320 else 600
                }
                night = !night
            }, { Text(if (night) "Natt" else "Dag") })
            TimeSlider("Fra", start) { start = it }
            TimeSlider("Til", end) { end = it }
            Text(if (start == end) "Start og slutt må være ulike."
                else "Tidene gjelder bare nye vakter. Slutt før start betyr neste dag.")
        } else {
            Choice("Endringsfarge i PDF: ${colors[color]}", colors) { color = it }
        }
        Button(enabled = valid && !store.busy, onClick = { save(false) }) { Text("Lagre") }
        if (canDelete) TextButton(onClick = { if (confirm) save(true) else confirm = true }) {
            Text(if (!confirm) "Slett" else if (type == null) "Bekreft sletting av medarbeider og konto" else "Bekreft sletting")
        }
    }
}

@Composable
private fun Draft(store: Store, initial: Rotation, close: () -> Unit) {
    val plan = store.plan
    var item by remember { mutableStateOf(initial) }
    var week by remember { mutableIntStateOf(0) }
    var slot by remember { mutableStateOf<Int?>(null) }
    var publish by remember { mutableStateOf(false) }
    var replaceAll by remember { mutableStateOf(false) }
    var delete by remember { mutableStateOf(false) }
    var shrink by remember { mutableStateOf(false) }
    var replacing by remember { mutableStateOf(false) }
    val selected = remember { mutableStateMapOf<SwapPick, Shift>() }
    val weeks = item.days.size / 7
    Panel("Utkast", close) {
        OutlinedTextField(item.name, { item = item.copy(name = it) }, label = { Text("Navn") })
        DateButton(item.start, "Start: ${label(item.start)}") { item = item.copy(start = it) }
        Row(verticalAlignment = Alignment.CenterVertically) {
            OutlinedButton(enabled = !replacing && weeks > 1, onClick = { shrink = true }) { Text("−") }
            Text(" $weeks uker ")
            OutlinedButton(enabled = !replacing && weeks < 52, onClick = {
                item = item.copy(days = item.days + List(7) { emptyList<Shift>() })
            }) { Text("+") }
        }
        Choice("Uke ${week + 1}", (1..weeks).map { "Uke $it" }) { week = it }
        if (replacing) {
            fun finish() { replacing = false; selected.clear() }
            Replacement(store, selected, "Utkast", ::finish) { target ->
                item = item.copy(days = item.days.mapIndexed { day, shifts ->
                    shifts.map { if (SwapPick(day, it.id) in selected) it.copy(person = target.ifEmpty { null }) else it }
                })
                finish()
            }
        } else TextButton(onClick = { replacing = true }) { Text("Erstatt assistent") }
        for (i in week * 7 until week * 7 + 7) {
            Card(onClick = { if (!replacing) slot = i }, modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(10.dp)) {
                    Text(label(i, "EEEE"), fontWeight = FontWeight.Bold)
                    if (item.days[i].isEmpty()) Text("Ingen vakter")
                    item.days[i].forEach {
                        if (replacing) SelectableShift(i, it, plan, selected) else ShiftLine(it, plan)
                    }
                }
            }
        }
        if (replacing) return@Panel
        Text("${item.days.flatten().count { it.person == null }} ledige vakter · ${item.days.count { it.isEmpty() }} tomme dager")
        Button(enabled = item.name.isNotBlank() && !store.busy, onClick = {
            store.save(Edit("draft", draft = item), close)
        }) { Text("Lagre utkast") }
        Choice(if (replaceAll) "Erstatt alle datoer" else "Bytt fra startdato",
            listOf("Bytt fra startdato", "Erstatt alle datoer")) { replaceAll = it == 1 }
        OutlinedButton(onClick = { publish = true }, enabled = item.name.isNotBlank()) { Text("Publiser …") }
        if (initial in plan.drafts) TextButton(onClick = {
            if (delete) store.save(Edit("removeDraft", id = initial.id), close) else delete = true
        }) { Text(if (delete) "Bekreft sletting" else "Slett utkast") }
    }
    if (shrink) AlertDialog(onDismissRequest = { shrink = false }, text = { Text("Slette siste uke fra utkastet?") },
        confirmButton = { Button(onClick = {
            item = item.copy(days = item.days.dropLast(7))
            week = minOf(week, weeks - 2)
            shrink = false
        }) { Text("Slett uke") } }, dismissButton = { TextButton(onClick = { shrink = false }) { Text("Avbryt") } })
    slot?.let { index ->
        var shifts by remember { mutableStateOf(item.days[index]) }
        Panel(label(index, "EEEE"), { slot = null }) {
            ShiftList(plan, shifts) { shifts = it }
            Button(onClick = { item = item.replace(index, shifts); slot = null }) { Text("Ferdig") }
        }
    }
    if (publish) AlertDialog(onDismissRequest = { publish = false },
        title = { Text(if (replaceAll) "Erstatt alle datoer?" else "Publiser fra ${label(item.start)}?") },
        text = { Text("Velg hva som skal skje med datoendringer i perioden.") },
        confirmButton = {
            Column {
                Button(onClick = { store.save(Edit("publish", draft = item, all = replaceAll, keep = true), close) }) { Text("Publiser og behold") }
                TextButton(onClick = { store.save(Edit("publish", draft = item, all = replaceAll, keep = false), close) }) { Text("Publiser og fjern") }
                TextButton(onClick = { publish = false }) { Text("Avbryt") }
            }
        })
}

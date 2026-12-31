package no.assistia.android

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp

@Composable
fun Settings(store: Store) {
    var name by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    val plan = store.plan
    var draft by remember { mutableStateOf<Rotation?>(null) }
    var person by remember { mutableStateOf<String?>(null) }
    var type by remember { mutableStateOf<ShiftType?>(null) }
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).imePadding(),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (store.online) {
            Text(store.employee ?: "Felles turnus · Administrator")
            OutlinedButton(onClick = store::logout, enabled = !store.busy) { Text("Logg ut") }
        } else {
            Text("Felles turnus", fontWeight = FontWeight.Bold)
            OutlinedTextField(name, { name = it }, label = { Text("Brukernavn") }, singleLine = true)
            OutlinedTextField(password, { password = it }, label = { Text("Passord") },
                visualTransformation = PasswordVisualTransformation(), singleLine = true)
            Button(onClick = { store.login(name.trim(), password); password = "" },
                enabled = !store.busy && name.isNotBlank() && password.isNotEmpty()) { Text("Logg inn") }
            HorizontalDivider()
            Text("Demo lagres bare på denne enheten.")
            Row(verticalAlignment = Alignment.CenterVertically) {
                Switch(store.admin, { store.toggleAdmin() })
                Text(" Administrator i demo")
            }
        }
        if (store.admin) {
            Text("Publiserte turnuser", fontWeight = FontWeight.Bold)
            (listOf(plan.base) + plan.scheduled).forEach { rotation ->
                Text("${rotation.name} · ${label(rotation.start)}")
                Row {
                    OutlinedButton(onClick = {
                        draft = rotation.copy(id = uid(), name = rotation.name + " – kopi", start = today())
                    }) { Text("Kopier til utkast") }
                    if (rotation != plan.base) TextButton(onClick = {
                        store.save(plan.copy(scheduled = plan.scheduled - rotation, drafts = plan.drafts + rotation))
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
    var confirm by remember { mutableStateOf(false) }
    val valid = name.isNotBlank() && if (type != null) code.isNotBlank() && plan.types.none {
        it != type && it.code.equals(code.trim(), true)
    } else plan.people.none { it != original && it.equals(name.trim(), true) }
    val canDelete = if (type == null) !original.isNullOrEmpty() else {
        val rotations = listOf(plan.base) + plan.scheduled + plan.drafts
        val days = rotations.flatMap { it.days } + plan.exceptions.values + plan.requests.flatMap { it.after.values }
        type.code.isNotBlank() && plan.types.size > 1 && days.none { shifts -> shifts.any { it.code == type.code } }
    }
    fun save(delete: Boolean) {
        val next = if (type != null) {
            val new = ShiftType(code.trim(), name.trim(), night)
            val types = if (delete) plan.types - type else (plan.types - type) + new
            plan.copy(types = types).editAll { if (it.code == type.code) it.copy(code = new.code) else it }
        } else {
            val who = if (delete) null else name.trim()
            val people = plan.people.filterNot { it == original } + listOfNotNull(who)
            plan.copy(people = people.sorted()).editAll {
                if (it.person == original) it.copy(person = who) else it
            }
        }
        store.save(next, close)
    }
    Panel(if (type == null) "Medarbeider" else "Vakttype", close) {
        OutlinedTextField(name, { name = it }, label = { Text("Navn") })
        if (type != null) {
            OutlinedTextField(code, { code = it.uppercase() }, label = { Text("Kode") })
            FilterChip(night, { night = !night }, { Text(if (night) "Natt" else "Dag") })
        }
        Button(enabled = valid && !store.busy, onClick = { save(false) }) { Text("Lagre") }
        if (canDelete) TextButton(onClick = { if (confirm) save(true) else confirm = true }) {
            Text(if (confirm) "Bekreft sletting i alle turnuser" else "Slett")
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
    val weeks = item.days.size / 7
    Panel("Utkast", close) {
        OutlinedTextField(item.name, { item = item.copy(name = it) }, label = { Text("Navn") })
        DateButton(item.start, "Start: ${label(item.start)}") { item = item.copy(start = it) }
        Row(verticalAlignment = Alignment.CenterVertically) {
            OutlinedButton(enabled = weeks > 1, onClick = { shrink = true }) { Text("−") }
            Text(" $weeks uker ")
            OutlinedButton(enabled = weeks < 52, onClick = {
                item = item.copy(days = item.days + List(7) { emptyList<Shift>() })
            }) { Text("+") }
        }
        Choice("Uke ${week + 1}", (1..weeks).map { "Uke $it" }) { week = it }
        for (i in week * 7 until week * 7 + 7) {
            Card(onClick = { slot = i }, modifier = Modifier.fillMaxWidth()) {
                Column(Modifier.padding(10.dp)) {
                    Text(label(i, "EEEE"), fontWeight = FontWeight.Bold)
                    if (item.days[i].isEmpty()) Text("Ingen vakter")
                    item.days[i].forEach { ShiftLine(it, plan) }
                }
            }
        }
        Text("${item.days.flatten().count { it.person == null }} ledige vakter · ${item.days.count { it.isEmpty() }} tomme dager")
        Button(enabled = item.name.isNotBlank() && !store.busy, onClick = {
            store.save(plan.copy(drafts = plan.drafts.filterNot { it.id == item.id } + item), close)
        }) { Text("Lagre utkast") }
        Choice(if (replaceAll) "Erstatt alle datoer" else "Bytt fra startdato",
            listOf("Bytt fra startdato", "Erstatt alle datoer")) { replaceAll = it == 1 }
        OutlinedButton(onClick = { publish = true }, enabled = item.name.isNotBlank()) { Text("Publiser …") }
        if (initial in plan.drafts) TextButton(onClick = {
            if (delete) store.save(plan.copy(drafts = plan.drafts - initial), close) else delete = true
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
                Button(onClick = { store.save(plan.publish(item, replaceAll, true), close) }) { Text("Publiser og behold") }
                TextButton(onClick = { store.save(plan.publish(item, replaceAll, false), close) }) { Text("Publiser og fjern") }
                TextButton(onClick = { publish = false }) { Text("Avbryt") }
            }
        })
}

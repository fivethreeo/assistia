import SwiftUI

struct ProposalView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var author: String
    @State private var note = ""
    @State private var days: [Int]
    @State private var changes: [Int: [Shift]] = [:]
    @State private var date: Date
    @State private var editing: SelectedDay?
    @State private var discard = false
    @State private var resetDay: Int?
    private let revisionID: UUID?
    private var direct: Bool { store.admin && revisionID == nil }

    private struct SelectedDay: Identifiable { let id: Int }

    init(day: Int, person: String, request: ChangeRequest? = nil) {
        revisionID = request?.id
        _days = State(initialValue: request?.after.keys.sorted() ?? [day])
        _author = State(initialValue: request?.author ?? person)
        _changes = State(initialValue: request?.after ?? [:])
        _note = State(initialValue: request?.note ?? "")
        _date = State(initialValue: Days.date(day + 1))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if direct {
                        Label("Kun intern arbeidsplan", systemImage: "arrow.left.arrow.right")
                            .font(.headline).foregroundStyle(.orange)
                    } else {
                        LabeledContent("Foreslått av", value: author)
                    }
                    TextField("Kommentar (valgfritt)", text: $note, axis: .vertical)
                } footer: {
                    Text(direct ? "Lagres med én gang i arbeidsplanen og historikken. Offisiell turnus endres ikke." :
                            "Forslaget endrer ingen vakter før en administrator godkjenner det.")
                }
                ForEach(days, id: \.self) { day in
                    Section {
                        Button { editing = SelectedDay(id: day) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ShiftSummary(shifts: changes[day] ?? store.plan.working(day))
                                Label("Rediger vakter", systemImage: "pencil").foregroundStyle(.teal)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if changes[day] != nil {
                            Button("Angre endringer denne dagen") { changes[day] = nil }
                        }
                        if direct && store.plan.internalDays[day] != nil {
                            Button("Tilbakestill til offisiell", role: .destructive) { resetDay = day }
                                .confirmationDialog("Tilbakestill kun \(Days.label(day, "d. MMM yyyy")) til offisiell turnus? Andre datoer beholdes.",
                                    isPresented: Binding(get: { resetDay == day }, set: { if !$0 { resetDay = nil } }),
                                    titleVisibility: .visible) {
                                    Button("Tilbakestill", role: .destructive) {
                                        Task {
                                            if await store.save(ScheduleEdit(kind: "resetInternal", id: UUID(), day: day)) {
                                                changes[day] = nil
                                                if days.count == 1 && note.isEmpty { dismiss() }
                                            }
                                        }
                                    }
                                }
                        }
                    } header: {
                        Text(Days.label(day, "EEEE d. MMM yyyy"))
                    }
                }
                Section {
                    DatePicker("Annen dato", selection: $date, displayedComponents: .date)
                    Button("Legg til dato i byttet") {
                        let day = Days.number(date)
                        days.append(day)
                        days.sort()
                        editing = SelectedDay(id: day)
                    }.disabled(days.contains(Days.number(date)))
                }
            }
            .navigationTitle(direct ? "Intern endring" : (revisionID == nil ? "Nytt forslag" : "Rediger forslag"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") {
                        if changes.isEmpty { dismiss() } else { discard = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(direct ? "Lagre internt" : (revisionID == nil ? "Send" : "Lagre forslag")) {
                        Task {
                            if await store.submit(author: author, note: note, changes: changes, revising: revisionID) {
                                dismiss()
                            }
                        }
                    }.disabled(changes.isEmpty || (!direct && author.isEmpty))
                }
            }
            .sheet(item: $editing) { selected in
                let day = selected.id
                DayEditor(day: day, plan: store.plan, proposed: changes[day] ?? store.plan.working(day), direct: direct) { shifts in
                    changes[day] = shifts == store.plan.working(day) ? nil : shifts
                }
            }
            .confirmationDialog("Forkaste endringene?", isPresented: $discard) {
                Button("Forkast", role: .destructive) { dismiss() }
            }
        }
        .modifier(SaveError())
        .interactiveDismissDisabled(!changes.isEmpty || store.saving)
    }
}

private struct ShiftSummary: View {
    let shifts: [Shift]

    var body: some View {
        if shifts.isEmpty { Text("Ingen vakter").foregroundStyle(.secondary) }
        ForEach(shifts) { ShiftRow(shift: $0) }
    }
}

struct SwapView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var week: Int
    @State private var first: String
    @State private var partner = ""
    @State private var selected: [SwapPick: Shift] = [:]

    init(week: Int, first: String) {
        _week = State(initialValue: week)
        _first = State(initialValue: first)
    }

    private var partners: [String] {
        store.admin ? store.plan.people.filter { $0 != first } : store.plan.swapPartners ?? []
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if store.admin {
                        Text(store.official ? "Direkte bytte · offisiell turnus" : "Direkte bytte · kun internt")
                        Picker("Assistent", selection: $first) {
                            Text("Velg").tag("")
                            ForEach(store.plan.people, id: \.self) { Text($0).tag($0) }
                        }.onChange(of: first) { _, _ in partner = ""; selected.removeAll() }
                    } else {
                        Text("Bare arbeidsplanen endres når mottakeren godkjenner.")
                    }
                    if partners.isEmpty {
                        Text("Ingen andre assistenter tilgjengelig.")
                    } else {
                        Picker("Bytt med", selection: $partner) {
                            Text("Velg").tag("")
                            ForEach(partners, id: \.self) { Text($0).tag($0) }
                        }
                        .onChange(of: partner) { _, _ in selected = selected.filter { $0.value.person == first } }
                    }
                } footer: {
                    Text("Velg minst én vakt hver. Du kan velge fra flere uker.")
                }
                HStack {
                    Button("‹ Uke") { week -= 7 }
                    DatePicker("Uke", selection: Binding(get: { Days.date(week) },
                        set: { week = Days.monday(Days.number($0)) }), displayedComponents: .date).labelsHidden()
                    Button("Uke ›") { week += 7 }
                }.buttonStyle(.borderless)
                if !first.isEmpty { choices(first) }
                if !partner.isEmpty { choices(partner) }
                if !selected.isEmpty {
                    let give = selected.values.filter { $0.person == first }.count
                    Section("\(first): \(give) · \(partner): \(selected.count - give)") {
                        ForEach(selected.keys.sorted { $0.day < $1.day }, id: \.self) { pick in
                            if let shift = selected[pick] {
                                Button { selected[pick] = nil } label: {
                                    Label("\(shift.person ?? "") · \(Days.label(pick.day, "d. MMM yyyy")) · \(shift.code) \(shift.hours)",
                                          systemImage: "minus.circle")
                                }
                            }
                        }
                        Button(!store.admin ? "Send forespørsel" : store.official ? "Bytt offisielt" : "Bytt internt") {
                            let edit = ScheduleEdit(kind: "swap", id: UUID(), official: store.official,
                                                    original: first, recipient: partner, picks: Array(selected.keys))
                            Task { if await store.save(edit) { dismiss() } }
                        }.disabled(store.saving || give == 0 || give == selected.count)
                    }
                }
            }
            .navigationTitle("Bytt vakter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Avbryt") { dismiss() } }
            .modifier(SaveError())
        }
    }

    private func choices(_ owner: String) -> some View {
        let days = week..<(week + 7)
        let shifts = days.flatMap { day in
            (store.official ? store.plan.shifts(day) : store.plan.working(day))
                .filter { $0.person == owner }.map { (SwapPick(day: day, id: $0.id), $0) }
        }
        return Section(store.admin ? owner : owner == first ? "Du gir fra deg · \(owner)" : "Du overtar fra \(owner)") {
            if shifts.isEmpty { Text("Ingen vakter denne uken") }
            ForEach(shifts, id: \.0) { pick, shift in
                Button { selected[pick] = selected[pick] == nil ? shift : nil } label: {
                    Label("\(Days.label(pick.day, "EEE d. MMM")) · \(shift.code) \(shift.hours)",
                          systemImage: selected[pick] == nil ? "circle" : "checkmark.circle.fill")
                }
            }
        }
    }
}

struct RequestsView: View {
    var body: some View { NavigationStack { RequestList() } }
}

struct RequestList: View {
    @Environment(Store.self) private var store

    var body: some View {
            List {
                if !store.plan.requests.isEmpty {
                    section("Til behandling", pending: true)
                    section("Historikk", pending: false)
                }
            }
            .overlay {
                if store.plan.requests.isEmpty {
                    ContentUnavailableView("Ingen forslag", systemImage: "arrow.left.arrow.right",
                                           description: Text(store.admin ? "Velg en dag i Arbeidsplan for å gjøre en intern endring." :
                                               "Velg en dag i Arbeidsplan for å foreslå et bytte."))
                }
            }
            .navigationTitle("Bytter og endringer")
    }

    @ViewBuilder
    private func section(_ title: String, pending: Bool) -> some View {
        let items = store.plan.requests.reversed().filter { ($0.status == .pending) == pending }
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { request in
                    NavigationLink {
                        RequestDetail(id: request.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(request.recipient.map { "\(request.author) → \($0)" } ?? request.author).font(.headline)
                            Text(request.after.keys.sorted().map { Days.label($0, "d. MMM yyyy") }.joined(separator: ", "))
                            Text(request.summary).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

private struct RequestDetail: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var revising = false
    @State private var confirmOfficial = false

    var body: some View {
        if let request = store.plan.requests.first(where: { $0.id == id }) {
            List {
                Section {
                    LabeledContent(request.direct == true ? (request.recipient == nil ? "Endret av" : "Assistent") : "Foreslått av",
                                   value: request.author)
                    if let recipient = request.recipient { LabeledContent("Bytt med", value: recipient) }
                    LabeledContent("Status", value: request.summary)
                    if request.revised == true { Text("Forslaget er redigert.") }
                    if !request.note.isEmpty { Text(request.note) }
                    if request.status == .outdated {
                        Text("Arbeidsplanen ble endret. Send et nytt forslag basert på gjeldende vakter.")
                    }
                }
                ForEach(request.after.keys.sorted(), id: \.self) { day in
                    Section(Days.label(day, "EEEE d. MMM yyyy")) {
                        Text("Før").font(.headline).foregroundStyle(.secondary)
                        ShiftSummary(shifts: request.before[day] ?? [])
                        Text(request.status == .approved ? "Etter" : "Forslag").font(.headline).foregroundStyle(.teal)
                        ShiftSummary(shifts: request.after[day] ?? [])
                    }
                }
                if request.status == .pending, let recipient = request.recipient,
                   recipient == store.shared?.employee, !store.admin {
                    Button("Godkjenn alle · kun internt") { decide(true) }
                    Button("Avslå", role: .destructive) { decide(false) }
                }
                if request.status == .pending && store.admin {
                    if request.recipient == nil { Button("Rediger forslag") { revising = true } }
                    Section {
                        Button("Godkjenn kun internt") { decide(true) }.tint(.orange)
                        Button("Godkjenn som offisiell") { confirmOfficial = true }.tint(.indigo)
                        Button("Avslå", role: .destructive) { decide(false) }
                    } footer: {
                        Text("Internt endrer bare arbeidsplanen. Offisielt oppdaterer de foreslåtte vaktene på datoene over, ikke fast turnus.")
                    }
                }
            }
            .navigationTitle("Vaktendring")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $revising) {
                if let day = request.after.keys.min() {
                    ProposalView(day: day, person: request.author, request: request)
                }
            }
            .onChange(of: revising) { _, value in store.editingSchedule = value }
            .onChange(of: confirmOfficial) { _, value in store.editingSchedule = value }
            .confirmationDialog("Endre offisiell turnus på alle viste datoer?", isPresented: $confirmOfficial, titleVisibility: .visible) {
                Button("Bekreft offisiell endring") { decide(true, official: true) }
            }
            .modifier(SaveError())
        }
    }

    private func decide(_ approve: Bool, official: Bool = false) {
        let next = ScheduleEdit(kind: store.admin ? "decision" : "answerSwap", id: id, approve: approve, official: official)
        Task { if await store.save(next) { dismiss() } }
    }
}

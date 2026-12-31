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

    private struct SelectedDay: Identifiable { let id: Int }

    init(day: Int, person: String) {
        _days = State(initialValue: [day])
        _author = State(initialValue: person)
        _date = State(initialValue: Days.date(day + 1))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Foreslått av", selection: $author) {
                        Text("Velg medarbeider").tag("")
                        ForEach(store.plan.people, id: \.self) { Text($0).tag($0) }
                    }
                    .disabled(store.shared?.employee != nil)
                    TextField("Kommentar (valgfritt)", text: $note, axis: .vertical)
                } footer: {
                    Text("Trykk på en dag for å endre vaktene. Alle datoer godkjennes samlet. Offisiell turnus endres ikke.")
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
            .navigationTitle("Internt forslag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") {
                        if changes.isEmpty { dismiss() } else { discard = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        Task {
                            if await store.submit(author: author, note: note, changes: changes) {
                                store.person = author
                                dismiss()
                            }
                        }
                    }.disabled(changes.isEmpty || author.isEmpty)
                }
            }
            .sheet(item: $editing) { selected in
                let day = selected.id
                DayEditor(day: day, plan: store.plan, proposed: changes[day] ?? store.plan.working(day)) { shifts in
                    changes[day] = shifts == store.plan.working(day) ? nil : shifts
                }
            }
            .confirmationDialog("Forkaste forslaget?", isPresented: $discard) {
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

struct RequestsView: View {
    @Environment(Store.self) private var store

    var body: some View {
        NavigationStack {
            List {
                if !store.plan.requests.isEmpty {
                    section("Til behandling", pending: true)
                    section("Historikk", pending: false)
                }
            }
            .overlay {
                if store.plan.requests.isEmpty {
                    ContentUnavailableView("Ingen forslag", systemImage: "arrow.left.arrow.right",
                                           description: Text("Velg en dag i Arbeidsplan for å foreslå et internt bytte."))
                }
            }
            .navigationTitle("Interne bytter")
        }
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
                            Text(request.author).font(.headline)
                            Text(request.after.keys.sorted().map { Days.label($0, "d. MMM yyyy") }.joined(separator: ", "))
                            Text(request.status.rawValue).font(.subheadline).foregroundStyle(.secondary)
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

    var body: some View {
        if let request = store.plan.requests.first(where: { $0.id == id }) {
            List {
                Section {
                    LabeledContent("Foreslått av", value: request.author)
                    LabeledContent("Status", value: request.status.rawValue)
                    if !request.note.isEmpty { Text(request.note) }
                    if request.status == .outdated {
                        Text("Arbeidsplanen ble endret. Send et nytt forslag basert på gjeldende vakter.")
                    }
                }
                ForEach(request.after.keys.sorted(), id: \.self) { day in
                    Section(Days.label(day, "EEEE d. MMM yyyy")) {
                        Text("Før").font(.headline).foregroundStyle(.secondary)
                        ShiftSummary(shifts: request.before[day] ?? [])
                        Text("Forslag").font(.headline).foregroundStyle(.teal)
                        ShiftSummary(shifts: request.after[day] ?? [])
                    }
                }
                if request.status == .pending && store.admin {
                    Section {
                        Button("Godkjenn alle datoer") { decide(true) }
                        Button("Avslå", role: .destructive) { decide(false) }
                    } footer: {
                        Text("Godkjenning endrer bare arbeidsplanen.")
                    }
                }
            }
            .navigationTitle("Internt bytte")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(SaveError())
        }
    }

    private func decide(_ approve: Bool) {
        let next = ScheduleEdit(kind: "decision", id: id, approve: approve)
        Task { if await store.save(next) { dismiss() } }
    }
}

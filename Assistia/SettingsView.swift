import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) private var store
    @State private var editor: Editor?

    private enum Editor: Identifiable {
        case cycle, person(String?), type(ShiftType?), day(Int)
        var id: String { String(describing: self) }
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    Picker("Modus", selection: $store.admin) {
                        Text("Bruker").tag(false)
                        Text("Administrator").tag(true)
                    }.pickerStyle(.segmented)
                } footer: {
                    Text("Lokal demo uten innlogging. Endringer lagres bare på denne enheten.")
                }
                if store.admin {
                    Section {
                        Button { editor = .cycle } label: {
                            LabeledContent("Fast turnus", value: "\(store.plan.weeks) uker")
                        }
                        LabeledContent("Første mandag", value: Days.label(store.plan.anchor, "d. MMM yyyy"))
                    } footer: {
                        Text("Velg Rediger ved en dag i Turnus for å endre vakter.")
                    }
                    Section("Medarbeidere") {
                        ForEach(store.plan.people, id: \.self) { person in
                            Button(person) { editor = .person(person) }
                        }
                        Button { editor = .person(nil) } label: {
                            Label("Ny medarbeider", systemImage: "plus.circle")
                        }
                    }
                    Section("Vakttyper") {
                        ForEach(store.plan.types) { type in
                            Button { editor = .type(type) } label: {
                                Label("\(type.code) · \(type.name)", systemImage: type.night ? "moon.fill" : "sun.max.fill")
                            }
                        }
                        Button { editor = .type(nil) } label: {
                            Label("Ny vakttype", systemImage: "plus.circle")
                        }
                    }
                    if !store.plan.exceptions.isEmpty {
                        Section("Datoendringer") {
                            ForEach(store.plan.exceptions.keys.sorted(), id: \.self) { day in
                                Button(Days.label(day, "EEEE d. MMM yyyy")) { editor = .day(day) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Innstillinger")
            .sheet(item: $editor) { item in
                switch item {
                case .cycle: CycleEditor(plan: store.plan)
                case .person(let person): EntryEditor(person: person)
                case .type(let type): EntryEditor(type: type)
                case .day(let day): DayEditor(day: day, plan: store.plan)
                }
            }
        }
    }
}

struct CycleEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var weeks: Int
    @State private var confirm = false

    init(plan: Schedule) {
        _start = State(initialValue: Days.date(plan.anchor))
        _weeks = State(initialValue: plan.weeks)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Uke 1", selection: $start, displayedComponents: .date)
                    Stepper("\(weeks) uker", value: $weeks, in: 1...52)
                } footer: {
                    let monday = Days.monday(Days.number(start))
                    Text("Turnusen gjentas fra mandag \(Days.label(monday, "d. MMM yyyy")). Nye uker starter tomme. Datoendringer beholdes.")
                }
            }
            .navigationTitle("Fast turnus")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lagre") {
                        if weeks < store.plan.weeks { confirm = true } else { save() }
                    }
                }
            }
            .confirmationDialog("Uker etter uke \(weeks) slettes fra fast turnus.", isPresented: $confirm, titleVisibility: .visible) {
                Button("Forkort turnus", role: .destructive) { save() }
            }
        }
        .modifier(SaveError())
    }

    private func save() {
        var next = store.plan
        next.configure(start: Days.number(start), weeks: weeks)
        Task { if await store.save(next) { dismiss() } }
    }
}

struct EntryEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let isType: Bool
    private let original: String?
    @State private var name: String
    @State private var code = ""
    @State private var night = false
    @State private var confirm = false

    init(person: String?) {
        isType = false
        original = person
        _name = State(initialValue: person ?? "")
    }

    init(type: ShiftType?) {
        isType = true
        original = type?.code
        _name = State(initialValue: type?.name ?? "")
        _code = State(initialValue: type?.code ?? "")
        _night = State(initialValue: type?.night ?? false)
    }

    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var key: String { isType ? code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() : title }
    private var duplicate: Bool {
        let keys = isType ? store.plan.types.map(\.code) : store.plan.people
        return keys.contains { $0 != original && $0.caseInsensitiveCompare(key) == .orderedSame }
    }
    private var protectedType: Bool {
        guard isType, let original else { return false }
        return store.plan.types.count == 1 ||
            store.plan.rotation.joined().contains { $0.code == original } ||
            store.plan.exceptions.values.joined().contains { $0.code == original }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Navn", text: $name)
                    if isType {
                        TextField("Kode", text: $code).textInputAutocapitalization(.characters)
                        Toggle("Natt", isOn: $night)
                    }
                } footer: {
                    if duplicate {
                        Text(isType ? "Koden er i bruk." : "Navnet er i bruk.").foregroundStyle(.red)
                    } else if original != nil {
                        Text("Endringer gjelder både fast turnus og datoendringer.")
                    }
                }
                if original != nil {
                    Section {
                        Button("Slett", role: .destructive) { confirm = true }
                            .disabled(protectedType)
                    } footer: {
                        if protectedType {
                            Text("Behold minst én vakttype. Typer som er i bruk kan ikke slettes.")
                        }
                    }
                }
            }
            .navigationTitle(isType ? "Vakttype" : "Medarbeider")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lagre") { save(delete: false) }
                        .disabled(title.isEmpty || key.isEmpty || duplicate)
                }
            }
            .confirmationDialog(isType ? "Slette vakttypen?" : "Slette medarbeideren? Alle vaktene blir ledige.",
                                isPresented: $confirm, titleVisibility: .visible) {
                Button("Slett", role: .destructive) { save(delete: true) }
            }
        }
        .modifier(SaveError())
    }

    private func save(delete: Bool) {
        var next = store.plan
        if isType {
            next.types.removeAll { $0.code == original }
            if !delete {
                next.types.append(ShiftType(code: key, name: title, night: night))
                next.updateShifts { if $0.code == original { $0.code = key } }
            }
        } else {
            next.people.removeAll { $0 == original }
            if !delete { next.people.append(title); next.people.sort() }
            if let original {
                next.updateShifts { if $0.person == original { $0.person = delete ? nil : title } }
            }
        }
        Task {
            if await store.save(next) {
                if !isType && store.person == original { store.person = delete ? "" : title }
                dismiss()
            }
        }
    }
}

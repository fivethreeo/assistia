import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) private var store
    @State private var editor: Editor?
    @State private var login = ""
    @State private var password = ""
    @State private var remember = false
    @AppStorage("biometricLogin") private var biometricLogin = false

    private enum Editor: Identifiable {
        case cycle(Rotation), draft(UUID), person(String?), type(ShiftType?), day(Int), invite, password
        var id: String { String(describing: self) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let session = store.shared {
                    Section("Felles turnus") {
                        LabeledContent("Rolle", value: session.admin ? "Administrator" : (session.employee ?? "Bruker"))
                        if session.admin {
                            Button("Inviter medarbeider") { editor = .invite }
                        }
                        Button("Oppdater fra server") { Task { await store.connect() } }
                        Button("Endre passord") { editor = .password }
                        Button("Logg ut", role: .destructive) { Task { await store.disconnect() } }
                    }
                } else {
                    Section("Felles turnus") {
                        TextField("Brukernavn", text: $login)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Passord", text: $password)
                        if BiometricLogin.available {
                            Toggle("Husk med Face ID eller Touch ID", isOn: $remember)
                        }
                        Button("Logg inn") {
                            Task {
                                await store.connect(login: login, password: password, remember: remember)
                                password = ""
                                remember = false
                            }
                        }.disabled(login.isEmpty || password.isEmpty)
                        if store.saving { ProgressView("Logger inn …") }
                        if biometricLogin {
                            Button("Logg inn med Face ID eller Touch ID") {
                                Task {
                                    do {
                                        let credentials = try await BiometricLogin.read()
                                        await store.connect(login: credentials[0], password: credentials[1])
                                    } catch { store.failure = "Bruk brukernavn og passord for å logge inn." }
                                }
                            }
                        }
                        Button("Bruk invitasjon") { store.invitation = InvitationLink(text: "") }
                    }
                }
                if biometricLogin {
                    Button("Fjern biometrisk innlogging", role: .destructive) { BiometricLogin.remove() }
                }
                if store.admin {
                    Section {
                        ForEach([store.plan.base] + store.plan.scheduled) { rotation in
                            Button { editor = .cycle(rotation) } label: {
                                VStack(alignment: .leading) {
                                    Text(rotation.name)
                                    let prefix = rotation.id == store.plan.base.id ? "Grunnturnus" : "Fra"
                                    Text("\(prefix) \(Days.label(rotation.start, "d. MMM yyyy")) · \(rotation.weeks) uker")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("Publiserte turnuser")
                    } footer: {
                        Text("Trykk på en turnus for å lage en kopi. Rediger vakter i Turnus → Offisiell.")
                    }
                    Section("Utkast") {
                        ForEach(store.plan.drafts) { rotation in
                            Button { editor = .draft(rotation.id) } label: {
                                Label(rotation.name, systemImage: "doc.text")
                            }
                        }
                        Button {
                            let draft = Rotation(name: "Ny turnus", start: Days.number(.now),
                                                 days: Array(repeating: [], count: 7))
                            Task { _ = await store.save(ScheduleEdit(kind: "draft", draft: draft)) }
                        } label: {
                            Label("Nytt tomt utkast", systemImage: "plus.circle")
                        }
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
                                Label("\(type.code) · \(type.name) · \(type.newShift().hours)", systemImage: type.night ? "moon.fill" : "sun.max.fill")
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
            .navigationTitle(store.shared == nil ? "Assistia" : "Innstillinger")
            .onChange(of: editor?.id) { _, value in store.editingSchedule = value != nil }
            .sheet(item: $editor) { item in
                switch item {
                case .password: PasswordEditor()
                case .invite: InviteEmployee()
                case .cycle(let rotation): PublishedRotation(rotation: rotation)
                case .draft(let id): DraftView(id: id)
                case .person(let person): EntryEditor(person: person, color: store.plan.colors?[person ?? ""] ?? store.plan.people.count % 8)
                case .type(let type): EntryEditor(type: type)
                case .day(let day): DayEditor(day: day, plan: store.plan)
                }
            }
            .modifier(SaveError())
        }
    }
}

private struct PasswordEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var next = ""
    @State private var repeated = ""
    @State private var saving = false
    @State private var changed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Nåværende passord", text: $current).textContentType(.password)
                    SecureField("Nytt passord", text: $next).textContentType(.newPassword)
                    SecureField("Gjenta nytt passord", text: $repeated).textContentType(.newPassword)
                } footer: {
                    Text("Bruk 12–72 byte. Andre økter avsluttes. Aktiver biometri på nytt neste gang du logger inn.")
                    if !repeated.isEmpty && next != repeated { Text("Passordene er ikke like.").foregroundStyle(.red) }
                }
                Button("Endre passord") {
                    guard let session = store.shared else { return }
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            try await session.changePassword(current: current, new: next)
                            BiometricLogin.remove()
                            changed = true
                        } catch { store.failure = error.localizedDescription }
                    }
                }
                .disabled(current.isEmpty || next == current || !(12...72).contains(next.utf8.count) || next != repeated)
            }
            .navigationTitle("Endre passord")
            .toolbar { Button("Avbryt") { dismiss() } }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .alert("Passordet er endret", isPresented: $changed) { Button("OK") { dismiss() } }
        }
        .modifier(SaveError())
    }
}

struct PublishedRotation: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let rotation: Rotation
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        let draft = Rotation(name: rotation.name + " – kopi", start: Days.number(.now), days: rotation.days)
                        let next = ScheduleEdit(kind: "draft", draft: draft)
                        Task { if await store.save(next) { dismiss() } }
                    } label: {
                        Label("Kopier til utkast", systemImage: "doc.on.doc")
                    }
                } footer: {
                    Text("Kopierer alle uker uten datoendringer. Endre startdato, lengde og vakter i utkastet før publisering.")
                }
                if rotation.id != store.plan.base.id {
                    Button("Flytt tilbake til utkast", role: .destructive) { confirm = true }
                        .confirmationDialog("Forrige turnus vil fortsette. Datoendringer beholdes.", isPresented: $confirm, titleVisibility: .visible) {
                            Button("Flytt til utkast", role: .destructive) {
                                let next = ScheduleEdit(kind: "withdraw", id: rotation.id)
                                Task { if await store.save(next) { dismiss() } }
                            }
                        }
                }
            }
            .navigationTitle(rotation.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Lukk") { dismiss() } }
        }
        .modifier(SaveError())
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
    @State private var start = 600
    @State private var end = 1320
    @State private var color = 0
    private let colors = ["Blå", "Grønn", "Gul", "Rød", "Lilla", "Turkis", "Oransje", "Rosa"]
    @State private var confirm = false

    init(person: String?, color: Int) {
        isType = false
        original = person
        _name = State(initialValue: person ?? "")
        _color = State(initialValue: color)
    }

    init(type: ShiftType?) {
        isType = true
        original = type?.code
        _name = State(initialValue: type?.name ?? "")
        _code = State(initialValue: type?.code ?? "")
        _night = State(initialValue: type?.night ?? false)
        _start = State(initialValue: type?.start ?? 600)
        _end = State(initialValue: type?.end ?? 1320)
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
            store.plan.requests.contains { request in
                (request.status == .approved || request.status == .pending) &&
                    request.after.values.joined().contains { $0.code == original }
            } ||
            ([store.plan.base] + store.plan.scheduled + store.plan.drafts).contains { rotation in
                rotation.days.joined().contains { $0.code == original }
            } ||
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
                            .onChange(of: night) { old, new in
                                if start == (old ? 1320 : 600) && end == (old ? 600 : 1320) {
                                    start = new ? 1320 : 600
                                    end = new ? 600 : 1320
                                }
                            }
                        ShiftTimePicker(title: "Fra", minutes: $start)
                        ShiftTimePicker(title: "Til", minutes: $end)
                    } else {
                        Picker("Endringsfarge i PDF", selection: $color) {
                            ForEach(colors.indices, id: \.self) { Text(colors[$0]).tag($0) }
                        }
                    }
                } footer: {
                    if duplicate {
                        Text(isType ? "Koden er i bruk." : "Navnet er i bruk.").foregroundStyle(.red)
                    } else if isType {
                        if start == end { Text("Start og slutt må være ulike.").foregroundStyle(.red) }
                        else { Text("Tidene gjelder bare nye vakter. Slutt før start betyr neste dag.") }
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
                        .disabled(title.isEmpty || key.isEmpty || duplicate || (isType && start == end))
                }
            }
            .confirmationDialog(isType ? "Slette vakttypen?" : "Slette medarbeideren og kontoen? Alle vaktene blir ledige.",
                                isPresented: $confirm, titleVisibility: .visible) {
                Button("Slett", role: .destructive) { save(delete: true) }
            }
        }
        .modifier(SaveError())
    }

    private func save(delete: Bool) {
        let next = ScheduleEdit(kind: isType ? "type" : "person", original: original,
                                name: title, code: key, night: night, delete: delete, color: isType ? nil : color,
                                start: isType ? start : nil, end: isType ? end : nil)
        Task {
            if await store.save(next) {
                if !isType && store.person == original { store.person = delete ? "" : title }
                dismiss()
            }
        }
    }
}

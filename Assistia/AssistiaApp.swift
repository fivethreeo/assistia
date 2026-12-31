import SwiftUI

@MainActor @Observable
final class Store {
    private let service: any ScheduleService
    private(set) var plan = Schedule.printed()
    private(set) var ready = false
    private(set) var saving = false
    private(set) var shared: SharedSchedule?
    var editingSchedule = false
    private(set) var syncPaused = false
    var failure: String?
    var invitation: InvitationLink?
    var admin = false
    var official = false
    var week = Days.monday(Days.number(.now))
    var person = UserDefaults.standard.string(forKey: "person") ?? "" {
        didSet { if shared == nil { UserDefaults.standard.set(person, forKey: "person") } }
    }

    init(service: any ScheduleService = MockServer()) {
        self.service = service
    }

    func load() async {
        failure = nil
        do {
            plan = try await service.load()
            ready = true
        } catch {
            failure = error.localizedDescription
        }
    }

    private func apply(_ session: SharedSchedule) {
        syncPaused = false
        shared = session
        plan = session.plan
        admin = session.admin
        person = plan.people.contains(person) ? person : (session.employee ?? "")
    }

    func poll() async {
        guard let snapshot = shared, !saving, !editingSchedule else { return }
        do {
            let updated = try await snapshot.changes()
            guard !Task.isCancelled, !saving, !editingSchedule,
                  shared?.token == snapshot.token, shared?.revision == snapshot.revision else { return }
            syncPaused = false
            if let updated { apply(updated) }
        } catch {
            if !Task.isCancelled && shared?.token == snapshot.token { syncPaused = true }
        }
    }

    func connect(login: String? = nil, password: String = "", code: String? = nil, remember: Bool = false) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            if let login {
                let session = try await SharedSchedule.login(login, password: password, invite: code)
                person = ""
                apply(session)
                invitation = nil
                if remember && !BiometricLogin.save(login, password) {
                    failure = "Du er logget inn, men biometrisk innlogging kunne ikke aktiveres."
                }
            } else if let shared {
                let session = try await shared.sync()
                apply(session)
            }
        } catch { failure = error.localizedDescription }
    }

    func disconnect() async {
        guard !saving, let previous = shared else { return }
        saving = true
        defer { saving = false }
        shared = nil
        syncPaused = false
        admin = false
        plan = .printed()
        person = UserDefaults.standard.string(forKey: "person") ?? ""
        await load()
        await previous.logout()
    }

    func save(_ next: Schedule) async -> Bool {
        guard admin else { return false }
        var validated = next
        validated.reconcile()
        return await persist(validated)
    }

    func submit(author: String, note: String, changes: [Int: [Shift]]) async -> Bool {
        var next = plan
        next.propose(author: author, note: note, changes: changes)
        guard next.requests.count > plan.requests.count else { return false }
        return await persist(next, proposal: next.requests.last)
    }

    private func persist(_ next: Schedule, proposal: ChangeRequest? = nil) async -> Bool {
        guard !saving else { return false }
        saving = true
        defer { saving = false }
        do {
            if let shared {
                let session = try await shared.sync(plan: proposal == nil ? next : nil, proposal: proposal)
                apply(session)
            } else {
                try await service.save(next)
                plan = next
            }
            return true
        } catch {
            failure = error.localizedDescription
            return false
        }
    }
}

@main
struct AssistiaApp: App {
    @State private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if store.ready {
                    TabView {
                        WeekView(mine: false)
                            .tabItem { Label("Turnus", systemImage: "calendar") }
                        WeekView(mine: true)
                            .tabItem { Label("Mine vakter", systemImage: "person.fill") }
                        RequestsView()
                            .tabItem { Label("Bytter", systemImage: "arrow.left.arrow.right") }
                            .badge(store.plan.requests.filter { $0.status == .pending }.count)
                        SettingsView()
                            .tabItem { Label("Innstillinger", systemImage: "gearshape") }
                    }
                } else if let failure = store.failure {
                    ContentUnavailableView {
                        Label("Kan ikke lese turnusen", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("Prøv igjen") { Task { await store.load() } }
                    }
                } else {
                    ProgressView()
                }
            }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                if let url = activity.webpageURL { store.invitation = InvitationLink(text: url.absoluteString) }
            }
            .onOpenURL { store.invitation = InvitationLink(text: $0.absoluteString) }
            .sheet(item: $store.invitation) { invitation in
                RegisterView(link: invitation.text)
            }
            .environment(store)
            .environment(\.locale, Locale(identifier: "nb_NO"))
            .tint(Color.teal)
            .task { if !store.ready { await store.load() } }
            .task(id: phase == .active && store.shared != nil && !store.editingSchedule) {
                guard phase == .active, store.shared != nil, !store.editingSchedule else { return }
                while !Task.isCancelled {
                    await store.poll()
                    try? await Task.sleep(for: .seconds(store.syncPaused ? 12 : 3))
                }
            }
        }
    }
}

struct SaveError: ViewModifier {
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        content
            .disabled(store.saving)
            .interactiveDismissDisabled(store.saving)
            .alert("Assistia", isPresented: Binding(
                get: { store.failure != nil },
                set: { if !$0 { store.failure = nil } }
            )) {
                Button("OK") {}
            } message: {
                Text(store.failure ?? "")
            }
    }
}

struct WeekView: View {
    @Environment(Store.self) private var store
    let mine: Bool
    @State private var editing: Int?
    @State private var choosingDate = false
    @State private var selectedDate = Date.now
    @AppStorage("compactWeek") private var compact = true
    @Environment(\.dynamicTypeSize) private var typeSize

    private var days: [Int] {
        (store.week..<(store.week + 7)).filter { !mine || !visibleShifts($0).isEmpty }
    }

    private func visibleShifts(_ day: Int) -> [Shift] {
        let shifts = store.official ? store.plan.shifts(day) : store.plan.working(day)
        return shifts.filter { !mine || $0.person == store.person }
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Visning", selection: $store.official) {
                    Text("Arbeidsplan").tag(false)
                    Text("Offisiell").tag(true)
                }
                .pickerStyle(.segmented).padding(.horizontal)
                weekHeader
                if store.syncPaused {
                    Text("Synkronisering satt på pause. Sjekk nettverk eller innlogging i Innstillinger.")
                        .font(.subheadline).foregroundStyle(.orange)
                }
                if mine {
                    Picker("Vis vakter for", selection: $store.person) {
                        Text("Velg medarbeider").tag("")
                        ForEach(store.plan.people, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .padding(.bottom, 6)
                }
                if days.isEmpty {
                    ContentUnavailableView(
                        store.person.isEmpty ? "Velg medarbeider" : "Ingen vakter denne uken",
                        systemImage: "calendar.badge.checkmark"
                    )
                } else if compact && !mine && !typeSize.isAccessibilitySize {
                    List(days, id: \.self) { day in
                        if store.admin || !store.official {
                            Button { editing = day } label: {
                                CompactDay(day: day)
                            }.buttonStyle(.plain)
                        } else {
                            CompactDay(day: day)
                        }
                    }
                    .listStyle(.plain)
                    .id(store.week)
                } else {
                    List {
                        ForEach(days, id: \.self) { day in
                            Section {
                                let shifts = visibleShifts(day)
                                if shifts.isEmpty {
                                    Text("Ingen vakter").foregroundStyle(.secondary)
                                }
                                ForEach(shifts) { ShiftRow(shift: $0) }
                            } header: {
                                HStack {
                                    Text(Days.label(day, "EEEE d. MMM").capitalized)
                                        .font(.headline)
                                        .foregroundStyle(day == Days.number(.now) ? Color.teal : .primary)
                                    if store.plan.scheduled.contains(where: { $0.start == day }) {
                                        Text(store.plan.active(day).name).font(.caption)
                                    }
                                    if store.plan.exceptions[day] != nil {
                                        Image(systemName: "calendar.badge.clock")
                                            .accessibilityLabel("Datoendring")
                                    }
                                    Spacer()
                                    if !store.official && store.plan.internalDays[day] != nil {
                                        Text("Internt").foregroundStyle(.orange)
                                    }
                                    if !store.official || (store.admin && !mine) {
                                        Button(store.official ? "Rediger" : "Foreslå") { editing = day }
                                            .font(.subheadline.weight(.medium))
                                    }
                                }
                                .textCase(nil)
                            }
                        }
                    }
                    .listSectionSpacing(.compact)
                    .id(store.week)
                }
            }
            .navigationTitle(mine ? "Mine vakter" : (store.shared == nil ? "Turnus · Demo" : "Turnus"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if store.admin {
                        Label("Admin", systemImage: "pencil.circle.fill")
                            .labelStyle(.titleAndIcon).font(.subheadline).foregroundStyle(.teal)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("I dag") { store.week = Days.monday(Days.number(.now)) }
                }
                if !mine && !typeSize.isAccessibilitySize {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            compact.toggle()
                        } label: {
                            Image(systemName: compact ? "list.bullet.rectangle" : "tablecells")
                        }
                        .accessibilityLabel(compact ? "Vis detaljer" : "Vis kompakt uke")
                    }
                }
            }
            .sheet(isPresented: $choosingDate) {
                NavigationStack {
                    DatePicker("Dato", selection: $selectedDate, displayedComponents: .date)
                        .datePickerStyle(.graphical).padding()
                        .navigationTitle("Gå til dato")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            Button("Vis uke") {
                                store.week = Days.monday(Days.number(selectedDate))
                                choosingDate = false
                            }
                        }
                }
                .presentationDetents([.medium, .large])
            }
            .onChange(of: editing) { _, value in store.editingSchedule = value != nil }
            .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                if let editing {
                    if store.official { DayEditor(day: editing, plan: store.plan) }
                    else { ProposalView(day: editing, person: store.shared?.employee ?? store.person) }
                }
            }
        }
    }

    private var weekHeader: some View {
        HStack {
            Button { store.week -= 7 } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.accessibilityLabel("Forrige uke")
            Spacer()
            Button {
                selectedDate = Days.date(store.week)
                choosingDate = true
            } label: {
                VStack(spacing: 4) {
                    let week = Days.calendar.component(.weekOfYear, from: Days.date(store.week))
                    let rotation = store.plan.active(store.week)
                    let cycle = rotation.index(store.week) / 7 + 1
                    Text("Uke \(week) · \(rotation.name) \(cycle) av \(rotation.weeks)")
                        .font(.subheadline.weight(.semibold))
                    Text(Days.label(store.week, "d. MMM") + " – " + Days.label(store.week + 6, "d. MMM yyyy"))
                        .font(.headline).foregroundStyle(Color.primary)
                }
            }
            Spacer()
            Button { store.week += 7 } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }.accessibilityLabel("Neste uke")
        }
        .padding(.horizontal).padding(.vertical, 10)
    }
}

struct CompactDay: View {
    @Environment(Store.self) private var store
    let day: Int

    var body: some View {
        let today = day == Days.number(.now)
        let rotation = store.plan.active(day)
        let shifts = store.official ? store.plan.shifts(day) : store.plan.working(day)
        HStack(spacing: 12) {
            VStack(spacing: 2) {
                Text(Days.label(day, "EEE").uppercased()).font(.caption.weight(.semibold))
                Text(Days.label(day, "d")).font(.title3.bold())
            }
            .frame(minWidth: 48, minHeight: 54)
            .foregroundStyle(today ? Color.white : .primary)
            .background(today ? Color.teal : Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 13))
            .accessibilityLabel(Days.label(day, "EEEE d. MMMM"))
            VStack(alignment: .leading, spacing: 6) {
                if !store.official && store.plan.internalDays[day] != nil {
                    Label("Internt endret", systemImage: "arrow.left.arrow.right")
                        .font(.caption.bold()).foregroundStyle(.orange)
                }
                if rotation.start == day {
                    Text(rotation.name).font(.subheadline.bold()).foregroundStyle(.teal)
                }
                if shifts.isEmpty { Text("Ingen vakter").foregroundStyle(.secondary) }
                ForEach(shifts) { shift in
                    let night = store.plan.types.first { $0.code == shift.code }?.night == true
                    HStack {
                        Image(systemName: night ? "moon.fill" : "sun.max.fill")
                            .foregroundStyle(night ? Color.indigo : .orange)
                            .frame(width: 19)
                        Text(shift.code).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        Text(shift.person ?? "Ledig").fontWeight(.semibold)
                            .foregroundStyle(shift.person == nil ? Color.orange : .primary)
                        Spacer(minLength: 0)
                        Text(shift.hours).font(.caption.monospacedDigit())
                    }
                }
            }
            Spacer(minLength: 0)
            if store.plan.exceptions[day] != nil {
                Image(systemName: "calendar.badge.clock").foregroundStyle(.teal)
                    .accessibilityLabel("Datoendring")
            }
            if !store.official {
                Image(systemName: "arrow.left.arrow.right").foregroundStyle(.secondary).accessibilityLabel("Foreslå endring")
            } else if store.admin {
                Image(systemName: "pencil").foregroundStyle(.secondary).accessibilityLabel("Rediger")
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct ShiftRow: View {
    @Environment(Store.self) private var store
    let shift: Shift

    var body: some View {
        let type = store.plan.types.first { $0.code == shift.code }
        let night = type?.night == true
        let color: Color = night ? .indigo : .orange
        HStack(spacing: 12) {
            Image(systemName: night ? "moon.stars.fill" : "sun.max.fill")
                .foregroundStyle(color)
                .frame(width: 38, height: 38)
                .background(color.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(shift.person ?? "Ledig")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(shift.person == nil ? Color.orange : .primary)
                Text(shift.code + " · " + (type?.name ?? ""))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(shift.hours).font(.subheadline.monospacedDigit())
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

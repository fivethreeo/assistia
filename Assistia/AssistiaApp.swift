import SwiftUI

@MainActor @Observable
final class Store {
    var plan: Schedule { shared?.plan ?? .empty }
    private(set) var saving = false
    private(set) var shared: SharedSchedule?
    var editingSchedule = false
    private(set) var syncPaused = false
    var failure: String?
    var invitation: InvitationLink?
    var admin: Bool { shared?.admin == true }
    var official = false
    private(set) var weekAnchor: Int
    var week: Int {
        didSet {
            if abs(week - weekAnchor) >= 4 * 7 { weekAnchor = week }
        }
    }
    var person = ""

    init() {
        let monday = Days.monday(Days.number(.now))
        week = monday
        weekAnchor = monday
    }

    var weekPages: [Int] {
        (-4...4).map { weekAnchor + $0 * 7 }.filter { abs($0) <= 365_000 }
    }

    func apply(_ session: SharedSchedule) {
        syncPaused = false
        shared = session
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
        } catch let error as SharedSchedule.Failure where error.expired {
            guard !Task.isCancelled, !saving, shared?.token == snapshot.token else { return }
            shared = nil
            person = ""
            syncPaused = false
            failure = error.localizedDescription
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
        person = ""
        editingSchedule = false
        await previous.logout()
    }

    func save(_ change: ScheduleEdit) async -> Bool {
        guard admin || change.isSwap else { return false }
        return await persist(change: change)
    }

    func submit(author: String, note: String, changes: [Int: [Shift]], revising id: UUID?) async -> Bool {
        guard !changes.isEmpty else { return false }
        let request = ChangeRequest(id: id ?? UUID(), author: author, note: note, before: [:],
                                    after: changes, direct: admin && id == nil)
        return await persist(proposal: request, revising: id != nil)
    }

    private func persist(change: ScheduleEdit? = nil, proposal: ChangeRequest? = nil, revising: Bool = false) async -> Bool {
        guard !saving, let shared else { return false }
        saving = true
        defer { saving = false }
        do {
            let session = try await shared.sync(change: change, proposal: proposal, revising: revising)
            apply(session)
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
                if store.shared != nil {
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
                } else {
                    SettingsView()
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
    private static let weekLimit = 365_000 / 7
    @Environment(Store.self) private var store
    let mine: Bool
    @State private var editing: Int?
    @State private var choosingDate = false
    @State private var swapping = false
    @State private var replacing = false
    @State private var selected: [SwapPick: Shift] = [:]
    @State private var reviewing = false
    @State private var selectedDate = Date.now
    @AppStorage("compactWeek") private var compact = true
    @Environment(\.dynamicTypeSize) private var typeSize

    private func visibleShifts(_ day: Int) -> [Shift] {
        let shifts = store.official ? store.plan.shifts(day) : store.plan.working(day)
        return shifts.filter { swapping || !mine || $0.person == store.person }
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
                if store.admin {
                    Label(store.official ? "Redigerer offisiell turnus" : "Redigerer kun intern arbeidsplan",
                          systemImage: store.official ? "doc.badge.checkmark" : "arrow.left.arrow.right")
                        .font(.subheadline.bold())
                        .foregroundStyle(store.official ? Color.indigo : .orange)
                        .padding(.top, 6)
                }
                weekHeader
                if store.syncPaused {
                    Text("Synkronisering satt på pause. Sjekk nettverk eller innlogging i Innstillinger.")
                        .font(.subheadline).foregroundStyle(.orange)
                }
                if mine && !swapping {
                    Picker("Vis vakter for", selection: $store.person) {
                        Text("Velg medarbeider").tag("")
                        ForEach(store.plan.people, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .padding(.bottom, 6)
                }
                if replacing {
                    ReplacementBar(selected: selected, cancel: { swapping = false }) {
                        swapping = false
                    }
                } else if swapping {
                    swapBar
                } else {
                    HStack {
                        if store.admin || !store.official { Button("Bytt vakter") { swapping = true } }
                        if store.admin {
                            Button("Erstatt assistent") { replacing = true; swapping = true }
                        }
                        if mine {
                            let count = store.plan.requests.filter {
                                $0.status == .pending && (store.admin || $0.recipient == store.shared?.employee)
                            }.count
                            NavigationLink("Forespørsler (\(count))") { RequestList() }
                        }
                    }
                    .buttonStyle(.bordered)
                }
                TabView(selection: $store.week) {
                    ForEach(store.weekPages, id: \.self) { monday in
                        weekPage(monday).tag(monday)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .id(store.weekAnchor)
            }
            .navigationTitle(mine ? "Mine vakter" : "Turnus")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { weekToolbar }
            .sheet(isPresented: $choosingDate) { datePicker }
            .sheet(isPresented: $reviewing) {
                SwapReview(first: parties.first ?? "", partner: parties.last ?? "", selected: selected) {
                    swapping = false
                }
            }
            .onChange(of: swapping) { _, value in
                if !value { replacing = false; selected.removeAll() }
            }
            .onChange(of: store.official) { swapping = false }
            .onChange(of: store.shared?.revision) {
                if swapping && !store.saving {
                    reviewing = false
                    swapping = false
                }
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

    private var parties: [String] {
        var names = Set(selected.values.map { $0.person ?? "" })
        if !store.admin, let me = store.shared?.employee {
            names.remove(me)
            return [me] + names.sorted()
        }
        let hasVacancy = names.remove("") != nil
        return names.sorted() + (hasVacancy ? [""] : [])
    }

    private var swapBar: some View {
        VStack {
            Text(selected.isEmpty ? (store.admin ? "Velg vakter for to assistenter, eller bytt med Ledig" : "Trykk på egne vakter og en kollegas vakter") :
                    parties.map { name in "\(name.isEmpty ? "Ledig" : name): \(selected.values.filter { ($0.person ?? "") == name }.count)" }.joined(separator: " ↔ "))
            HStack {
                Button("Avbryt") { swapping = false }
                Button("Se bytte (\(selected.count))") { reviewing = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(parties.count != 2 || !parties.allSatisfy { name in selected.values.contains { ($0.person ?? "") == name } })
            }
        }
    }

    private func swapTarget(_ day: Int, _ shift: Shift) -> SwapTarget {
        let pick = SwapPick(day: day, id: shift.id)
        let owner = shift.person ?? ""
        let available = store.admin || owner == store.shared?.employee || store.plan.swapPartners?.contains(owner) == true
        let enabled = (store.admin || !owner.isEmpty) && available && (parties.count < 2 || parties.contains(owner))
        let chosen = selected[pick] != nil
        return SwapTarget(enabled: replacing || enabled, chosen: chosen) {
            selected[pick] = chosen ? nil : shift
        }
    }

    @ViewBuilder
    private func weekPage(_ monday: Int) -> some View {
        let days = (monday..<(monday + 7)).filter { !mine || !visibleShifts($0).isEmpty }
        if days.isEmpty {
            ContentUnavailableView(
                store.person.isEmpty ? "Velg medarbeider" : "Ingen vakter denne uken",
                systemImage: "calendar.badge.checkmark"
            )
        } else if compact && !mine && !typeSize.isAccessibilitySize {
            List(days, id: \.self) { day in
                if swapping {
                    CompactDay(day: day, selection: { swapTarget(day, $0) })
                } else if store.admin || !store.official {
                    Button { editing = day } label: {
                        CompactDay(day: day)
                    }.buttonStyle(.plain)
                } else {
                    CompactDay(day: day)
                }
            }
            .listStyle(.plain)
        } else {
            List {
                ForEach(days, id: \.self) { day in
                    Section {
                        let shifts = visibleShifts(day)
                        if shifts.isEmpty {
                            Text("Ingen vakter").foregroundStyle(.secondary)
                        }
                        ForEach(shifts) { shift in
                            ShiftRow(shift: shift).modifier(swapping ? swapTarget(day, shift) : SwapTarget())
                        }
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
                            if !swapping && (!store.official || (store.admin && !mine)) {
                                Button(store.admin ? "Rediger" : "Foreslå") { editing = day }
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                        .textCase(nil)
                    }
                }
            }
            .listSectionSpacing(.compact)
        }
    }

    @ToolbarContentBuilder
    private var weekToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if store.admin {
                Label("Admin", systemImage: "pencil.circle.fill")
                    .labelStyle(.titleAndIcon).font(.subheadline).foregroundStyle(.teal)
            }
        }
        if !mine {
            ToolbarItem(placement: .topBarTrailing) { PDFExportButton() }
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

    private var datePicker: some View {
        NavigationStack {
            DatePicker("Dato", selection: $selectedDate, displayedComponents: .date)
                .datePickerStyle(.graphical).padding()
                .navigationTitle("Gå til dato")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    Button("Vis uke") {
                        let monday = Days.monday(Days.number(selectedDate))
                        store.week = min(Self.weekLimit * 7, max(-Self.weekLimit * 7, monday))
                        choosingDate = false
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }

    private var weekHeader: some View {
        HStack {
            Button { withAnimation { store.week -= 7 } } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.accessibilityLabel("Forrige uke")
                .disabled(store.week <= -Self.weekLimit * 7)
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
            Button { withAnimation { store.week += 7 } } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }.accessibilityLabel("Neste uke")
                .disabled(store.week >= Self.weekLimit * 7)
        }
        .padding(.horizontal).padding(.vertical, 10)
    }
}

struct SwapTarget: ViewModifier {
    var enabled = false
    var chosen = false
    var toggle: (() -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let toggle {
            Button(action: toggle) {
                content.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.45)
            .background(chosen ? Color.teal.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                if chosen { RoundedRectangle(cornerRadius: 5).stroke(Color.teal, lineWidth: 2).allowsHitTesting(false) }
            }
            .accessibilityAddTraits(chosen ? .isSelected : [])
        } else {
            content
        }
    }
}

struct CompactDay: View {
    @Environment(Store.self) private var store
    let day: Int
    var selection: ((Shift) -> SwapTarget)?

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
                    .modifier(selection?(shift) ?? SwapTarget())
                }
            }
            Spacer(minLength: 0)
            if store.plan.exceptions[day] != nil {
                Image(systemName: "calendar.badge.clock").foregroundStyle(.teal)
                    .accessibilityLabel("Datoendring")
            }
            if selection != nil {
                Image(systemName: "arrow.left.arrow.right").foregroundStyle(.teal)
                    .accessibilityLabel("Bytt vakter")
            } else if !store.official {
                Image(systemName: "arrow.left.arrow.right").foregroundStyle(.secondary)
                    .accessibilityLabel(store.admin ? "Rediger internt" : "Foreslå endring")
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

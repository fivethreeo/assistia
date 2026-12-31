import SwiftUI

struct DayEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let day: Int
    private let draftID: UUID?
    private let initial: [Shift]
    private let applyProposal: (([Shift]) -> Void)?
    @State private var repeating = false
    @State private var shifts: [Shift]
    @State private var draft: Shift?
    @State private var reset = false

    init(day: Int, plan: Schedule, rotation: Rotation? = nil,
         proposed: [Shift]? = nil, applyProposal: (([Shift]) -> Void)? = nil) {
        self.day = day
        draftID = rotation?.id
        self.applyProposal = applyProposal
        initial = proposed ?? rotation?.days[day] ?? plan.shifts(day)
        _shifts = State(initialValue: initial)
    }

    private var hasException: Bool { applyProposal == nil && draftID == nil && store.plan.exceptions[day] != nil }
    private var template: [Shift] { store.plan.template(day) }
    private var changed: Bool { shifts != (repeating ? template : initial) }

    var body: some View {
        NavigationStack {
            List {
                if draftID == nil && applyProposal == nil {
                    Section {
                        Picker("Endre", selection: $repeating) {
                            Text("Kun denne datoen").tag(false)
                            Text("Fast turnus").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .disabled(changed)
                        .onChange(of: repeating) { _, value in
                            shifts = value ? template : store.plan.shifts(day)
                        }
                    } footer: {
                        if repeating {
                            let rotation = store.plan.active(day)
                            Text("Endrer \(rotation.name), uke \(rotation.index(day) / 7 + 1), hver \(Days.label(day, "EEEE")). Datoendringer beholdes.")
                        } else {
                            Text("Hele dagen lagres separat og følger ikke senere endringer i fast turnus.")
                        }
                    }
                }
                Section("Vakter") {
                    ForEach(shifts) { shift in
                        Button { draft = shift } label: {
                            ShiftRow(shift: shift)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { shifts.remove(atOffsets: $0) }
                    .onMove { shifts.move(fromOffsets: $0, toOffset: $1) }
                    Button {
                        if let type = store.plan.types.first { draft = Shift(code: type.code) }
                    } label: {
                        Label("Legg til vakt", systemImage: "plus.circle.fill")
                    }
                }
                if !repeating && hasException {
                    Button("Gjenopprett fast turnus", role: .destructive) { reset = true }
                        .confirmationDialog("Fjerne datoendringen?", isPresented: $reset) {
                            Button("Gjenopprett", role: .destructive) {
                                var next = store.plan
                                next.exceptions[day] = nil
                                save(next)
                            }
                        }
                }
            }
            .navigationTitle(draftID == nil ? Days.label(day, "d. MMMM yyyy") : "Utkast · \(Days.label(day, "EEEE"))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(applyProposal == nil ? "Lagre" : "Ferdig") {
                        if let applyProposal {
                            applyProposal(shifts)
                            dismiss()
                            return
                        }
                        var next = store.plan
                        if let draftID {
                            guard let i = next.drafts.firstIndex(where: { $0.id == draftID }) else { return }
                            next.drafts[i].days[day] = shifts
                        } else if repeating {
                            next.setTemplate(shifts, day: day)
                        } else {
                            next.exceptions[day] = shifts
                        }
                        save(next)
                    }.disabled(!changed)
                }
            }
            .sheet(item: $draft) { shift in
                ShiftEditor(shift: shift, existing: shifts.contains { $0.id == shift.id }) { replacement in
                    if let i = shifts.firstIndex(where: { $0.id == shift.id }) {
                        shifts.replaceSubrange(i...i, with: replacement)
                    } else {
                        shifts += replacement
                    }
                }
            }
        }
        .interactiveDismissDisabled(changed)
        .modifier(SaveError())
    }

    private func save(_ next: Schedule) {
        Task { if await store.save(next) { dismiss() } }
    }
}

struct ShiftEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var shift: Shift
    let existing: Bool
    let apply: ([Shift]) -> Void
    @State private var splitting = false
    @State private var cut = 720
    @State private var second: String?

    private var result: [Shift]? {
        if shift.start != nil && shift.start == shift.end { return nil }
        return splitting ? shift.split(at: cut, secondPerson: second) : [shift]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Vakttype", selection: $shift.code) {
                        ForEach(store.plan.types) { type in
                            Text("\(type.code) · \(type.name)").tag(type.code)
                        }
                    }
                    personPicker("Medarbeider", $shift.person)
                }
                Section {
                    Toggle("Angi klokkeslett", isOn: Binding(
                        get: { shift.start != nil },
                        set: { enabled in
                            let night = store.plan.types.first { $0.code == shift.code }?.night == true
                            shift.start = enabled ? (night ? 1200 : 480) : nil
                            shift.end = enabled ? (night ? 480 : 960) : nil
                            shift.nextDay = false
                            splitting = false
                        }
                    ))
                    if shift.start != nil {
                        timePicker("Fra", Binding(get: { shift.start ?? 0 }, set: { shift.start = $0 }))
                        timePicker("Til", Binding(get: { shift.end ?? 0 }, set: { shift.end = $0 }))
                        Toggle("Starter neste dag", isOn: $shift.nextDay)
                    }
                } footer: {
                    Text("Slutt før start betyr at vakten går over midnatt.")
                }
                Section {
                    Toggle("Del vakt", isOn: $splitting)
                        .disabled(shift.start == nil)
                        .onChange(of: splitting) { _, enabled in
                            if enabled, let start = shift.start, let end = shift.end {
                                cut = (start + (end - start + 1440) % 1440 / 2) % 1440
                            }
                        }
                    if splitting {
                        timePicker("Bytte", $cut)
                        personPicker("Andre del", $second)
                    }
                } footer: {
                    if shift.start == nil {
                        Text("Angi klokkeslett for å dele vakten.")
                    } else if result == nil {
                        Text("Sjekk tidene. Start og slutt må være ulike, og byttet må være innenfor vakten.")
                            .foregroundStyle(.red)
                    }
                }
                if existing {
                    Button("Slett vakt", role: .destructive) {
                        apply([])
                        dismiss()
                    }
                }
            }
            .navigationTitle(existing ? "Rediger vakt" : "Ny vakt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ferdig") {
                        if let result { apply(result); dismiss() }
                    }.disabled(result == nil)
                }
            }
        }
    }

    private func personPicker(_ title: String, _ person: Binding<String?>) -> some View {
        Picker(title, selection: person) {
            Text("Ledig").tag(nil as String?)
            ForEach(store.plan.people, id: \.self) { Text($0).tag(Optional($0)) }
        }
    }

    private func timePicker(_ title: String, _ minutes: Binding<Int>) -> some View {
        DatePicker(title, selection: Binding(
            get: { Days.epoch.addingTimeInterval(Double(minutes.wrappedValue * 60)) },
            set: {
                let components = Days.calendar.dateComponents([.hour, .minute], from: $0)
                minutes.wrappedValue = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            }
        ), displayedComponents: .hourAndMinute)
    }
}

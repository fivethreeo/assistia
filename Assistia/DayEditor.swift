import SwiftUI

struct DayEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let day: Int
    private let draftID: UUID?
    private let initial: [Shift]
    private let applyProposal: (([Shift]) -> Void)?
    private let direct: Bool
    @State private var repeating = false
    @State private var shifts: [Shift]
    @State private var draft: Shift?
    @State private var reset = false

    init(day: Int, plan: Schedule, rotation: Rotation? = nil,
         proposed: [Shift]? = nil, direct: Bool = false, applyProposal: (([Shift]) -> Void)? = nil) {
        self.day = day
        self.direct = direct
        draftID = rotation?.id
        self.applyProposal = applyProposal
        initial = proposed ?? rotation?.days[day] ?? plan.shifts(day)
        _shifts = State(initialValue: initial)
    }

    private var hasException: Bool { applyProposal == nil && draftID == nil && store.plan.exceptions[day] != nil }
    private var template: [Shift] { store.plan.template(day) }
    private var changed: Bool { shifts != (repeating ? template : initial) }
    private var scope: String {
        if draftID != nil { return "Utkast · ikke publisert" }
        if applyProposal != nil { return direct ? "Kun intern arbeidsplan" : "Forslag · ikke godkjent" }
        return repeating ? "Offisiell · fast turnus" : "Offisiell · kun denne datoen"
    }
    private var saveTitle: String {
        if applyProposal != nil { return "Ferdig" }
        if draftID != nil { return "Lagre utkast" }
        return repeating ? "Lagre fast turnus" : "Lagre offisielt"
    }

    var body: some View {
        NavigationStack {
            List {
                Text(scope).font(.headline).foregroundStyle(direct ? Color.orange : .indigo)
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
                        draft = store.plan.types.first?.newShift()
                    } label: {
                        Label("Legg til vakt", systemImage: "plus.circle.fill")
                    }
                }
                if !repeating && hasException {
                    Button("Gjenopprett fast turnus", role: .destructive) { reset = true }
                        .confirmationDialog("Fjerne datoendringen?", isPresented: $reset) {
                            Button("Gjenopprett", role: .destructive) {
                                save(ScheduleEdit(kind: "reset", day: day))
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
                    Button(saveTitle) {
                        if let applyProposal {
                            applyProposal(shifts)
                            dismiss()
                            return
                        }
                        if let draftID {
                            guard var rotation = store.plan.drafts.first(where: { $0.id == draftID }) else { return }
                            rotation.days[day] = shifts
                            save(ScheduleEdit(kind: "draft", draft: rotation))
                        } else {
                            save(ScheduleEdit(kind: repeating ? "template" : "date", day: day, shifts: shifts))
                        }
                    }.disabled(!changed)
                }
            }
            .sheet(item: $draft) { shift in
                ShiftEditor(shift: shift, existing: shifts.contains { $0.id == shift.id }, scope: scope) { replacement in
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

    private func save(_ next: ScheduleEdit) {
        Task { if await store.save(next) { dismiss() } }
    }
}

struct ShiftEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var shift: Shift
    let existing: Bool
    let scope: String
    let apply: ([Shift]) -> Void
    @State private var splitting = false
    @State private var cut = 720
    @State private var first: String?
    @State private var second: String?

    private var result: [Shift]? {
        if shift.start == shift.end { return nil }
        if !splitting { return [shift] }
        return shift.split(at: cut, firstPerson: first, secondPerson: second)
    }

    var body: some View {
        NavigationStack {
            Form {
                Text(scope).font(.headline)
                Section {
                    Picker("Vakttype", selection: Binding(
                        get: { shift.code },
                        set: { code in
                            guard let old = store.plan.types.first(where: { $0.code == shift.code }),
                                  let new = store.plan.types.first(where: { $0.code == code }) else { return }
                            shift.changeType(from: old, to: new)
                        }
                    )) {
                        ForEach(store.plan.types) { type in
                            Text("\(type.code) · \(type.name) · \(type.newShift().hours)").tag(type.code)
                        }
                    }
                    if !splitting { personPicker("Medarbeider", $shift.person) }
                }
                Section {
                    ShiftTimePicker(title: "Fra", minutes: $shift.start)
                    ShiftTimePicker(title: "Til", minutes: $shift.end)
                    Toggle("Starter neste dag", isOn: $shift.nextDay)
                } footer: {
                    Text("Slutt før start betyr at vakten går over midnatt.")
                }
                Section {
                    Toggle("Del vakt", isOn: $splitting)
                        .onChange(of: splitting) { _, enabled in
                            if enabled {
                                first = shift.person
                                second = nil
                                cut = (shift.start + (shift.end - shift.start + 1440) % 1440 / 2) % 1440
                            }
                        }
                    if splitting {
                        ShiftTimePicker(title: "Bytte", minutes: $cut)
                        personPicker("Første del · \(Shift.clock(shift.start))–\(Shift.clock(cut))", $first)
                        personPicker("Andre del · \(Shift.clock(cut))–\(Shift.clock(shift.end))", $second)
                    }
                } footer: {
                    if result == nil {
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

}

struct ShiftTimePicker: View {
    let title: String
    let minutes: Binding<Int>

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 0) {
                Picker("\(title) · time", selection: Binding(
                    get: { minutes.wrappedValue / 60 },
                    set: { minutes.wrappedValue = $0 * 60 + minutes.wrappedValue % 60 }
                )) {
                    ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)) }
                }
                Text(":")
                Picker("\(title) · minutt", selection: Binding(
                    get: { minutes.wrappedValue % 60 },
                    set: { minutes.wrappedValue = minutes.wrappedValue / 60 * 60 + $0 }
                )) {
                    ForEach(0..<60, id: \.self) { Text(String(format: "%02d", $0)) }
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .monospacedDigit()
        }
    }
}

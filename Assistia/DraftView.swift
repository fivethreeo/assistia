import SwiftUI

struct DraftView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var week = 0
    @State private var editing: Slot?
    @State private var configuring = false
    @State private var replaceAll = false
    @State private var publishing = false
    @State private var deleting = false
    @State private var replacing = false
    @State private var selected: [SwapPick: Shift] = [:]

    private struct Slot: Identifiable { let id: Int }

    var body: some View {
        NavigationStack {
            if let draft = store.plan.drafts.first(where: { $0.id == id }) {
                List {
                    Section {
                        Button { configuring = true } label: {
                            LabeledContent("Navn, start og lengde",
                                           value: Days.label(draft.start, "d. MMM yyyy"))
                        }
                        .disabled(replacing)
                    } footer: {
                        Text("Bare synlig for administrator. Lagrede endringer påvirker ikke publisert turnus.")
                    }
                    Section {
                        Stepper("Uke \(week + 1) av \(draft.weeks)", value: $week, in: 0...(draft.weeks - 1))
                        if replacing {
                            ReplacementBar(selected: selected, draft: draft, cancel: finishReplacement, done: finishReplacement)
                        } else {
                            Button("Erstatt assistent") { replacing = true }
                        }
                        let offset = min(week, draft.weeks - 1) * 7
                        ForEach(offset..<(offset + 7), id: \.self) { i in
                            if replacing { daySummary(i, draft.days[i]) }
                            else {
                                Button { editing = Slot(id: i) } label: {
                                    daySummary(i, draft.days[i])
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Section {
                        let vacancies = draft.days.joined().filter { $0.person == nil }.count
                        let empty = draft.days.filter(\.isEmpty).count
                        LabeledContent("Ledige vakter", value: "\(vacancies)")
                        LabeledContent("Dager uten vakter", value: "\(empty)")
                        ForEach(draft.overlappingDays, id: \.self) { slot in
                            Button {
                                week = slot / 7
                                editing = Slot(id: slot)
                            } label: {
                                Label("Overlapp · uke \(slot / 7 + 1), \(Days.label(slot, "EEEE"))",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                            }
                        }
                    } header: {
                        Text("Sjekk før publisering")
                    } footer: {
                        Text("Overlapp sjekkes bare i utkastet, for vakter med medarbeider.")
                    }
                    .disabled(replacing)
                    Section {
                        Picker("Publisering", selection: $replaceAll) {
                            Text("Bytt fra startdato").tag(false)
                            Text("Erstatt alle datoer").tag(true)
                        }
                        let until = store.plan.scheduled.first { $0.start > draft.start }?.start ?? Int.max
                        let affected = store.plan.exceptions.keys.filter { replaceAll || ($0 >= draft.start && $0 < until) }.count
                        LabeledContent("Berørte datoendringer", value: "\(affected)")
                        Button("Publiser turnus") { publishing = true }
                            .confirmationDialog("Publisere «\(draft.name)»? \(affected) datoendringer i perioden.",
                                                isPresented: $publishing, titleVisibility: .visible) {
                                Button(affected == 0 ? "Publiser" : "Publiser og behold datoendringer") { publish(keep: true) }
                                if affected > 0 {
                                    Button("Publiser og fjern datoendringer", role: .destructive) { publish(keep: false) }
                                }
                                Button("Avbryt", role: .cancel) {}
                            }
                    } footer: {
                        if replaceAll {
                            Text("Gjelder også bakover i tid. Alle publiserte turnuser flyttes til utkast. Startdatoen bestemmer uke 1.")
                        } else {
                            Text("Fra \(Days.label(draft.start, "EEEE d. MMM yyyy")) i uke 1 til neste planlagte bytte. En turnus med samme startdato flyttes til utkast.")
                        }
                    }
                    .disabled(replacing)
                    Section {
                        Button("Slett utkast", role: .destructive) { deleting = true }
                            .disabled(replacing)
                            .confirmationDialog("Slette utkastet?", isPresented: $deleting) {
                                Button("Slett", role: .destructive) {
                                    let next = ScheduleEdit(kind: "removeDraft", id: id)
                                    Task { if await store.save(next) { dismiss() } }
                                }
                            }
                    }
                }
                .navigationTitle(draft.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Lukk") { dismiss() } }
                .sheet(item: $editing) { slot in
                    DayEditor(day: slot.id, plan: store.plan, rotation: draft)
                }
                .sheet(isPresented: $configuring) {
                    DraftSettings(rotation: draft)
                }
                .onChange(of: draft.weeks) { _, count in week = min(week, count - 1) }
            }
        }
        .modifier(SaveError())
    }

    private func daySummary(_ day: Int, _ shifts: [Shift]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(Days.label(day, "EEEE").capitalized).font(.headline)
            if shifts.isEmpty { Text("Ingen vakter").foregroundStyle(.secondary) }
            ForEach(shifts) { shift in
                let pick = SwapPick(day: day, id: shift.id)
                let target = SwapTarget(enabled: true, chosen: selected[pick] != nil) {
                    selected[pick] = selected[pick] == nil ? shift : nil
                }
                ShiftRow(shift: shift).modifier(replacing ? target : SwapTarget())
            }
        }
    }

    private func finishReplacement() {
        replacing = false
        selected.removeAll()
    }

    private func publish(keep: Bool) {
        guard let draft = store.plan.drafts.first(where: { $0.id == id }) else { return }
        let next = ScheduleEdit(kind: "publish", draft: draft, all: replaceAll, keep: keep)
        Task { if await store.save(next) { dismiss() } }
    }
}

struct DraftSettings: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var start: Date
    @State private var weeks: Int
    @State private var confirm = false
    let rotation: Rotation

    init(rotation: Rotation) {
        self.rotation = rotation
        _name = State(initialValue: rotation.name)
        _start = State(initialValue: Days.date(rotation.start))
        _weeks = State(initialValue: rotation.weeks)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Navn", text: $name)
                    DatePicker("Startdato", selection: $start, displayedComponents: .date)
                    Stepper("\(weeks) uker", value: $weeks, in: 1...52)
                } footer: {
                    Text("Starter på valgt ukedag i uke 1. Nye uker er tomme.")
                }
            }
            .navigationTitle("Rediger utkast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lagre") {
                        if weeks < rotation.weeks { confirm = true } else { save() }
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Uker etter uke \(weeks) slettes fra utkastet.", isPresented: $confirm, titleVisibility: .visible) {
                Button("Forkort utkast", role: .destructive) { save() }
            }
        }
        .modifier(SaveError())
    }

    private func save() {
        var draft = rotation
        draft.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.start = Days.number(start)
        draft.resize(weeks)
        let next = ScheduleEdit(kind: "draft", draft: draft)
        Task { if await store.save(next) { dismiss() } }
    }
}

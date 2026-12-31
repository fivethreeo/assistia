import Foundation

// Civil day numbers keep one-off changes on the same date across DST and time zones.
enum Days {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return calendar
    }

    static var epoch: Date {
        calendar.date(from: DateComponents(year: 2024, month: 1, day: 1))!
    }

    static func number(_ date: Date) -> Int {
        calendar.dateComponents([.day], from: epoch, to: calendar.startOfDay(for: date)).day!
    }

    static func date(_ number: Int) -> Date {
        calendar.date(byAdding: .day, value: number, to: epoch)!
    }

    static func monday(_ day: Int) -> Int {
        day - ((day % 7 + 7) % 7)
    }

    static func label(_ day: Int, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nb_NO")
        formatter.calendar = calendar
        formatter.dateFormat = format
        return formatter.string(from: date(day))
    }
}

struct ShiftType: Codable, Equatable, Identifiable {
    var code: String
    var name: String
    var night: Bool
    var id: String { code }

    func newShift(person: String? = nil) -> Shift {
        Shift(code: code, person: person, start: night ? 1320 : 600, end: night ? 600 : 1320)
    }
}

struct Shift: Codable, Identifiable, Equatable {
    var id = UUID()
    var code: String
    var person: String?
    var start: Int
    var end: Int
    var nextDay = false

    mutating func changeType(from old: ShiftType, to new: ShiftType) {
        let previous = old.newShift()
        if !nextDay && start == previous.start && end == previous.end {
            let defaults = new.newShift()
            start = defaults.start
            end = defaults.end
        }
        code = new.code
    }

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    var hours: String {
        return (nextDay ? "+1 " : "") + Self.clock(start) + "–" + Self.clock(end) + (end < start ? " (+1)" : "")
    }

    func split(at minute: Int, secondPerson: String?) -> [Shift]? {
        guard start != end else { return nil }
        let duration = (end - start + 1440) % 1440
        let offset = (minute - start + 1440) % 1440
        guard offset > 0, offset < duration else { return nil }
        var first = self
        first.end = minute
        return [first, Shift(code: code, person: secondPerson, start: minute, end: end,
                             nextDay: nextDay || minute < start)]
    }
}

extension Shift {
    static let legacyTypes = CodingUserInfoKey(rawValue: "legacyShiftTypes")!

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        code = try values.decode(String.self, forKey: .code)
        person = try values.decodeIfPresent(String.self, forKey: .person)
        nextDay = try values.decode(Bool.self, forKey: .nextDay)
        if let start = try values.decodeIfPresent(Int.self, forKey: .start),
           let end = try values.decodeIfPresent(Int.self, forKey: .end) {
            self.start = start
            self.end = end
        } else {
            // Build 1 omitted both fields for untimed shifts, including custom types.
            let types = decoder.userInfo[Self.legacyTypes] as? [ShiftType]
            let savedCode = code
            let type = types?.first { $0.code == savedCode }
                ?? ShiftType(code: savedCode, name: "", night: ["NV", "NVH", "NVS"].contains(savedCode))
            let defaults = type.newShift()
            start = defaults.start
            end = defaults.end
        }
    }
}

struct Rotation: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var start: Int
    var days: [[Shift]]

    var weeks: Int { days.count / 7 }

    func index(_ day: Int) -> Int {
        let offset = (day - Days.monday(start)) % days.count
        return offset < 0 ? offset + days.count : offset
    }

    mutating func resize(_ weeks: Int) {
        days = Array(days.prefix(weeks * 7))
        days += Array(repeating: [], count: weeks * 7 - days.count)
    }

    var overlappingDays: [Int] {
        // Include the next cycle's Monday when checking a Sunday night.
        var intervals: [String: [(Int, Int, Int)]] = [:]
        var result = Set<Int>()
        for day in 0...days.count {
            let slot = day % days.count
            for shift in days[slot] {
                guard let person = shift.person else { continue }
                let start = shift.start
                let end = shift.end
                let from = (day + (shift.nextDay ? 1 : 0)) * 1440 + start
                let to = from + (end - start + 1440) % 1440
                for (otherStart, otherEnd, otherSlot) in intervals[person] ?? []
                    where from < otherEnd && otherStart < to {
                    result.insert(slot)
                    result.insert(otherSlot)
                }
                intervals[person, default: []].append((from, to, slot))
            }
        }
        return result.sorted()
    }
}

struct ChangeRequest: Identifiable, Codable, Equatable {
    enum Status: String, Codable {
        case pending = "Venter på svar"
        case approved = "Godkjent"
        case rejected = "Avslått"
        case outdated = "Utgått"
    }

    var id = UUID()
    var author: String
    var note: String
    var before: [Int: [Shift]]
    var after: [Int: [Shift]]
    var status: Status = .pending
}

struct Schedule: Codable, Equatable {
    var base: Rotation
    var scheduled: [Rotation] = []
    var drafts: [Rotation] = []
    var exceptions: [Int: [Shift]] = [:]
    var requests: [ChangeRequest] = []
    private(set) var internalDays: [Int: [Shift]] = [:]
    var people: [String]
    var types: [ShiftType]

    static func printed() -> Schedule {
        let rows: [[(String?, String?)]] = [
            [("Emil","Noah"), ("Emil","Noah"), ("Sara",nil), ("Sara",nil),
             ("Nora","Liv"), ("Nora","Liv"), ("Nora","Liv")],
            [("Noah","Iver"), ("Emil","Sara"), ("Emil","Sara"), ("Nora","Sara"),
             ("Noah","Emil"), ("Noah","Emil"), ("Noah","Emil")],
            [("Nora","Iver"), ("Sara","Liv"), ("Sara","Nora"), ("Emil","Nora"),
             ("Iver","Sara"), ("Iver","Sara"), ("Iver","Sara")],
            [("Nora","Iver"), ("Noah","Liv"), (nil,"Emil"), (nil,"Emil"),
             ("Liv","Nora"), ("Liv","Nora"), ("Liv","Nora")],
            [("Emil","Sara"), ("Noah","Sara"), ("Nora","Sara"), ("Nora","Liv"),
             ("Emil","Noah"), ("Emil","Noah"), ("Emil","Noah")],
            [("Sara","Iver"), ("Nora","Emil"), ("Liv","Emil"), ("Nora","Emil"),
             ("Sara","Iver"), ("Sara","Iver"), ("Sara","Iver")]
        ]
        let day = ShiftType(code: "DV", name: "Dag", night: false)
        let weekend = ShiftType(code: "DVH", name: "Dag helg", night: false)
        let night = ShiftType(code: "NV", name: "Natt", night: true)
        let weekendNight = ShiftType(code: "NVH", name: "Natt helg", night: true)
        let sundayNight = ShiftType(code: "NVS", name: "Natt søndag", night: true)
        let rotation = rows.flatMap { week in
            week.enumerated().map { i, pair in
                [(i < 5 ? day : weekend).newShift(person: pair.0),
                 (i < 4 ? night : i < 6 ? weekendNight : sundayNight).newShift(person: pair.1)]
            }
        }
        return Schedule(base: Rotation(name: "Grunnturnus", start: 0, days: rotation),
                        people: ["Emil", "Iver", "Liv", "Noah", "Nora", "Sara"],
                        types: [day, weekend, night, weekendNight, sundayNight])
    }

    func active(_ day: Int) -> Rotation {
        scheduled.last { $0.start <= day } ?? base
    }

    func template(_ day: Int) -> [Shift] {
        let rotation = active(day)
        return rotation.days[rotation.index(day)]
    }

    func shifts(_ day: Int) -> [Shift] {
        exceptions[day] ?? template(day)
    }

    func working(_ day: Int) -> [Shift] {
        internalDays[day] ?? shifts(day)
    }

    mutating func propose(author: String, note: String, changes: [Int: [Shift]]) {
        let changed = changes.filter { working($0.key) != $0.value }
        guard people.contains(author), !changed.isEmpty else { return }
        let before = Dictionary(uniqueKeysWithValues: changed.keys.map { ($0, working($0)) })
        requests.append(ChangeRequest(author: author, note: note, before: before, after: changed))
    }

    mutating func decide(_ id: UUID, approve: Bool) {
        guard let i = requests.firstIndex(where: { $0.id == id && $0.status == .pending }) else { return }
        if !approve {
            requests[i].status = .rejected
            return
        }
        guard requests[i].before.allSatisfy({ working($0.key) == $0.value }) else {
            requests[i].status = .outdated
            return
        }
        // Replay in approval order, not submission order, so a swap is always atomic.
        var approved = requests.remove(at: i)
        approved.status = .approved
        requests.append(approved)
        reconcile()
    }

    mutating func reconcile() {
        internalDays.removeAll()
        for i in requests.indices where requests[i].status == .approved {
            let request = requests[i]
            guard request.before.allSatisfy({ working($0.key) == $0.value }) else {
                requests[i].status = .outdated
                continue
            }
            for (day, shifts) in request.after {
                internalDays[day] = shifts == self.shifts(day) ? nil : shifts
            }
        }
        for i in requests.indices where requests[i].status == .pending {
            if !requests[i].before.allSatisfy({ working($0.key) == $0.value }) {
                requests[i].status = .outdated
            }
        }
    }

    mutating func setTemplate(_ shifts: [Shift], day: Int) {
        if let i = scheduled.lastIndex(where: { $0.start <= day }) {
            let slot = scheduled[i].index(day)
            scheduled[i].days[slot] = shifts
        } else {
            let slot = base.index(day)
            base.days[slot] = shifts
        }
    }

    mutating func copy(_ source: Rotation, starting day: Int = Days.number(.now)) {
        var copy = source
        copy.id = UUID()
        copy.name += " – kopi"
        copy.start = day
        drafts.append(copy)
    }

    // Displaced rotations remain editable instead of being lost on publication.
    mutating func publish(_ id: UUID, replaceAll: Bool, keepExceptions: Bool) {
        guard let i = drafts.firstIndex(where: { $0.id == id }) else { return }
        let draft = drafts.remove(at: i)
        if replaceAll {
            drafts += [base] + scheduled
            base = draft
            scheduled = []
        } else {
            if let collision = scheduled.firstIndex(where: { $0.start == draft.start }) {
                drafts.append(scheduled.remove(at: collision))
            }
            scheduled.append(draft)
            scheduled.sort { $0.start < $1.start }
        }
        if !keepExceptions { exceptions = exceptions.filter { active($0.key).id != id } }
    }

    mutating func updateShifts(_ transform: (inout Shift) -> Void) {
        func update(_ rotation: inout Rotation) {
            for i in rotation.days.indices {
                for j in rotation.days[i].indices { transform(&rotation.days[i][j]) }
            }
        }
        update(&base)
        for i in scheduled.indices { update(&scheduled[i]) }
        for i in drafts.indices { update(&drafts[i]) }
        for day in Array(exceptions.keys) {
            for j in exceptions[day]!.indices { transform(&exceptions[day]![j]) }
        }
        for i in requests.indices {
            for day in Array(requests[i].before.keys) {
                for j in requests[i].before[day]!.indices { transform(&requests[i].before[day]![j]) }
                for j in requests[i].after[day]!.indices { transform(&requests[i].after[day]![j]) }
            }
        }
        reconcile()
    }
}

protocol ScheduleService {
    func load() async throws -> Schedule
    func save(_ schedule: Schedule) async throws
}

actor MockServer: ScheduleService {
    let file: URL

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("schedule.json")) {
        self.file = file
    }

    func load() throws -> Schedule {
        guard FileManager.default.fileExists(atPath: file.path) else {
            var plan = Schedule.printed()
            if let url = Bundle.main.url(forResource: "LocalRoster", withExtension: "json") {
                let names = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
                plan.people = plan.people.map { names[$0] ?? $0 }.sorted()
                plan.updateShifts { shift in
                    if let name = shift.person { shift.person = names[name] ?? name }
                }
            }
            return plan
        }
        struct TypeList: Decodable { let types: [ShiftType] }
        let data = try Data(contentsOf: file)
        let decoder = JSONDecoder()
        decoder.userInfo[Shift.legacyTypes] = try decoder.decode(TypeList.self, from: data).types
        return try decoder.decode(Schedule.self, from: data)
    }

    func save(_ schedule: Schedule) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                               withIntermediateDirectories: true)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtection)
        #endif
        try JSONEncoder().encode(schedule).write(to: file, options: options)
    }
}

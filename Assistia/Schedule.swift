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
}

struct Shift: Codable, Identifiable, Equatable {
    var id = UUID()
    var code: String
    var person: String?
    var start: Int?
    var end: Int?
    var nextDay = false

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    var hours: String? {
        guard let start, let end else { return nil }
        return (nextDay ? "+1 " : "") + Self.clock(start) + "–" + Self.clock(end) + (end < start ? " (+1)" : "")
    }

    func split(at minute: Int, secondPerson: String?) -> [Shift]? {
        guard let start, let end, start != end else { return nil }
        let duration = (end - start + 1440) % 1440
        let offset = (minute - start + 1440) % 1440
        guard offset > 0, offset < duration else { return nil }
        var first = self
        first.end = minute
        return [first, Shift(code: code, person: secondPerson, start: minute, end: end,
                             nextDay: nextDay || minute < start)]
    }
}

struct Schedule: Codable, Equatable {
    var anchor = 0
    var rotation: [[Shift]]
    var exceptions: [Int: [Shift]] = [:]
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
        let rotation = rows.flatMap { week in
            week.enumerated().map { i, pair in
                [Shift(code: i < 5 ? "DV" : "DVH", person: pair.0),
                 Shift(code: i < 4 ? "NV" : i < 6 ? "NVH" : "NVS", person: pair.1)]
            }
        }
        return Schedule(rotation: rotation,
                        people: ["Emil", "Iver", "Liv", "Noah", "Nora", "Sara"],
                        types: [
                            ShiftType(code: "DV", name: "Dag", night: false),
                            ShiftType(code: "DVH", name: "Dag helg", night: false),
                            ShiftType(code: "NV", name: "Natt", night: true),
                            ShiftType(code: "NVH", name: "Natt helg", night: true),
                            ShiftType(code: "NVS", name: "Natt søndag", night: true)
                        ])
    }

    var weeks: Int { rotation.count / 7 }

    func index(_ day: Int) -> Int {
        let remainder = (day - anchor) % rotation.count
        return remainder < 0 ? remainder + rotation.count : remainder
    }

    func shifts(_ day: Int) -> [Shift] {
        exceptions[day] ?? rotation[index(day)]
    }

    mutating func configure(start: Int, weeks: Int) {
        anchor = Days.monday(start)
        rotation = Array(rotation.prefix(weeks * 7))
        rotation += Array(repeating: [], count: weeks * 7 - rotation.count)
    }

    mutating func updateShifts(_ transform: (inout Shift) -> Void) {
        for i in rotation.indices {
            for j in rotation[i].indices { transform(&rotation[i][j]) }
        }
        for day in Array(exceptions.keys) {
            for j in exceptions[day]!.indices { transform(&exceptions[day]![j]) }
        }
    }
}

protocol ScheduleService {
    func load() async throws -> Schedule
    func save(_ schedule: Schedule) async throws
}

actor MockServer: ScheduleService {
    let file: URL

    init(file: URL = URL.applicationSupportDirectory.appending(path: "schedule.json")) {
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
        return try JSONDecoder().decode(Schedule.self, from: Data(contentsOf: file))
    }

    func save(_ schedule: Schedule) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                               withIntermediateDirectories: true)
        try JSONEncoder().encode(schedule).write(to: file, options: [.atomic, .completeFileProtection])
    }
}

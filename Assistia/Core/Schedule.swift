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

enum TimeScale {
    static let last = 23 * 60 + 45

    static func tapped(_ fraction: Double) -> Int {
        min(last, max(0, Int((fraction * Double(last) / 60).rounded()) * 60))
    }

    static func moved(_ minutes: Int, ticks: Int, elapsed: Double) -> Int {
        let step = elapsed < 0.8 ? 15 : elapsed < 1.8 ? 30 : 60
        return min(last, max(0, (minutes + 7) / 15 * 15 + ticks * step))
    }
}

struct ShiftType: Codable, Equatable, Identifiable {
    var code: String
    var name: String
    var night: Bool
    var start: Int
    var end: Int
    var id: String { code }

    init(code: String, name: String, night: Bool, start: Int? = nil, end: Int? = nil) {
        self.code = code
        self.name = name
        self.night = night
        self.start = start ?? (night ? 1320 : 600)
        self.end = end ?? (night ? 600 : 1320)
    }

    func newShift(person: String? = nil) -> Shift {
        Shift(code: code, person: person, start: start, end: end)
    }
}

struct Shift: Codable, Identifiable, Equatable {
    var id = UUID()
    var code: String
    var person: String?
    var start: Int
    var end: Int
    var nextDay = false
    var splitFrom: UUID?

    mutating func changeType(from old: ShiftType, to new: ShiftType) {
        if !nextDay && splitFrom == nil && start == old.start && end == old.end {
            start = new.start
            end = new.end
        }
        code = new.code
    }

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    var hours: String {
        return (nextDay ? "+1 " : "") + Self.clock(start) + "–" + Self.clock(end) + (end < start ? " (+1)" : "")
    }

    func split(at minute: Int, firstPerson: String?, secondPerson: String?) -> [Shift]? {
        guard start != end else { return nil }
        let duration = (end - start + 1440) % 1440
        let offset = (minute - start + 1440) % 1440
        guard offset > 0, offset < duration else { return nil }
        var first = self
        first.person = firstPerson
        first.end = minute
        return [first, Shift(code: code, person: secondPerson, start: minute, end: end,
                             nextDay: nextDay || minute < start, splitFrom: id)]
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
    var direct: Bool?
    var official: Bool?
    var revised: Bool?

    var summary: String {
        if status == .approved {
            if official == true { return "Godkjent · offisiell turnus" }
            return direct == true ? "Direkte endring · kun internt" : "Godkjent · kun internt"
        }
        return status.rawValue
    }
}

struct Schedule: Codable, Equatable {
    static let empty = Schedule(base: Rotation(name: "", start: 0, days: Array(repeating: [], count: 7)),
                                people: [], types: [])
    var base: Rotation
    var scheduled: [Rotation] = []
    var drafts: [Rotation] = []
    var exceptions: [Int: [Shift]] = [:]
    var requests: [ChangeRequest] = []
    private(set) var internalDays: [Int: [Shift]] = [:]
    var people: [String]
    var types: [ShiftType]
    var colors: [String: Int]?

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
}

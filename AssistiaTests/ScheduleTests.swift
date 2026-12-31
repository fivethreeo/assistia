import XCTest
@testable import Assistia

final class ScheduleTests: XCTestCase {
    func testTimeScaleAcceleratesWithoutWrapping() {
        XCTAssertEqual(TimeScale.tapped(0.5), 720)
        XCTAssertEqual(TimeScale.moved(600, ticks: 1, elapsed: 0.2), 615)
        XCTAssertEqual(TimeScale.moved(615, ticks: 1, elapsed: 1), 645)
        XCTAssertEqual(TimeScale.moved(645, ticks: -1, elapsed: 2), 585)
        XCTAssertEqual(TimeScale.moved(1395, ticks: 2, elapsed: 2), 1425)
        XCTAssertEqual(TimeScale.moved(15, ticks: -2, elapsed: 1), 0)
    }

    func testTypeTimesOnlyApplyToNewShifts() throws {
        var type = ShiftType(code: "DV", name: "Dag", night: false)
        let existing = type.newShift()
        type.start = 465
        type.end = 945
        let saved = try JSONDecoder().decode(ShiftType.self, from: JSONEncoder().encode(type))
        XCTAssertEqual(saved.newShift().hours, "07:45–15:45")
        XCTAssertEqual(existing.hours, "10:00–22:00")
    }

    func testDefaultTimesAndTypeChanges() {
        let plan = Schedule.printed()
        for shifts in plan.base.days {
            XCTAssertEqual(shifts.map(\.hours), ["10:00–22:00", "22:00–10:00 (+1)"])
        }
        let day = plan.types[0]
        let night = ShiftType(code: "CUSTOM", name: "Natt", night: true)
        var shift = day.newShift()
        shift.changeType(from: day, to: night)
        XCTAssertEqual(shift.hours, "22:00–10:00 (+1)")
        shift.end = 240
        shift.changeType(from: night, to: day)
        XCTAssertEqual(shift.hours, "22:00–04:00 (+1)")
    }

    func testRotationWrapsBeforeAndAfterAnchor() {
        var plan = Schedule.printed()
        XCTAssertEqual(plan.shifts(-1), plan.shifts(41))
        XCTAssertEqual(plan.shifts(42), plan.shifts(0))
        XCTAssertEqual(plan.base.days.joined().filter { $0.person == nil }.count, 4)
        XCTAssertEqual(plan.shifts(6).map(\.code), ["DVH", "NVS"])
        plan.base.start = 10
        plan.base.resize(3)
        XCTAssertEqual(plan.base.index(6), 20)
        XCTAssertEqual(plan.base.index(28), 0)
    }

    func testOneOffSurvivesTemplateAndCycleChanges() {
        var plan = Schedule.printed()
        plan.exceptions[0] = []
        plan.base.days[0][0].person = nil
        XCTAssertNil(plan.shifts(42)[0].person)
        plan.base.start = 7
        plan.base.resize(7)
        plan.base.days[42] = [plan.types[0].newShift()]
        XCTAssertTrue(plan.shifts(0).isEmpty)
        plan.exceptions[0] = nil
        XCTAssertEqual(plan.shifts(0), plan.base.days[42])
    }

    func testOvernightSplit() throws {
        let shift = Shift(code: "NV", person: "Liv", start: 1200, end: 480)
        let parts = try XCTUnwrap(shift.split(at: 60, firstPerson: "Emil", secondPerson: "Sara"))
        XCTAssertEqual(parts[0].person, "Emil")
        XCTAssertEqual(parts[0].end, parts[1].start)
        XCTAssertTrue(parts[1].nextDay)
        XCTAssertEqual(parts[1].person, "Sara")
        XCTAssertNotEqual(parts[0].id, parts[1].id)
        XCTAssertEqual(parts[1].splitFrom, parts[0].id)
        for minute in [1200, 480, 720] {
            XCTAssertNil(shift.split(at: minute, firstPerson: nil, secondPerson: nil))
        }
    }

    func testOverlapAcrossCycleBoundaryButNotAtHandoff() {
        var rotation = Schedule.printed().base
        rotation.days[41][1].person = "Liv"
        rotation.days[0][0].person = "Liv"
        XCTAssertTrue(rotation.overlappingDays.isEmpty)
        rotation.days[0][0].start = 570
        XCTAssertEqual(rotation.overlappingDays, [0, 41])
    }
}

extension Schedule {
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
}

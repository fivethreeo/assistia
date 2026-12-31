import XCTest
@testable import Assistia

final class ScheduleTests: XCTestCase {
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

    func testLegacyTimesUseSavedTypeAndPreserveCustomHours() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var plan = Schedule.printed()
        let custom = ShiftType(code: "X", name: "Natt", night: true)
        plan.types.append(custom)
        plan.base.days = [[custom.newShift(), Shift(code: "DV", start: 690, end: 840)]]
        let data = try JSONEncoder().encode(plan)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var base = try XCTUnwrap(json["base"] as? [String: Any])
        var days = try XCTUnwrap(base["days"] as? [[[String: Any]]])
        days[0][0]["start"] = nil
        days[0][0]["end"] = nil
        base["days"] = days
        json["base"] = base
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        let loaded = try await MockServer(file: file).load()
        XCTAssertEqual(loaded, plan)
    }

    func testWorkingChangesRequireApprovalAndNeverAlterOfficialShifts() throws {
        var plan = Schedule.printed()
        let first = plan.shifts(0)
        let other = plan.shifts(2)
        var timed = first[0]
        timed.start = 480
        timed.end = 960
        let split = try XCTUnwrap(timed.split(at: 720, secondPerson: "Liv"))
        plan.propose(author: "Liv", note: "", changes: [0: split, 2: []])
        XCTAssertEqual(plan.working(0), first)
        plan.decide(plan.requests[0].id, approve: true)
        XCTAssertEqual(plan.working(0), split)
        XCTAssertTrue(plan.working(2).isEmpty)
        XCTAssertEqual(plan.shifts(0), first)
        XCTAssertEqual(plan.shifts(2), other)
        plan.exceptions[2] = [plan.types[0].newShift()]
        plan.reconcile()
        XCTAssertEqual(plan.requests[0].status, .outdated)
        XCTAssertEqual(plan.working(0), first)
        XCTAssertEqual(plan.working(2), plan.shifts(2))
    }

    func testRejectionAndConflictingProposals() {
        var plan = Schedule.printed()
        plan.propose(author: "Liv", note: "", changes: [1: []])
        plan.decide(plan.requests[0].id, approve: false)
        XCTAssertEqual(plan.requests[0].status, .rejected)
        XCTAssertTrue(plan.internalDays.isEmpty)
        plan.propose(author: "Emil", note: "", changes: [1: []])
        plan.propose(author: "Liv", note: "", changes: [1: [plan.types[0].newShift()], 2: []])
        plan.decide(plan.requests[1].id, approve: true)
        XCTAssertEqual(plan.requests[1].status, .outdated)
        XCTAssertFalse(plan.working(2).isEmpty)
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

    func testMidweekDraftAndSwitch() {
        var plan = Schedule.printed()
        let original = plan.base
        plan.copy(original)
        plan.drafts[0].start = 9
        plan.drafts[0].days[2] = []
        plan.exceptions[10] = []
        XCTAssertEqual(plan.active(9), original)
        XCTAssertFalse(plan.shifts(9).isEmpty)
        let id = plan.drafts[0].id
        plan.publish(id, replaceAll: false, keepExceptions: true)
        XCTAssertEqual(plan.active(8), original)
        XCTAssertEqual(plan.active(9).id, id)
        XCTAssertTrue(plan.shifts(9).isEmpty)
        XCTAssertTrue(plan.shifts(10).isEmpty)
        XCTAssertEqual(plan.shifts(14), original.days[7])
    }

    func testRemovalIsLimitedToPublishedInterval() {
        var plan = Schedule.printed()
        for day in [14, 9] {
            plan.copy(plan.base)
            plan.drafts[0].start = day
            plan.exceptions = [8: [], 9: [], 13: [], 14: []]
            plan.publish(plan.drafts[0].id, replaceAll: false, keepExceptions: false)
        }
        XCTAssertEqual(plan.exceptions.keys.sorted(), [8, 14])
        plan.copy(plan.base)
        let id = plan.drafts[0].id
        plan.publish(id, replaceAll: true, keepExceptions: false)
        XCTAssertEqual(plan.active(-100).id, id)
        XCTAssertTrue(plan.exceptions.isEmpty)
        XCTAssertEqual(plan.drafts.count, 3)
    }

    func testOvernightSplit() throws {
        let shift = Shift(code: "NV", person: "Liv", start: 1200, end: 480)
        let parts = try XCTUnwrap(shift.split(at: 60, secondPerson: "Sara"))
        XCTAssertEqual(parts[0].end, parts[1].start)
        XCTAssertTrue(parts[1].nextDay)
        XCTAssertEqual(parts[1].person, "Sara")
        XCTAssertNotEqual(parts[0].id, parts[1].id)
        for minute in [1200, 480, 720] {
            XCTAssertNil(shift.split(at: minute, secondPerson: nil))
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

    func testMockRoundTrip() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var plan = Schedule.printed()
        plan.exceptions[-1] = plan.shifts(0)
        plan.updateShifts { if $0.person == "Emil" { $0.person = nil } }
        XCTAssertNil(plan.shifts(-1)[0].person)
        try await MockServer(file: file).save(plan)
        let loaded = try await MockServer(file: file).load()
        XCTAssertEqual(loaded, plan)
    }
}

import XCTest
@testable import Assistia

final class ScheduleTests: XCTestCase {
    func testRotationWrapsBeforeAndAfterAnchor() {
        var plan = Schedule.printed()
        XCTAssertEqual(plan.shifts(-1), plan.shifts(41))
        XCTAssertEqual(plan.shifts(42), plan.shifts(0))
        XCTAssertEqual(plan.rotation.joined().filter { $0.person == nil }.count, 4)
        XCTAssertEqual(plan.shifts(6).map(\.code), ["DVH", "NVS"])
        plan.configure(start: 10, weeks: 3)
        XCTAssertEqual(plan.anchor, 7)
        XCTAssertEqual(plan.index(6), 20)
        XCTAssertEqual(plan.index(28), 0)
    }

    func testOneOffSurvivesTemplateAndCycleChanges() {
        var plan = Schedule.printed()
        plan.exceptions[0] = []
        plan.rotation[0][0].person = nil
        XCTAssertNil(plan.shifts(42)[0].person)
        plan.configure(start: 7, weeks: 7)
        XCTAssertTrue(plan.shifts(0).isEmpty)
        plan.exceptions[0] = nil
        XCTAssertEqual(plan.shifts(0), plan.rotation[42])
        XCTAssertTrue(plan.rotation[42].isEmpty)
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

    func testMockRoundTrip() async throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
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

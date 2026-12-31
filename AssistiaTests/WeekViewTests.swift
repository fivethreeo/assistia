#if canImport(UIKit)
import SwiftUI
import XCTest
@testable import Assistia

final class WeekViewTests: XCTestCase {
    @MainActor
    func testOpeningRosterAfterLoginAndChangingWeeks() async throws {
        let store = Store()
        store.apply(SharedSchedule(plan: .printed(), revision: 1, admin: true, employee: nil))
        let initial = store.week
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let appeared = expectation(description: "Roster appeared after sign-in")
        let roster = WeekView(mine: false).environment(store).onAppear { appeared.fulfill() }
        let controller = UIHostingController(rootView: roster)
        window.rootViewController = controller
        window.isHidden = false
        controller.view.layoutIfNeeded()
        await fulfillment(of: [appeared], timeout: 5)
        XCTAssertEqual(store.week, initial)
        for target in [initial + 7, initial + 28, initial - 7000, 365_000 / 7 * 7] {
            store.week = target
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(store.week, target)
            XCTAssertTrue(store.weekPages.contains(target))
            XCTAssertLessThanOrEqual(store.weekPages.count, 9)
        }
    }
}
#endif

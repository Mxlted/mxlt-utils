import XCTest
import MxltCore

final class InstallerEjectionTests: XCTestCase {
    private var policy = InstallerEjection()

    @discardableResult
    private func observe(_ time: TimeInterval, _ windows: Set<Int32> = [],
                         others: Set<Int32> = [], busy: Bool = false) -> Bool {
        policy.observe(openIDs: windows, allIDs: windows.union(others), inUse: busy, now: time)
    }

    func testRequiresObservedWindowThenStableFinalCloseExactlyOnce() {
        XCTAssertFalse(observe(0))
        XCTAssertFalse(observe(2))
        XCTAssertFalse(observe(3, [1, 2], others: [4]))
        XCTAssertFalse(observe(4, [2], others: [4]))
        XCTAssertFalse(observe(6, [2]))
        XCTAssertFalse(observe(7, others: [4]))
        XCTAssertFalse(observe(7.99, others: [4]))
        XCTAssertTrue(observe(8, others: [4]))
        XCTAssertFalse(observe(10))
    }

    func testNavigationAwayIsNotACloseEvenIfThatWindowClosesLater() {
        observe(0, [1, 2])
        XCTAssertFalse(observe(1, others: [2]))
        XCTAssertFalse(observe(2))
        XCTAssertFalse(observe(3))
    }

    func testAReopenedWindowOrTabRestartsConfirmation() {
        observe(0, [3])
        observe(1)
        XCTAssertFalse(observe(1.5, [5]))
        XCTAssertFalse(observe(2))
        XCTAssertTrue(observe(3))
    }

    func testWaitsUntilInstallerOrAppIsFinished() {
        observe(0, [3])
        observe(1)
        XCTAssertFalse(observe(2, busy: true))
        XCTAssertFalse(observe(4, busy: true))
        XCTAssertFalse(observe(5))
        XCTAssertTrue(observe(6))
    }

    func testStaleOrInvalidEvidenceCannotEject() {
        for time in [Double.nan, .infinity, -1, 6] {
            policy = InstallerEjection()
            observe(0, [1])
            observe(1)
            XCTAssertFalse(observe(time))
            XCTAssertFalse(observe(2))
            XCTAssertFalse(observe(3))
        }
        observe(4, [1])
        XCTAssertFalse(policy.observe(openIDs: [2], allIDs: [], inUse: false, now: 5))
        XCTAssertFalse(observe(6))
        XCTAssertFalse(observe(7))
    }
}

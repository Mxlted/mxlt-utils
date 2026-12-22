import Foundation
import os
import XCTest

/// Settings for tests, kept in memory.
///
/// A real suite leaves a file in the user's Library, and macOS holds a folder open for each one
/// removed until it next saves. About 500 at once stop it from loading or saving settings for
/// every app on the Mac until its service restarts, so no test may use one.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private struct Values {
        var saved: [String: Any] = [:]
        var registered: [String: Any] = [:]
    }
    private let values = OSAllocatedUnfairLock(uncheckedState: Values())

    init() { super.init(suiteName: nil)! }

    // Foundation's typed getters and setters all go through these.
    override func object(forKey key: String) -> Any? {
        values.withLockUnchecked { $0.saved[key] ?? $0.registered[key] }
    }
    override func set(_ value: Any?, forKey key: String) {
        values.withLockUnchecked { $0.saved[key] = value }
    }
    override func removeObject(forKey key: String) {
        values.withLockUnchecked { $0.saved[key] = nil }
    }
    override func register(defaults: [String: Any]) {
        values.withLockUnchecked { $0.registered.merge(defaults) { $1 } }
    }
}

final class MemoryDefaultsTests: XCTestCase {
    func testBehavesLikeSettingsButNeverReachesThem() {
        let defaults = MemoryDefaults(), key = "memory-only"
        XCTAssertNil(defaults.object(forKey: key))
        defaults.register(defaults: [key: 2.5])
        XCTAssertEqual(defaults.double(forKey: key), 2.5)

        defaults.set(true, forKey: key)
        XCTAssertTrue(defaults.bool(forKey: key))
        XCTAssertEqual(CFGetTypeID(defaults.object(forKey: key) as CFTypeRef), CFBooleanGetTypeID())
        defaults.set(1.5, forKey: key)
        XCTAssertEqual(defaults.double(forKey: key), 1.5)
        defaults.set(7, forKey: key)
        XCTAssertEqual(defaults.integer(forKey: key), 7)
        defaults.set("3.25", forKey: key)
        XCTAssertEqual(defaults.string(forKey: key), "3.25")
        XCTAssertEqual(defaults.double(forKey: key), 3.25, "Foundation converts strings, and so must this")
        defaults.set(Data([1, 2]), forKey: key)
        XCTAssertEqual(defaults.data(forKey: key), Data([1, 2]))
        XCTAssertNil(defaults.string(forKey: key))

        XCTAssertNil(UserDefaults.standard.object(forKey: key))
        XCTAssertNil(MemoryDefaults().object(forKey: key))
        defaults.removeObject(forKey: key)
        XCTAssertEqual(defaults.double(forKey: key), 2.5)
    }
}

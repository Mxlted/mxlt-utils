import XCTest
@testable import MxltUtils

final class PreferenceSafetyTests: XCTestCase {
    private func profile() -> UserDefaults {
        let suite = "PreferenceSafety.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return defaults
    }

    @MainActor
    func testOnlyStoredBooleansEnableFeaturesAndDestructiveChoices() async {
        for (value, allowed) in [(true as Any, true), (false, false), (1, false), (2, false), ("YES", false)] {
            let defaults = profile()
            for key in ["quit.forceQuitEnabled", "quit.enabled", "scroll.enabled", "quit.quitOnAnyWindow"] {
                defaults.set(value, forKey: key)
            }
            let quit = QuitModel(defaults: defaults)
            XCTAssertEqual(quit.enabled, allowed)
            XCTAssertEqual(quit.forceQuitEnabled, allowed)
            XCTAssertEqual(quit.behavior, allowed ? .everyWindow : .lastWindow)
            XCTAssertEqual(ScrollModel(defaults: defaults).enabled, allowed)
        }
    }

    @MainActor
    func testDamagedRowsKeepProtectionsAndBlockOnlyTheirFeature() async {
        let defaults = profile()
        defaults.set(true, forKey: "quit.enabled")
        let mixed = Data(#"[{"bundleID":"com.editor","name":"Editor"},null,{"bundleID":"COM.editor","name":"Duplicate"},{"bundleID":" ","name":"Bad"}]"#.utf8)
        defaults.set(mixed, forKey: "quit.excludedApplications")
        let quit = QuitModel(defaults: defaults)
        XCTAssertFalse(quit.effectiveEnabled)
        XCTAssertTrue(quit.isExcluded("COM.EDITOR"))
        XCTAssertEqual(quit.exclusions.count, 1)
        XCTAssertEqual(defaults.data(forKey: "quit.excludedApplications"), mixed)
    }

    @MainActor
    func testReviewIsExplicitIndependentAndSurvivesRelaunch() async {
        let defaults = profile()
        let key = "quit.excludedApplications"
        defaults.set(true, forKey: "quit.enabled")
        defaults.set("damaged", forKey: key)
        defaults.set(Data("{}".utf8), forKey: "scroll.exclusions")
        let quit = QuitModel(defaults: defaults)
        let scroll = ScrollModel(defaults: defaults)
        XCTAssertTrue(quit.needsExceptionReview)
        XCTAssertTrue(scroll.needsExceptionReview)
        quit.exclusions = []
        XCTAssertTrue(QuitModel(defaults: defaults).needsExceptionReview)
        quit.confirmExceptions()
        XCTAssertTrue(quit.effectiveEnabled)
        XCTAssertEqual(defaults.string(forKey: key + ".beforeRecovery"), "damaged")
        XCTAssertEqual(QuitModel(defaults: defaults).exclusions, [])
        XCTAssertTrue(ScrollModel(defaults: defaults).needsExceptionReview)
        scroll.confirmExceptions()
        XCTAssertFalse(ScrollModel(defaults: defaults).needsExceptionReview)
        XCTAssertEqual(QuitModel(defaults: defaults).exclusions, [])
    }

    @MainActor
    func testDuplicateCaseIsHarmlessAndDoesNotRewriteData() async {
        let defaults = profile()
        let data = Data(#"[{"bundleID":"example.Editor","name":"A"},{"bundleID":"EXAMPLE.EDITOR","name":"B"}]"#.utf8)
        defaults.set(data, forKey: "scroll.exclusions")
        let model = ScrollModel(defaults: defaults)
        XCTAssertFalse(model.needsExceptionReview)
        XCTAssertEqual(model.exclusions.map(\.name), ["A"])
        XCTAssertEqual(defaults.data(forKey: "scroll.exclusions"), data)
    }
}

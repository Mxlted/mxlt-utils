#!/usr/bin/env swift
import AppKit
import ApplicationServices
import Darwin

// Drives only the disposable fixture through the real WindowServer/event-tap path.
// These are synthetic-input checks, never evidence of physical mouse behavior.
struct CheckFailure: Error, CustomStringConvertible { let description: String }
func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw CheckFailure(description: message) }
}
let arguments = ProcessInfo.processInfo.arguments
func argument(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
    return arguments[index + 1]
}
func number(_ dictionary: [String: Any], _ key: String) -> Double { (dictionary[key] as? NSNumber)?.doubleValue ?? 0 }
func point(_ dictionary: [String: Any]) -> CGPoint { CGPoint(x: number(dictionary, "x"), y: number(dictionary, "y")) }
// Pump the main run loop so NSRunningApplication termination/activation state stays current.
func pause(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
let statePath = argument("--state-path") ?? ""
let scenario = argument("--case") ?? ""
let supported = ["click", "passthrough-click", "wheel", "scroll", "fast-scroll", "nested-scroll", "escape", "quit", "cancel-close", "cancel-close-escape", "replacement", "remaining-window", "tab-remains", "command-remains", "pin-target", "pause-held", "disable-held", "toggle-cycles",
                 "tab-last", "command-last", "middle-tab-last", "middle-tab-remains", "middle-tab-window",
                 "shift-bypass", "fast-click", "stale-replay", "covered-target", "moved-target", "rapid-cancel"]
var restorationErrors: [String] = []
var middleHeld = false
var leftHeld = false
var lastPoint = CGPoint.zero
func mouse(_ type: CGEventType, at location: CGPoint, button: CGMouseButton, flags: CGEventFlags = [], age: Double = 0) throws {
    guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: button) else {
        throw CheckFailure(description: "Could not construct a native mouse event")
    }
    event.flags = flags
    event.setIntegerValueField(.mouseEventClickState, value: 1)
    event.timestamp = CGEventTimestamp((ProcessInfo.processInfo.systemUptime - age) * 1_000_000_000)
    event.post(tap: .cghidEventTap)
    lastPoint = location
    if type == .leftMouseDown { leftHeld = true }
    if type == .leftMouseUp { leftHeld = false }
    if type == .otherMouseDown { middleHeld = true }
    if type == .otherMouseUp { middleHeld = false }
}
func key(_ keyCode: CGKeyCode, flags: CGEventFlags = []) throws {
    // Each test chord owns its synthetic modifiers and releases them even on failure.
    defer {
        if !flags.isEmpty, let release = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: false) {
            release.type = .flagsChanged
            release.flags = []
            release.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
            release.post(tap: .cghidEventTap)
            pause(0.04)
        }
    }
    for pressed in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: pressed) else {
            throw CheckFailure(description: "Could not construct a native key event")
        }
        event.flags = flags
        event.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
        event.post(tap: .cghidEventTap)
        pause(0.04)
    }
}
func readState() throws -> [String: Any] {
    let data = try Data(contentsOf: URL(fileURLWithPath: statePath))
    guard let state = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw CheckFailure(description: "Invalid fixture state")
    }
    return state
}
func windows(_ state: [String: Any]) -> [[String: Any]] { state["windows"] as? [[String: Any]] ?? [] }
func events(_ state: [String: Any]) -> [String] { (state["events"] as? [[String: Any]] ?? []).compactMap { $0["event"] as? String } }
func scroll(_ window: [String: Any]) -> [String: Any] { window[scenario == "nested-scroll" ? "nestedScroll" : "scroll"] as? [String: Any] ?? [:] }

/// Uses the app's real public Settings controls, without synthetic clicks/keys or test hooks.
/// The Settings window must already be open on General and must not cover the fixture anchor.
final class UtilityControls {
    private let application: NSRunningApplication
    private let root: AXUIElement
    let initialScroll: Bool
    let initialPaused: Bool
    let initialQuit: Bool

    init() throws {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.mxlted.mxlt-utils")
            .filter { !$0.isTerminated }
        guard running.count == 1 else { throw CheckFailure(description: "Lifecycle checks need exactly one running mxlt-utils app") }
        application = running[0]
        root = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.12)
        initialScroll = try Self.checkbox("Middle scrolling", root: root)
        initialQuit = try Self.checkbox("Quit on Close", root: root)
        initialPaused = try Self.paused(root: root)
    }
    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }
    private static func find(_ label: String, role: String, root: AXUIElement) throws -> AXUIElement? {
        guard let windows = value(root, kAXWindowsAttribute) as? [AXUIElement], !windows.isEmpty else {
            throw CheckFailure(description: "Open mxlt-utils Settings → General before lifecycle checks")
        }
        var queue = windows
        var visited: [AXUIElement] = []
        let identifiers = ["Middle scrolling": "settings.scroll.enabled", "Quit on Close": "settings.quit.enabled",
                           "Pause all features": "settings.pause", "Resume features": "settings.pause"]
        var identified: [AXUIElement] = []
        var matches: [AXUIElement] = []
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        while !queue.isEmpty {
            try require(visited.count < 400 && ProcessInfo.processInfo.systemUptime < deadline, "mxlt-utils Settings AX traversal exceeded its bound")
            let element = queue.removeFirst()
            if visited.contains(where: { CFEqual($0, element) }) { continue }
            visited.append(element)
            if value(element, kAXRoleAttribute) as? String == role,
               [kAXTitleAttribute, kAXDescriptionAttribute].contains(where: { value(element, $0) as? String == label }) {
                if let id = value(element, kAXIdentifierAttribute) as? String, id == identifiers[label] {
                    identified.append(element)
                }
                matches.append(element)
            }
            if let children = value(element, kAXChildrenAttribute) as? [AXUIElement] { queue.append(contentsOf: children) }
        }
        if !identified.isEmpty { matches = identified }
        try require(matches.count <= 1, "Ambiguous mxlt-utils control: \(label)")
        return matches.first
    }
    private static func checkbox(_ label: String, root: AXUIElement) throws -> Bool {
        guard let element = try find(label, role: kAXCheckBoxRole, root: root),
              let state = value(element, kAXValueAttribute) as? NSNumber else {
            throw CheckFailure(description: "Cannot read the \(label) checkbox; open Settings → General")
        }
        return state.boolValue
    }
    private static func paused(root: AXUIElement) throws -> Bool {
        if try find("Resume features", role: kAXButtonRole, root: root) != nil { return true }
        if try find("Pause all features", role: kAXButtonRole, root: root) != nil { return false }
        throw CheckFailure(description: "Cannot read the public Pause/Resume control")
    }
    private func validate() throws {
        try require(!application.isTerminated && NSRunningApplication(processIdentifier: application.processIdentifier) == application,
                    "The original mxlt-utils process changed; refusing to change controls")
    }
    private func press(_ label: String, role: String) throws {
        try validate()
        guard let element = try Self.find(label, role: role, root: root) else {
            throw CheckFailure(description: "Missing mxlt-utils control \(label)")
        }
        try require(AXUIElementPerformAction(element, kAXPressAction as CFString) == .success,
                    "Could not press mxlt-utils control \(label)")
    }
    func setScroll(_ enabled: Bool) throws {
        if try Self.checkbox("Middle scrolling", root: root) != enabled { try press("Middle scrolling", role: kAXCheckBoxRole) }
        pause(0.2)
        try require(try Self.checkbox("Middle scrolling", root: root) == enabled, "Middle scrolling control did not reach the requested state")
    }
    func setPaused(_ paused: Bool) throws {
        if try Self.paused(root: root) != paused { try press(paused ? "Pause all features" : "Resume features", role: kAXButtonRole) }
        pause(0.2)
        try require(try Self.paused(root: root) == paused, "Pause control did not reach the requested state")
    }
    func assertQuitUnchanged() throws {
        try require(try Self.checkbox("Quit on Close", root: root) == initialQuit, "The scrolling lifecycle changed the Quit on Close setting")
    }
    func restore() throws {
        try setScroll(initialScroll)
        try setPaused(initialPaused)
        try assertQuitUnchanged()
    }
}

func run() throws -> [String: Any] {
    try require(!statePath.isEmpty && supported.contains(scenario), "Usage: swift scripts/run-native-checks.swift --state-path build/fixture-state.json --case \(supported.joined(separator: "|"))")
    try require(CGPreflightPostEventAccess(), "The runner host needs permission to post events. Grant Accessibility to the invoking terminal/app before running.")
    let initial = try readState()
    guard let pid = pid_t(exactly: number(initial, "pid")), pid > 1 else {
        throw CheckFailure(description: "Invalid fixture PID")
    }
    try require(initial["bundleID"] as? String == "com.mxlted.mxlt-utils.fixture", "Refusing a non-fixture state file")
    guard let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == "com.mxlted.mxlt-utils.fixture",
          !app.isTerminated else { throw CheckFailure(description: "The disposable fixture is not running") }
    try require((0..<2).contains(ProcessInfo.processInfo.systemUptime - number(initial, "uptime")), "Fixture state is stale")
    guard let target = windows(initial).last(where: { $0["minimized"] as? Bool == false }) else {
        throw CheckFailure(description: "No visible disposable window")
    }
    guard let windowID = CGWindowID(exactly: number(target, "windowID")), windowID > 0 else {
        throw CheckFailure(description: "Invalid fixture window ID")
    }
    let originalIDs = Set(windows(initial).map { number($0, "windowID") })
    try require(originalIDs.count == windows(initial).count && !originalIDs.contains(0), "Ambiguous starting windows")
    try require(!events(initial).contains("graceful quit requested") && !events(initial).contains("tab close requested"),
                "Use a fresh fixture for each case")
    func validate() throws {
        try require(!app.isTerminated && NSRunningApplication(processIdentifier: pid) == app,
                    "The original fixture process ended; refusing to redirect input")
        let metadata = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]] ?? []
        try require(metadata.contains { number($0, kCGWindowNumber as String) == Double(windowID) && number($0, kCGWindowOwnerPID as String) == Double(pid) },
                    "The original fixture window is invalid; refusing to redirect input")
    }
    func validatePoint(_ location: CGPoint, surface: CGWindowID? = nil) throws {
        try validate()
        try require(NSWorkspace.shared.frontmostApplication == app, "The fixture lost foreground ownership")
        let expected = surface ?? windowID
        let metadata = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let mainTop = NSScreen.screens.first?.frame.maxY ?? 0
        let displays = NSScreen.screens.map { CGRect(x: $0.frame.minX, y: mainTop - $0.frame.maxY,
                                                    width: $0.frame.width, height: $0.frame.height) }
        var canvasLayersByPID: [pid_t: Double] = [:]
        for (bundleID, layer) in [("com.apple.dock", 20.0), ("com.apple.notificationcenterui", 21.0)] {
            let applications = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { !$0.isTerminated }
            if applications.count == 1 { canvasLayersByPID[applications[0].processIdentifier] = layer }
        }
        var checkedSystemHit = false
        var systemHitPID: pid_t?
        func fixtureOwnsSystemHit() -> Bool {
            if !checkedSystemHit {
                checkedSystemHit = true
                let system = AXUIElementCreateSystemWide()
                AXUIElementSetMessagingTimeout(system, 0.12)
                var hit: AXUIElement?
                if AXUIElementCopyElementAtPosition(system, Float(location.x), Float(location.y), &hit) == .success,
                   let hit {
                    var hitPID: pid_t = 0
                    if AXUIElementGetPid(hit, &hitPID) == .success { systemHitPID = hitPID }
                }
            }
            return systemHitPID == pid
        }
        let hit = metadata.first { item in
            guard let bounds = item[kCGWindowBounds as String] as? [String: Any],
                  let rectangle = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return true }
            guard rectangle.contains(location) else { return false }
            guard let alpha = item[kCGWindowAlpha as String] as? NSNumber,
                  alpha.doubleValue.isFinite else { return true }
            guard alpha.doubleValue > 0 else { return false }
            // Newer macOS exposes full-screen system canvases above normal windows.
            // Skip only known unique process/layer pairs, exact display geometry AND a
            // positive AX hit owned by the fixture. Active system UI and unknown AX block.
            if let expectedLayer = canvasLayersByPID[pid_t(number(item, kCGWindowOwnerPID as String))],
               number(item, kCGWindowLayer as String) == expectedLayer,
               displays.contains(rectangle), fixtureOwnsSystemHit() { return false }
            // Display Capture exposes the system cursor in this list. Verify its
            // executable as well as its level; a foreign cursor-level window is a blocker.
            if number(item, kCGWindowLayer as String) == Double(CGWindowLevelForKey(.cursorWindow)),
               let owner = item[kCGWindowOwnerPID as String] as? NSNumber,
               owner.int64Value > 1, owner.int64Value <= Int64(Int32.max) {
                var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
                if proc_pidpath(owner.int32Value, &buffer, UInt32(buffer.count)) > 0 {
                    let path = String(cString: buffer)
                    let systemCursor = path == "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer"
                        || path == "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/Resources/WindowServer"
                    if systemCursor && fixtureOwnsSystemHit() { return false }
                }
            }
            return rectangle.contains(location)
        }
        guard let hit, let bounds = hit[kCGWindowBounds as String] as? [String: Any],
              let rectangle = CGRect(dictionaryRepresentation: bounds as CFDictionary), rectangle.contains(location),
              let alpha = hit[kCGWindowAlpha as String] as? NSNumber, alpha.doubleValue.isFinite, alpha.doubleValue > 0,
              hit[kCGWindowLayer as String] is NSNumber,
              number(hit, kCGWindowOwnerPID as String) == Double(pid),
              number(hit, kCGWindowNumber as String) == Double(expected) else {
            _ = fixtureOwnsSystemHit()
            let nativePID = hit.map { Int(number($0, kCGWindowOwnerPID as String)) }
            let nativeWindow = hit.map { Int(number($0, kCGWindowNumber as String)) }
            let nativeLayer = hit.map { Int(number($0, kCGWindowLayer as String)) }
            throw CheckFailure(description: "The expected fixture surface is not topmost. Refusing input " +
                "(expectedPID=\(pid), nativePID=\(nativePID.map(String.init) ?? "none"), " +
                "nativeWindow=\(nativeWindow.map(String.init) ?? "none"), nativeLayer=\(nativeLayer.map(String.init) ?? "none"), " +
                "systemAXHitPID=\(systemHitPID.map(String.init) ?? "unavailable"))")
        }
    }
    func currentWindow() throws -> [String: Any] {
        let state = try readState()
        try require(number(state, "pid") == Double(pid) && state["bundleID"] as? String == app.bundleIdentifier &&
                    (0..<2).contains(ProcessInfo.processInfo.systemUptime - number(state, "uptime")), "Fixture state changed or is stale")
        guard let window = windows(state).first(where: { number($0, "windowID") == Double(windowID) }) else {
            throw CheckFailure(description: "The original fixture window disappeared")
        }
        return window
    }
    func pressFixtureEscape() throws {
        try validate()
        try require(NSWorkspace.shared.frontmostApplication == app, "Fixture lost keyboard focus")
        try key(53)
    }
    func expectEscapePassthrough() throws {
        let before = number(try readState(), "escapeDowns")
        try pressFixtureEscape()
        try waitFor("The canceled gesture swallowed a subsequent Escape") {
            number(try readState(), "escapeDowns") == before + 1
        }
    }
    func click(_ location: CGPoint, sheetID: CGWindowID? = nil) throws {
        try validate()
        try mouse(.mouseMoved, at: location, button: .left); pause(0.12)
        if let sheetID {
            let owner = try currentWindow()
            try require(number(owner, "sheetID") == Double(sheetID) && number(owner, "sheetParentID") == Double(windowID)
                        && owner["sheet"] as? Bool == true, "The sheet is no longer attached to the target")
            let buttons = owner["sheetButtons"] as? [String: [String: Any]]
            try require(buttons?["Cancel"].map(point) == location, "The native sheet Cancel button moved")
        }
        try validatePoint(location, surface: sheetID)
        try mouse(.leftMouseDown, at: location, button: .left); pause(0.09)
        try mouse(.leftMouseUp, at: location, button: .left)
    }
    func control(_ name: String) throws -> CGPoint {
        let state = try currentWindow()
        guard let points = state["controls"] as? [String: [String: Any]], let value = points[name] else {
            throw CheckFailure(description: "Missing fixture control \(name)")
        }
        return point(value)
    }
    func waitFor(_ description: String, timeout: Double = 3, _ predicate: () throws -> Bool) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        repeat { if try predicate() { return }; pause(0.05) } while ProcessInfo.processInfo.systemUptime < deadline
        throw CheckFailure(description: description)
    }
    func verifySurvivors(_ final: [String: Any]) throws {
        let others = windows(initial).filter { number($0, "windowID") != Double(windowID) }
        let current = windows(final)
        try require(!others.isEmpty && current.count == others.count, "Unexpected survivor count")
        for other in others {
            let matches = current.filter { number($0, "windowID") == number(other, "windowID") }
            guard matches.count == 1, let minimized = other["minimized"] as? Bool,
                  matches[0]["minimized"] as? Bool == minimized else {
                throw CheckFailure(description: "Survivor identity or minimized state changed")
            }
        }
    }
    func verifyExit() throws {
        try waitFor("Expected one graceful last-window quit", timeout: 5) { app.isTerminated }
        let final = try readState()
        try require(number(final, "pid") == Double(pid) && windows(final).isEmpty &&
                    events(final).filter { $0 == "graceful quit requested" }.count == 1 &&
                    events(final).contains("application will terminate"), "Missing clean last-window termination evidence")
    }
    func verifyNoQuit() throws -> [String: Any] {
        pause(3.4)
        let final = try readState()
        try require(!app.isTerminated && NSRunningApplication(processIdentifier: pid) == app &&
                    number(final, "pid") == Double(pid) && final["bundleID"] as? String == app.bundleIdentifier &&
                    (0..<0.5).contains(ProcessInfo.processInfo.systemUptime - number(final, "uptime")) &&
                    !events(final).contains("graceful quit requested"),
                    "Unexpected quit request, exit or changed fixture")
        return final
    }
    func middlePress(_ location: CGPoint, flags: CGEventFlags = [], age: Double = 0) throws {
        try validatePoint(location)
        try mouse(.otherMouseDown, at: location, button: .center, flags: flags, age: age)
    }
    func changeSurface(_ id: CGWindowID, cover: Bool) throws {
        try validate()
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.12)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &raw) == .success,
              let list = raw as? [AXUIElement] else { throw CheckFailure(description: "No fixture AX windows") }
        let matches = list.filter { item in
            var identifier: CFTypeRef?
            return AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &identifier) == .success &&
                identifier as? String == "mxlt-fixture-\(id)"
        }
        guard matches.count == 1 else { throw CheckFailure(description: "Fixture AX surface is ambiguous") }
        if cover {
            try require(AXUIElementPerformAction(matches[0], kAXRaiseAction as CFString) == .success, "Could not raise fixture cover")
        } else {
            guard let frame = target["frame"] as? [String: Any] else { throw CheckFailure(description: "Missing starting frame") }
            var origin = point(frame)
            origin.x += 24
            guard let newOrigin = AXValueCreate(.cgPoint, &origin) else { throw CheckFailure(description: "Invalid position") }
            try require(AXUIElementSetAttributeValue(matches[0], kAXPositionAttribute as CFString, newOrigin) == .success,
                        "Could not move the fixture")
        }
    }
    app.activate(options: [.activateAllWindows]); pause(0.4)
    try validate()
    let originalScroll = scroll(try currentWindow())
    guard let anchorValue = originalScroll["anchor"] as? [String: Any] else { throw CheckFailure(description: "Missing scroll anchor") }
    let anchor = point(anchorValue)
    try validatePoint(anchor)
    try require(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                "The fixture is not frontmost; refusing to inject keyboard or button input")
    defer {
        // Release the injected physical button state even when a check fails mid-gesture.
        if leftHeld { try? mouse(.leftMouseUp, at: lastPoint, button: .left) }
        if middleHeld { try? mouse(.otherMouseUp, at: lastPoint, button: .center) }
    }
    let start = ProcessInfo.processInfo.systemUptime
    switch scenario {
    case "click", "passthrough-click", "fast-click":
        try mouse(.mouseMoved, at: anchor, button: .center); pause(0.1)
        try middlePress(anchor); pause(scenario == "fast-click" ? 0.005 : 0.07)
        try mouse(.otherMouseUp, at: anchor, button: .center); pause(0.4)
        let after = try currentWindow()
        for counter in ["middleDowns", "middleUps", "middleClicks"] {
            try require(number(after, counter) - number(target, counter) == 1, "Short middle click must deliver exactly one \(counter)")
        }
        let expectedReplays = scenario == "passthrough-click" ? 0.0 : 1.0
        for counter in ["replayedDowns", "replayedUps"] {
            try require(number(after, counter) - number(target, counter) == expectedReplays,
                        scenario == "click" ? "The click was not replayed by mxlt-utils; interception is unproven" : "Disabled/excluded scrolling unexpectedly replayed the click")
        }
        try require(number(after, "unmatchedUps") == number(target, "unmatchedUps"), "Middle-up arrived without its down")
        let viewBefore = originalScroll["middle"] as? [String: Any] ?? [:]
        let viewAfter = scroll(after)["middle"] as? [String: Any] ?? [:]
        for counter in ["downs", "ups", "actions"] {
            try require(number(viewAfter, counter) - number(viewBefore, counter) == 1,
                        "Short middle click did not deliver one paired action to the actual content view")
        }
        try require(number(viewAfter, "unmatchedUps") == number(viewBefore, "unmatchedUps"), "Content view received an unmatched middle-up")
        try require(number(scroll(after), "events") == number(originalScroll, "events"), "Short middle click unexpectedly scrolled")
    case "wheel":
        try mouse(.mouseMoved, at: anchor, button: .center); pause(0.1)
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -48, wheel2: -48, wheel3: 0) else {
            throw CheckFailure(description: "Could not construct a native wheel event")
        }
        try validatePoint(anchor)
        event.location = anchor
        event.flags = []
        event.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
        event.post(tap: .cghidEventTap)
        pause(0.3)
        let after = scroll(try currentWindow())
        try require(number(after, "events") > number(originalScroll, "events"), "Ordinary wheel input did not reach the fixture")
        try require(number(after, "taggedEvents") == number(originalScroll, "taggedEvents"), "Ordinary wheel input was rewritten by mxlt-utils")
        try require(number(after, "offsetX") > number(originalScroll, "offsetX") && number(after, "offsetY") > number(originalScroll, "offsetY"), "Ordinary wheel input did not scroll the native view")
    case "scroll", "fast-scroll", "nested-scroll", "escape", "pin-target":
        try mouse(.mouseMoved, at: anchor, button: .center); pause(0.1)
        try middlePress(anchor); pause(0.1)
        var displaced = CGPoint(x: anchor.x + 65, y: anchor.y + 65)
        if scenario == "fast-scroll" {
            let display = NSScreen.screens.compactMap { screen -> CGRect? in
                guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
                return CGDisplayBounds(id.uint32Value)
            }.first { $0.contains(anchor) }
            guard let display else { throw CheckFailure(description: "Cannot resolve the fixture anchor display") }
            displaced = CGPoint(x: min(anchor.x + 650, display.maxX - 2),
                                y: min(anchor.y + 650, display.maxY - 2))
            try require(hypot(displaced.x - anchor.x, displaced.y - anchor.y) >= 650,
                        "fast-scroll needs at least 650 points of down/right travel on the anchor display")
        }
        if scenario == "pin-target" {
            guard let other = windows(initial).first(where: { number($0, "windowID") != Double(windowID) }),
                  let frame = other["frame"] as? [String: Any] else { throw CheckFailure(description: "pin-target needs --windows=2") }
            displaced = CGPoint(x: number(frame, "x") + 10, y: number(frame, "y") + 100)
            try validatePoint(displaced, surface: CGWindowID(number(other, "windowID")))
        }
        try mouse(.otherMouseDragged, at: displaced, button: .center); pause(0.4)
        let moving = scroll(try currentWindow())
        try require(number(moving, "events") > number(originalScroll, "events"), "Holding outside the dead zone did not scroll through the running app")
        try require(number(moving, "taggedEvents") > number(originalScroll, "taggedEvents"), "No scroll event was identified as mxlt-utils output")
        if scenario != "pin-target" {
            try require(number(moving, "offsetX") > number(originalScroll, "offsetX") && number(moving, "offsetY") > number(originalScroll, "offsetY"),
                        "Down/right movement did not advance both native scroll axes; use default direction and a fresh fixture")
        }
        let stationaryStart = ProcessInfo.processInfo.systemUptime
        pause(0.35)
        let stationary = scroll(try currentWindow())
        try require(number(stationary, "taggedEvents") > number(moving, "taggedEvents"), "Scrolling did not continue while the pointer was stationary")
        if scenario == "fast-scroll" {
            let travel = hypot(number(stationary, "deltaX") - number(moving, "deltaX"),
                               number(stationary, "deltaY") - number(moving, "deltaY"))
            let rate = travel / (ProcessInfo.processInfo.systemUptime - stationaryStart)
            try require(rate > 8_000, "Far-distance native scroll delivery did not exceed the old speed ceiling")
        }
        if scenario == "escape" {
            try pressFixtureEscape()
        }
        else { try mouse(.otherMouseDragged, at: anchor, button: .center) }
        pause(0.25)
        let stopped = scroll(try currentWindow())
        pause(0.3)
        try require(number(scroll(try currentWindow()), "events") == number(stopped, "events"), "Scrolling continued after returning to the dead zone or Escape")
        if scenario == "escape" {
            try require(number(try readState(), "escapeDowns") == number(initial, "escapeDowns"),
                        "The Escape that canceled scrolling reached the fixture")
            try expectEscapePassthrough()
        }
        try mouse(.otherMouseUp, at: lastPoint, button: .center); pause(0.25)
        let released = try currentWindow()
        pause(0.3)
        try require(number(scroll(try currentWindow()), "events") == number(scroll(released), "events"), "Scrolling continued after middle release")
        try require(number(released, "middleClicks") == number(target, "middleClicks"), "A scroll gesture also activated a middle click")
        try require(number(released, "middleDowns") == number(target, "middleDowns") && number(released, "middleUps") == number(target, "middleUps"), "A consumed scroll gesture leaked button events")
        if scenario == "nested-scroll" {
            let outerBefore = target["scroll"] as? [String: Any] ?? [:]
            let outerAfter = released["scroll"] as? [String: Any] ?? [:]
            try require(number(outerBefore, "events") == number(outerAfter, "events"), "Nested scrolling unexpectedly reached the outer scroll view")
        }
        if scenario == "pin-target" {
            for other in windows(try readState()) where number(other, "windowID") != Double(windowID) {
                let baseline = windows(initial).first { number($0, "windowID") == number(other, "windowID") } ?? [:]
                try require(number(scroll(other), "events") == number(scroll(baseline), "events"), "Crossing a window edge redirected scroll to another window")
            }
        }
    case "pause-held", "disable-held", "toggle-cycles":
        let controls = try UtilityControls()
        try require(controls.initialScroll && !controls.initialPaused, "Start lifecycle cases with middle scrolling on and global pause off")
        defer {
            if middleHeld { try? mouse(.otherMouseUp, at: lastPoint, button: .center) }
            do { try controls.restore() } catch { restorationErrors.append(String(describing: error)) }
        }
        func shortClick(expectingReplay: Bool) throws {
            try validate(); try validatePoint(anchor)
            let before = try currentWindow()
            try mouse(.mouseMoved, at: anchor, button: .center); pause(0.08)
            try middlePress(anchor); pause(0.07)
            try mouse(.otherMouseUp, at: anchor, button: .center); pause(0.35)
            let after = try currentWindow()
            for counter in ["middleDowns", "middleUps", "middleClicks"] {
                try require(number(after, counter) - number(before, counter) == 1, "Lifecycle transition broke paired click delivery")
            }
            for counter in ["replayedDowns", "replayedUps"] {
                try require(number(after, counter) - number(before, counter) == (expectingReplay ? 1 : 0),
                            "Lifecycle transition did not produce the expected interception state")
            }
            try require(number(after, "unmatchedUps") == number(before, "unmatchedUps"), "Lifecycle transition leaked an unmatched up")
            let viewBefore = scroll(before)["middle"] as? [String: Any] ?? [:]
            let viewAfter = scroll(after)["middle"] as? [String: Any] ?? [:]
            for counter in ["downs", "ups", "actions"] {
                try require(number(viewAfter, counter) - number(viewBefore, counter) == 1,
                            "Lifecycle transition failed to deliver the click to the actual content view")
            }
            try require(number(viewAfter, "unmatchedUps") == number(viewBefore, "unmatchedUps"), "Lifecycle transition leaked an unmatched view-level up")
            try controls.assertQuitUnchanged()
        }
        if scenario == "toggle-cycles" {
            for _ in 0..<3 {
                try controls.setScroll(false)
                try shortClick(expectingReplay: false)
                try controls.setScroll(true)
                try shortClick(expectingReplay: true)
            }
        } else {
            try mouse(.mouseMoved, at: anchor, button: .center); pause(0.1)
            try middlePress(anchor); pause(0.1)
            let displaced = CGPoint(x: anchor.x + 65, y: anchor.y + 65)
            try mouse(.otherMouseDragged, at: displaced, button: .center); pause(0.35)
            try require(number(scroll(try currentWindow()), "taggedEvents") > number(originalScroll, "taggedEvents"),
                        "Lifecycle cancellation is unproven because tagged scrolling never started")
            if scenario == "pause-held" { try controls.setPaused(true) } else { try controls.setScroll(false) }
            try validatePoint(anchor) // An obscuring Settings window must not masquerade as pause cleanup.
            let stopped = scroll(try currentWindow())
            pause(0.3)
            try require(number(scroll(try currentWindow()), "events") == number(stopped, "events"), "Scrolling continued while paused or disabled")
            try expectEscapePassthrough()
            if scenario == "pause-held" { try controls.setPaused(false) } else { try controls.setScroll(true) }
            try mouse(.otherMouseDragged, at: CGPoint(x: displaced.x + 10, y: displaced.y + 10), button: .center)
            pause(0.3)
            try require(number(scroll(try currentWindow()), "events") == number(stopped, "events"), "Resuming revived the canceled held gesture")
            try mouse(.otherMouseUp, at: lastPoint, button: .center); pause(0.25)
            let released = try currentWindow()
            try require(number(released, "middleDowns") == number(target, "middleDowns") && number(released, "middleUps") == number(target, "middleUps"),
                        "Pause/disable leaked a suppressed button half")
            try require(number(released, "middleClicks") == number(target, "middleClicks"), "Pause/disable replayed a canceled click")
            try shortClick(expectingReplay: true)
        }
    case "quit":
        try click(control("redClose"))
        try verifyExit()
    case "cancel-close", "cancel-close-escape":
        try require(target["dirty"] as? Bool == true, "\(scenario) needs a fixture launched with --dirty")
        try click(control("redClose"))
        try waitFor("Expected the native save sheet") { try currentWindow()["sheet"] as? Bool == true }
        guard let buttons = try currentWindow()["sheetButtons"] as? [String: [String: Any]], let cancel = buttons["Cancel"] else {
            throw CheckFailure(description: "The native Cancel button was not exposed")
        }
        guard let sheetID = CGWindowID(exactly: number(try currentWindow(), "sheetID")),
              sheetID != 0, sheetID != windowID else { throw CheckFailure(description: "Missing distinct attached sheet identity") }
        if scenario == "cancel-close-escape" { pause(0.6); try pressFixtureEscape() }
        else { try click(point(cancel), sheetID: sheetID) }
        pause(3.4)
        let canceled = try currentWindow()
        try require(!app.isTerminated && canceled["dirty"] as? Bool == true && canceled["sheet"] as? Bool == false,
                    "Cancel did not dismiss the sheet and preserve the dirty window")
        let cancelEvents = events(try readState())
        try require(cancelEvents.contains("close sheet canceled"), "The fixture did not observe native sheet cancellation")
        try require(!cancelEvents.contains("graceful quit requested"), "A canceled close later requested quit")
    case "replacement", "remaining-window":
        if scenario == "remaining-window" { try require(windows(initial).count > 1, "remaining-window needs --windows=2") }
        try click(control("redClose"))
        let final = try verifyNoQuit()
        try require(!app.isTerminated && !windows(final).isEmpty, "A remaining or replacement window did not protect the fixture")
        try require(!events(final).contains("graceful quit requested"), "A remaining or replacement window received a quit request")
        try require(windows(final).allSatisfy { number($0, "windowID") != Double(windowID) }, "The target window did not actually close")
        if scenario == "remaining-window" {
            try verifySurvivors(final)
        } else {
            try require(originalIDs.count == 1 && windows(final).count == 1 &&
                        windows(final).allSatisfy { number($0, "windowID") > 0 && !originalIDs.contains(number($0, "windowID")) },
                        "Replacement did not produce exactly one new window")
        }
    case "tab-remains", "command-remains", "tab-last", "command-last",
         "middle-tab-last", "middle-tab-remains", "middle-tab-window", "shift-bypass":
        let remaining = scenario.hasSuffix("-remains")
        let bypass = scenario == "shift-bypass"
        let second = scenario == "middle-tab-window"
        let middle = scenario.hasPrefix("middle-tab") || bypass
        try require(number(target, "tabs") == (remaining ? 2 : 1) && originalIDs.count == (second ? 2 : 1),
                    "Wrong --tabs or --windows configuration for tab case")
        if middle {
            let point = try control("tabBody")
            try mouse(.mouseMoved, at: point, button: .center); pause(0.1)
            let flags: CGEventFlags = bypass ? .maskShift : []
            try middlePress(point, flags: flags); pause(0.12)
            try mouse(.otherMouseUp, at: point, button: .center, flags: flags)
        } else if scenario.hasPrefix("tab-") {
            try click(control("tabClose"))
        } else {
            try validatePoint(anchor)
            try require(try currentWindow()["key"] as? Bool == true, "The intended window is not key")
            try key(13, flags: .maskCommand)
        }
        if remaining || bypass || second {
            let final = try verifyNoQuit()
            if second { try verifySurvivors(final) }
            else {
                try require(number(try currentWindow(), "tabs") == 1, "The original window should have exactly one tab")
            }
        } else { try verifyExit() }
        let final = try readState()
        if !bypass {
            try require(events(final).filter { $0 == "tab close requested" }.count == 1, "Expected exactly one tab close")
        }
        if middle {
            try require(number(final, bypass ? "middleTabBypasses" : "middleTabActions") == 1, "Missing fixture middle-tab action")
            let expected = bypass || arguments.contains("--scroll-disabled") ? 0.0 : 1.0
            try require(number(final, "replayedTabActions") == expected, "Unexpected middle-tab delivery path")
            if bypass {
                try require(!events(final).contains("tab close requested") &&
                            number(try currentWindow(), "replayedDowns") == 0, "Modified click did not bypass replay")
            }
        }
    case "stale-replay", "covered-target", "moved-target", "rapid-cancel":
        try mouse(.mouseMoved, at: anchor, button: .center); pause(0.1)
        let age = scenario == "stale-replay" ? 0.32 : 0
        try middlePress(anchor, age: age)
        let pressedAt = ProcessInfo.processInfo.systemUptime
        pause(0.05)
        if scenario == "rapid-cancel" { try pressFixtureEscape() }
        if scenario == "covered-target" {
            guard originalIDs.count == 2, let other = originalIDs.first(where: { $0 != Double(windowID) }),
                  let id = CGWindowID(exactly: other) else { throw CheckFailure(description: "Use --windows=2 for coverage") }
            try changeSurface(id, cover: true)
            pause(0.1)
            try validatePoint(anchor, surface: id)
        } else if scenario == "moved-target" {
            try changeSurface(windowID, cover: false)
            pause(0.15)
            let moved = try currentWindow()["frame"] as? [String: Any] ?? [:]
            let original = target["frame"] as? [String: Any] ?? [:]
            try require(number(moved, "x") == number(original, "x") + 24, "No verified fixture movement")
            try validatePoint(anchor)
        }
        try require(ProcessInfo.processInfo.systemUptime - pressedAt < 0.45, "Press too long to prove cancellation")
        try mouse(.otherMouseUp, at: anchor, button: .center, age: age)
        pause(0.35)
        let canceledState = try readState()
        try require(Set(windows(canceledState).map { number($0, "windowID") }) == originalIDs,
                    "A window disappeared during the cancellation check")
        for current in windows(canceledState) {
            try require(number(current, "middleDowns") == 0 && number(current, "middleUps") == 0,
                        "An invalidated press delivered a button event")
        }
        if scenario == "rapid-cancel" {
            try middlePress(anchor); pause(0.06)
            try mouse(.otherMouseUp, at: anchor, button: .center); pause(0.35)
            let next = try currentWindow()
            try require(number(next, "replayedDowns") == 1 && number(next, "replayedUps") == 1 &&
                        number(next, "middleClicks") == 1, "Fresh click after cancellation failed")
        }
        _ = try verifyNoQuit()
    default: break
    }
    return ["case": scenario, "passed": true, "evidence": "synthetic CGEvent through the running app", "fixturePID": pid,
            "duration": ProcessInfo.processInfo.systemUptime - start, "finalState": try readState()]
}
do {
    let result = try run()
    try require(restorationErrors.isEmpty, "Could not restore settings: \(restorationErrors.joined(separator: "; "))")
    let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: data, as: UTF8.self))
} catch {
    if middleHeld { try? mouse(.otherMouseUp, at: lastPoint, button: .center) }
    let result: [String: Any] = ["case": scenario, "passed": false, "error": String(describing: error), "restorationErrors": restorationErrors]
    let data = (try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    print(String(decoding: data, as: UTF8.self))
    exit(1)
}

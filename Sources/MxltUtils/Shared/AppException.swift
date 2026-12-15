// Adapted from CallQuits. Copyright (c) 2026 CallQuits contributors (MIT).
import AppKit
import CallQuitsCore
import UniformTypeIdentifiers

struct AppException: Identifiable, Codable, Equatable {
    var id: String { bundleID }
    let bundleID: String
    let name: String

    func matches(bundleID: String) -> Bool {
        self.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame
    }

    @MainActor
    static func choose(title: String, message: String, prompt: String? = nil) -> [Self] {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        if let prompt { panel.prompt = prompt }
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.compactMap { url in
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            return Self(bundleID: id, name: name)
        }
    }
}

extension Array where Element == AppException {
    func contains(bundleID: String) -> Bool {
        contains { $0.matches(bundleID: bundleID) }
    }

    mutating func addApplications(_ applications: [AppException]) {
        let previousCount = count
        for app in applications where !contains(bundleID: app.bundleID) { append(app) }
        if count != previousCount { sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }

    mutating func setExcluded(_ excluded: Bool, application: AppException) {
        if excluded {
            addApplications([application])
        } else {
            removeAll { $0.matches(bundleID: application.bundleID) }
        }
    }
}

/// The menu label and its action share this snapshot, even if focus changes.
struct MenuApplication: Equatable {
    let exception: AppException
    let protectedFromQuit: Bool

    init?(_ app: NSRunningApplication?) {
        guard let app, app.activationPolicy == .regular, !app.isTerminated else { return nil }
        self.init(bundleID: app.bundleIdentifier, name: app.localizedName, processID: app.processIdentifier)
    }

    init?(bundleID: String?, name: String?, processID: pid_t) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard processID > 1, processID != ownPID, let bundleID, !bundleID.isEmpty,
              !bundleID.contains(where: \.isWhitespace),
              bundleID.caseInsensitiveCompare(Bundle.main.bundleIdentifier ?? "com.mxlted.mxlt-utils") != .orderedSame
        else { return nil }
        exception = AppException(bundleID: bundleID, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? bundleID)
        protectedFromQuit = AppProtection.isProtected(bundleIdentifier: bundleID, processID: processID, ownProcessID: ownPID)
    }
}

extension UserDefaults {
    /// bool(forKey:) also accepts numbers and strings. They cannot express consent.
    func storedFlag(_ key: String, absent: Bool = false) -> Bool {
        guard let value = object(forKey: key) else { return absent }
        guard CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() else { return false }
        return (value as? Bool) == true
    }
}

struct SavedExceptions {
    let rows: [AppException]
    let needsReview: Bool

    init(_ defaults: UserDefaults, key: String, initial: [AppException]) {
        guard let raw = defaults.object(forKey: key) else {
            rows = initial
            needsReview = false
            return
        }
        guard let data = raw as? Data,
              let items = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            rows = initial
            needsReview = true
            return
        }
        var recovered: [AppException] = []
        var damaged = false
        for item in items {
            guard let fields = item as? [String: Any],
                  let id = fields["bundleID"] as? String, !id.isEmpty,
                  !id.contains(where: { $0.isWhitespace || $0.isNewline || $0 == "/" }),
                  id.rangeOfCharacter(from: .controlCharacters) == nil,
                  let name = fields["name"] as? String,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                damaged = true
                continue
            }
            if !recovered.contains(bundleID: id) { recovered.append(AppException(bundleID: id, name: name)) }
        }
        rows = damaged && recovered.isEmpty ? initial : recovered
        needsReview = damaged
    }

    static func recover(_ rows: [AppException], defaults: UserDefaults, key: String) -> Bool {
        guard let data = try? JSONEncoder().encode(rows) else { return false }
        if let original = defaults.object(forKey: key) {
            defaults.set(original, forKey: key + ".beforeRecovery")
        }
        defaults.set(data, forKey: key)
        return true
    }
}

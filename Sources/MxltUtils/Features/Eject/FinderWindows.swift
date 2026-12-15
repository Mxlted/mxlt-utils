import AppKit
import CoreServices

enum FinderAccess: Sendable {
    case allowed, needsConsent, denied, unavailable
}

/// Finder's scripting dictionary includes background tabs and minimized windows.
/// Ask only for IDs and the URL of each target's disk, never names or selections.
struct FinderWindows: Sendable {
    let pid: pid_t
    let volumes: [Int32: String]

    private typealias Descriptor = NSAppleEventDescriptor

    private static var finder: NSRunningApplication? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
        guard apps.count == 1, let app = apps.first, !app.isTerminated,
              app.bundleURL?.path == "/System/Library/CoreServices/Finder.app" else { return nil }
        return app
    }

    static func access(request: Bool) -> FinderAccess {
        guard !Task.isCancelled, let finder else { return .unavailable }
        let target = Descriptor(processIdentifier: finder.processIdentifier)
        switch AEDeterminePermissionToAutomateTarget(target.aeDesc, kAECoreSuite, kAEGetData, request) {
        case noErr: return .allowed
        case OSStatus(errAEEventWouldRequireUserConsent): return .needsConsent
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .unavailable
        }
    }

    static func read() -> FinderWindows? {
        guard let finder, !Task.isCancelled else { return nil }
        let target = Descriptor(processIdentifier: finder.processIdentifier)
        // ID of every Finder window, then URL of disk of target of every Finder window.
        // Require identical order on both sides of the URL query.
        guard let all = Descriptor(descriptorType: typeAbsoluteOrdinal, data: Descriptor(enumCode: UInt32(kAEAll)).data),
              let windows = specifier(code("brow"), formAbsolutePosition, all, in: .null()),
              let ids = property(UInt32(pID), of: windows),
              let folder = property(code("fvtg"), of: windows),
              let disk = property(code("cdis"), of: folder),
              let urls = property(code("pURL"), of: disk) else { return nil }
        let result = snapshot(pid: finder.processIdentifier,
                              windowIDs: { get(ids, from: target)?.map(\.int32Value) },
                              diskURLs: { get(urls, from: target)?.map(\.stringValue) })
        return finder.isTerminated ? nil : result
    }

    static func snapshot(pid: pid_t, windowIDs: () -> [Int32]?, diskURLs: () -> [String?]?) -> FinderWindows? {
        // With no windows, Finder returns an empty ID list but fails the nested
        // disk query with errAENoSuchObject. Still confirm the empty list twice.
        guard let before = windowIDs(),
              let paths = before.isEmpty ? [] : diskURLs(),
              let after = windowIDs() else { return nil }
        return validated(pid: pid, before: before, paths: paths, after: after)
    }

    static func validated(pid: pid_t, before: [Int32], paths: [String?], after: [Int32]) -> FinderWindows? {
        guard before == after, before.count == paths.count, Set(before).count == before.count else { return nil }
        var volumes: [Int32: String] = [:]
        for (id, value) in zip(before, paths) {
            guard id > 0, let value else { return nil }
            // Virtual locations such as Recents report an empty disk URL.
            if value.isEmpty { volumes[id] = ""; continue }
            guard let url = URL(string: value), url.isFileURL, url.path.hasPrefix("/") else { return nil }
            volumes[id] = url.standardizedFileURL.path
        }
        return FinderWindows(pid: pid, volumes: volumes)
    }

    private static func get(_ object: Descriptor, from target: Descriptor) -> [Descriptor]? {
        guard !Task.isCancelled else { return nil }
        let event = Descriptor(eventClass: kAECoreSuite, eventID: kAEGetData, targetDescriptor: target,
                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(object, forKeyword: keyDirectObject)
        let noPrompt = NSAppleEventDescriptor.SendOptions(rawValue: UInt(kAEDoNotPromptForUserConsent))
        guard let reply = try? event.sendEvent(options: [.waitForReply, .neverInteract, noPrompt], timeout: 0.4),
              (reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0) == 0,
              let result = reply.paramDescriptor(forKeyword: keyDirectObject),
              result.descriptorType == typeAEList else { return nil }
        let items = (0..<result.numberOfItems).compactMap { result.atIndex($0 + 1) }
        return items.count == result.numberOfItems ? items : nil
    }

    private static func code(_ name: String) -> OSType {
        name.utf8.reduce(0) { ($0 << 8) | OSType($1) }
    }

    private static func property(_ name: OSType, of container: Descriptor) -> Descriptor? {
        specifier(typeProperty, formPropertyID, Descriptor(typeCode: name), in: container)
    }

    private static func specifier(_ type: OSType, _ form: Int, _ key: Descriptor,
                                  in container: Descriptor) -> Descriptor? {
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: type), forKeyword: UInt32(keyAEDesiredClass))
        record.setDescriptor(Descriptor(enumCode: UInt32(form)), forKeyword: UInt32(keyAEKeyForm))
        record.setDescriptor(key, forKeyword: UInt32(keyAEKeyData))
        record.setDescriptor(container, forKeyword: UInt32(keyAEContainer))
        return record.coerce(toDescriptorType: typeObjectSpecifier)
    }
}

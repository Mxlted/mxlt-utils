import AppKit
import DiskArbitration
import IOKit

/// hdiutil identifies the backing image and all its mounted volumes. Disk
/// Arbitration and IOKit distinguish a remount even if its path and BSD name recur.
struct InstallerDisk: Hashable, Sendable {
    enum Kind: Sendable { case application, package }
    struct Mount: Hashable, Sendable {
        let path: String
        let device: String
    }

    let mount: Mount
    let mediaID: UInt64
    let kind: Kind

    static func mounted() -> Set<InstallerDisk>? {
        guard !Task.isCancelled, let data = try? run("/usr/bin/hdiutil", ["info", "-plist"], limit: 10),
              let mounts = mounts(in: data, owner: getuid()) else { return nil }
        return Set(mounts.compactMap { mount -> InstallerDisk? in
            guard !Task.isCancelled, let mediaID = identity(of: mount),
                  let kind = installer(at: URL(fileURLWithPath: mount.path, isDirectory: true)) else { return nil }
            return InstallerDisk(mount: mount, mediaID: mediaID, kind: kind)
        })
    }

    static func mounts(in data: Data, owner: uid_t) -> [Mount]? {
        guard let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let images = info["images"] as? [[String: Any]] else { return nil }
        return images.compactMap { image in
            guard image["owner-uid"] as? uid_t == owner, image["writeable"] as? Bool == false,
                  let file = image["image-path"] as? String, (file as NSString).pathExtension.lowercased() == "dmg",
                  let entities = image["system-entities"] as? [[String: Any]] else { return nil }
            let mounted = entities.filter { $0["mount-point"] != nil }
            guard mounted.count == 1, let entity = mounted.first,
                  let path = entity["mount-point"] as? String,
                  (path as NSString).deletingLastPathComponent == "/Volumes",
                  let device = entity["dev-entry"] as? String, device.hasPrefix("/dev/disk") else { return nil }
            return Mount(path: path, device: device)
        }
    }

    /// Only inspect top-level items. A shortcut to an application elsewhere
    /// doesn't make a data image an installer.
    static func installer(at root: URL) -> Kind? {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.fileResourceTypeKey], options: .skipsHiddenFiles
        ) else { return nil }
        var hasApp = false
        for item in items {
            guard let type = try? item.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType else { continue }
            switch item.pathExtension.lowercased() {
            case "pkg", "mpkg":
                if type == .regular || type == .directory { return .package }
            case "app":
                if type == .directory { hasApp = true }
            default: continue
            }
        }
        return hasApp ? .application : nil
    }

    private static func identity(of mount: Mount) -> UInt64? {
        let url = URL(fileURLWithPath: mount.path, isDirectory: true)
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromVolumePath(nil, session, url as CFURL),
              let bsd = DADiskGetBSDName(disk), "/dev/" + String(cString: bsd) == mount.device,
              let info = DADiskCopyDescription(disk) as? [String: Any],
              (info[kDADiskDescriptionVolumePathKey as String] as? URL)?.path == mount.path,
              info[kDADiskDescriptionDeviceModelKey as String] as? String == "Disk Image",
              info[kDADiskDescriptionMediaEjectableKey as String] as? Bool == true,
              info[kDADiskDescriptionMediaWritableKey as String] as? Bool == false else { return nil }
        let media = DADiskCopyIOMedia(disk)
        guard media != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(media) }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(media, &id) == KERN_SUCCESS, id != 0 else { return nil }
        return id
    }

    var inUse: Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            if kind == .package && app.bundleIdentifier == "com.apple.installer" { return true }
            return app.bundleURL?.path.hasPrefix(mount.path + "/") == true
                || app.executableURL?.path.hasPrefix(mount.path + "/") == true
        }
    }

    func eject() throws {
        guard Self.identity(of: mount) == mediaID, !Task.isCancelled else { throw CancellationError() }
        // NSWorkspace can unmount the APFS volume but leave the backing image
        // attached. Ask diskutil to eject the device without forcing an unmount.
        _ = try Self.run("/usr/sbin/diskutil", ["eject", mount.device], limit: 30)
    }

    enum ToolError: Error { case failed, timedOut }

    /// Runs a system tool and returns what it printed. A tool that never finishes would otherwise
    /// stop auto-eject for good, without a word.
    static func run(_ path: String, _ arguments: [String], limit: TimeInterval) throws -> Data {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = ProcessInfo.processInfo.systemUptime + limit
        var data = Data()
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            var reader = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let ready = remaining > 0 ? poll(&reader, 1, Int32(remaining * 1000)) : 0
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else {
                process.terminate()
                throw ToolError.timedOut
            }
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw ToolError.failed }
        return data
    }
}

import XCTest
@testable import MxltUtils

final class InstallerDiskTests: XCTestCase {
    func testOnlySingleVolumeReadOnlyDMGsOwnedByCurrentUserQualify() throws {
        let mount = InstallerDisk.Mount(path: "/Volumes/Install Me", device: "/dev/disk7s1")
        let volume = ["mount-point": mount.path, "dev-entry": mount.device]
        let base: [String: Any] = [
            "owner-uid": 501, "writeable": false, "image-path": "/Example.DMG",
            "system-entities": [["dev-entry": "/dev/disk6"], volume]
        ]
        func mounts(_ changes: [String: Any]) throws -> [InstallerDisk.Mount]? {
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["images": [base.merging(changes) { _, value in value }]], format: .xml, options: 0
            )
            return InstallerDisk.mounts(in: data, owner: 501)
        }
        XCTAssertEqual(try mounts([:]), [mount])
        XCTAssertEqual(try mounts(["writeable": true]), [])
        XCTAssertEqual(try mounts(["owner-uid": 0]), [])
        XCTAssertEqual(try mounts(["image-path": "/backup.sparsebundle"]), [])
        XCTAssertEqual(try mounts(["system-entities": [volume, ["mount-point": "/Volumes/Extra"]]]), [])
        for path in ["/", "/Applications", "/Volumes/Example/subfolder", "/tmp/Example"] {
            XCTAssertEqual(try mounts(["system-entities": [["mount-point": path, "dev-entry": mount.device]]]), [])
        }
        XCTAssertNil(InstallerDisk.mounts(in: Data(), owner: 501))
    }

    func testInstallerRequiresTopLevelAppOrPackageAndIgnoresShortcuts() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let nested = root.appendingPathComponent("Data/Tool.app")
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: root.appendingPathComponent("Shortcut.app"), withDestinationURL: nested)
        try Data().write(to: root.appendingPathComponent("Text.app"))
        try Data().write(to: root.appendingPathComponent(".hidden.pkg"))
        XCTAssertNil(InstallerDisk.installer(at: root))
        try manager.createDirectory(at: root.appendingPathComponent("Tool.app"), withIntermediateDirectories: false)
        XCTAssertEqual(InstallerDisk.installer(at: root), .application)
        for ext in ["mpkg", "PKG"] {
            let file = root.appendingPathComponent("Install." + ext)
            try Data().write(to: file)
            XCTAssertEqual(InstallerDisk.installer(at: root), .package)
            try manager.removeItem(at: file)
        }
    }

    func testDiskToolsReturnAllOutputAndCannotRunForever() throws {
        XCTAssertEqual(try InstallerDisk.run("/bin/echo", ["ok"], limit: 10), Data("ok\n".utf8))
        // More than a pipe holds, so the tool can only finish if it is read while it runs.
        let large = try InstallerDisk.run("/bin/dd", ["if=/dev/zero", "bs=1024", "count=300"], limit: 10)
        XCTAssertEqual(large.count, 300 * 1024)
        XCTAssertThrowsError(try InstallerDisk.run("/usr/bin/false", [], limit: 10)) {
            XCTAssertEqual($0 as? InstallerDisk.ToolError, .failed)
        }
        XCTAssertThrowsError(try InstallerDisk.run("/usr/bin/no-such-tool", [], limit: 10))
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertThrowsError(try InstallerDisk.run("/bin/sleep", ["30"], limit: 0.2)) {
            XCTAssertEqual($0 as? InstallerDisk.ToolError, .timedOut)
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 10)
    }

    func testFinderValidatesMembershipAndDecodesOnlyFileURLs() {
        let url = "file:///Volumes/Install%20Me/"
        let snapshot = FinderWindows.validated(pid: 42, before: [1, 3], paths: [url, ""], after: [1, 3])
        XCTAssertEqual(snapshot?.volumes, [1: "/Volumes/Install Me", 3: ""])
        XCTAssertEqual(FinderWindows.validated(pid: 42, before: [], paths: [], after: [])?.volumes, [:])
        XCTAssertNil(FinderWindows.validated(pid: 42, before: [1, 3], paths: [url, ""], after: [3, 1]))
        XCTAssertNil(FinderWindows.validated(pid: 42, before: [1, 1], paths: [url, ""], after: [1, 1]))
        XCTAssertNil(FinderWindows.validated(pid: 42, before: [1], paths: [], after: [1]))
        for bad in [nil, "https://example.org", "relative"] {
            XCTAssertNil(FinderWindows.validated(pid: 42, before: [1], paths: [bad], after: [1]))
        }
    }

    func testLastFinderWindowClosesWithoutQueryingTheDiskOfANonexistentWindow() {
        var reads = 0
        let snapshot = FinderWindows.snapshot(pid: 42, windowIDs: { reads += 1; return [] }, diskURLs: {
            XCTFail("Finder rejects the disk query when there are no windows")
            return nil
        })
        XCTAssertEqual(snapshot?.volumes, [:])
        XCTAssertEqual(reads, 2)
        var ids: [[Int32]?] = [[], [7]]
        XCTAssertNil(FinderWindows.snapshot(pid: 42, windowIDs: { ids.removeFirst() }, diskURLs: { nil }))
        XCTAssertNil(FinderWindows.snapshot(pid: 42, windowIDs: { [7] }, diskURLs: { nil }))
        XCTAssertNil(FinderWindows.snapshot(pid: 42, windowIDs: { nil }, diskURLs: { [] }))
    }
}

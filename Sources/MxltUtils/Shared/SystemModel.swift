import AppKit
import ServiceManagement
import SwiftUI

struct ActivityEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let message: String
}

struct LoginStatusPresentation: Equatable {
    let enabled: Bool
    let message: String?

    init(_ status: SMAppService.Status) {
        switch status {
        case .enabled:
            enabled = true
            message = nil
        case .requiresApproval:
            enabled = true
            message = "Approve mxlt-utils in System Settings → General → Login Items."
        case .notRegistered:
            enabled = false
            message = nil
        case .notFound:
            enabled = false
            message = "macOS couldn’t find the login item. Open mxlt-utils from your Applications folder and try again."
        @unknown default:
            enabled = false
            message = "Login item status is unavailable. Check System Settings → General → Login Items."
        }
    }
}

@MainActor
final class SystemModel: ObservableObject {
    @Published private(set) var accessibilityGranted = false
    var onPermissionChange: (() -> Void)?
    @Published var activity: [ActivityEntry] = []
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue, !updatingLoginStatus else { return }
            updateLaunchAtLogin()
        }
    }
    @Published var loginMessage: String?

    private let readAccessibility: () -> Bool
    private let readLoginStatus: () -> SMAppService.Status
    private var updatingLoginStatus = false

    private let writeLogin: @MainActor (Bool) throws -> Void
    private let openLogin: @MainActor () -> Void

    init(readAccessibility: @escaping () -> Bool = { AXIsProcessTrusted() },
         readLoginStatus: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status },
         writeLogin: @escaping @MainActor (Bool) throws -> Void = { try LoginItemService.setEnabled($0) },
         openLogin: @escaping @MainActor () -> Void = { LoginItemService.openSettings() }) {
        self.readAccessibility = readAccessibility
        self.readLoginStatus = readLoginStatus
        self.writeLogin = writeLogin
        self.openLogin = openLogin
        let loginStatus = LoginStatusPresentation(readLoginStatus())
        launchAtLogin = loginStatus.enabled
        loginMessage = loginStatus.message
        accessibilityGranted = readAccessibility()
    }

    func refreshPermission() {
        updateAccessibility(readAccessibility())
    }

    private func updateAccessibility(_ granted: Bool) {
        guard granted != accessibilityGranted else { return }
        accessibilityGranted = granted
        record(granted ? "Accessibility access granted." : "Accessibility access is unavailable.")
        onPermissionChange?()
    }

    @discardableResult
    func refreshLoginStatus() -> SMAppService.Status {
        let status = readLoginStatus()
        let presentation = LoginStatusPresentation(status)
        updatingLoginStatus = true
        launchAtLogin = presentation.enabled
        loginMessage = presentation.message
        updatingLoginStatus = false
        return status
    }

    func requestAccessibility() {
        updateAccessibility(AccessibilityPermission.request())
        if !accessibilityGranted { openAccessibilitySettings() }
    }

    func openAccessibilitySettings() {
        AccessibilityPermission.openSettings()
    }

    func record(_ message: String) {
        activity.insert(ActivityEntry(message: message), at: 0)
        if activity.count > 80 { activity.removeLast(activity.count - 80) }
    }

    private func updateLaunchAtLogin() {
        do {
            try writeLogin(launchAtLogin)
            if refreshLoginStatus() == .requiresApproval {
                openLogin()
            }
        } catch {
            refreshLoginStatus()
            loginMessage = "Couldn't update login items. Open mxlt-utils from your Applications folder and try again."
            record("Login item settings could not be updated.")
        }
    }
}

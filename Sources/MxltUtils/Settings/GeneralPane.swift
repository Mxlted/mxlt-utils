import SwiftUI

struct GeneralPane: View {
    @ObservedObject var model: UtilityModel
    @Binding var selection: SettingsSection
    @State private var hovered: SettingsSection?

    @ObservedObject private var quit: QuitModel
    @ObservedObject private var scroll: ScrollModel
    @ObservedObject private var system: SystemModel

    init(model: UtilityModel, selection: Binding<SettingsSection>) {
        self.model = model
        _selection = selection
        quit = model.quit
        scroll = model.scroll
        system = model.system
    }

    private var version: String {
        guard Bundle.main.bundleIdentifier == "com.mxlted.mxlt-utils",
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else {
            return "Development build"
        }
        return "Version \(version) (\(build))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Features").sectionHeading()
            SettingsGroup {
                feature(.quit, detail: quit.behavior == .lastWindow
                        ? "Quit an app when its last window closes."
                        : "Quit an app when you click any red close button.",
                        status: model.quitStatus, review: quit.needsExceptionReview, isOn: $quit.enabled)
                RowSeparator(inset: 120)
                feature(.scroll, detail: "Hold the mouse wheel and move to scroll in any direction.",
                        status: scroll.status, review: scroll.needsExceptionReview, isOn: $scroll.enabled)
                RowSeparator(inset: 120)
                AutoEjectRow(model: model.eject)
            }
        }
        VStack(alignment: .leading, spacing: 9) {
            Text("System").sectionHeading()
            SettingsGroup {
                AccessRow(model: model)
                RowSeparator(inset: 50)
                SwitchRow(title: "Launch at login", detail: system.loginMessage, symbol: "power",
                          isOn: $system.launchAtLogin)
                    .accessibilityIdentifier("settings.login")
            }
        }
        HStack(spacing: 8) {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 32, height: 32)
                .accessibilityHidden(true)
            Text("mxlt-utils").fontWeight(.semibold)
            Text(version).foregroundStyle(Color.detail)
            Spacer()
            Link(destination: URL(string: "https://github.com/Mxlted/mxlt-utils/releases")!) {
                HStack(spacing: 4) {
                    Text("Releases & updates")
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                }
            }.foregroundStyle(Color.copperText)
        }.font(.callout).padding(.horizontal, 4)
    }

    private func feature(_ section: SettingsSection, detail: String, status: String,
                         review: Bool, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 16) {
            Button { selection = section } label: {
                HStack(spacing: 14) {
                    FeatureArtwork(section: section).frame(width: 94, height: 62)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(section.rawValue).font(.system(size: 16, weight: .semibold))
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        .foregroundStyle(hovered == section ? Color.copperText : Color.primary)
                        Text(detail).font(.body).foregroundStyle(Color.detail)
                        if review {
                            Text("Review exceptions").foregroundStyle(Color.copperText).font(.callout.weight(.medium))
                        } else if isOn.wrappedValue && (section == .quit ? quit.canRetryMonitoring : model.scrollNeedsRetry) {
                            Text(status).foregroundStyle(Color.copperText).font(.callout)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 ? section : nil }
            .accessibilityIdentifier("settings.open.\(section)")
            .accessibilityLabel("\(section.rawValue) settings")
            .accessibilityValue(review ? "Review exceptions" : status)
            .accessibilityHint(detail)
            .help("Open \(section.rawValue) settings")
            Toggle(section.rawValue, isOn: isOn)
                .labelsHidden().toggleStyle(.switch)
                .accessibilityLabel(section.rawValue)
                .accessibilityIdentifier(section == .quit ? "settings.quit.enabled" : "settings.scroll.enabled")
        }
        .padding(.leading, 12).padding(.trailing, 16)
    }
}

private struct AutoEjectRow: View {
    @ObservedObject var model: AutoEjectModel

    var body: some View {
        HStack(spacing: 14) {
            InstallerArtwork().frame(width: 94, height: 62)
            VStack(alignment: .leading, spacing: 5) {
                Text("Auto-eject installers").font(.system(size: 16, weight: .semibold))
                Text("Eject a DMG when its last Finder window or tab closes.")
                    .foregroundStyle(Color.detail)
                if model.needsAttention {
                    Text(model.access == .unavailable ? "Couldn’t check Finder or mounted images."
                         : "Allow Finder access in Privacy & Security → Automation.")
                        .foregroundStyle(Color.copperText).font(.callout)
                    HStack { FinderAccessActions(model: model) }
                        .controlSize(.small).tint(Color.copperText)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("Auto-eject installers", isOn: $model.enabled)
                .labelsHidden().toggleStyle(.switch)
                .accessibilityLabel("Auto-eject installers")
                .accessibilityHint("Eject an installer disk image after its last Finder window or tab closes.")
                .accessibilityIdentifier("settings.eject.enabled")
        }
        .padding(.vertical, 8).padding(.leading, 12).padding(.trailing, 16)
    }
}

struct FinderAccessActions: View {
    @ObservedObject var model: AutoEjectModel

    var body: some View {
        if model.access == .needsConsent {
            Button("Allow Finder access…") { model.scan(requestAccess: true) }
        } else {
            if model.access == .denied {
                Button("Open Automation Settings…") { model.openAutomationSettings() }
            }
            Button("Retry auto-eject") { model.scan() }
        }
    }
}

struct AccessRow: View {
    @ObservedObject var model: UtilityModel

    private var explanation: String {
        if model.inputAccessNeedsRetry {
            return "Restore Accessibility access in System Settings, then retry middle scrolling."
        }
        if model.accessNeeded {
            return "Allow mxlt-utils to check windows and respond to the middle button. All input stays on this Mac."
        }
        if model.canRetry { return "Monitoring stopped. Retry to restart the affected features." }
        return model.system.accessibilityGranted
            ? "Window and mouse checks stay on this Mac."
            : "Used by Quit on Close and Middle scrolling."
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RowSymbol(name: "hand.raised")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    RowText(title: "Accessibility", detail: explanation)
                    if model.system.accessibilityGranted && !model.inputAccessNeedsRetry && !model.canRetry {
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .font(.callout.weight(.medium)).foregroundStyle(Color.positive)
                    }
                }
                if model.accessNeeded || model.inputAccessNeedsRetry || model.canRetry {
                    HStack(spacing: 10) {
                        if model.accessNeeded {
                            Button("Allow access…") { model.system.requestAccessibility() }
                                .buttonStyle(.borderedProminent).tint(Color.copperFill)
                                .accessibilityIdentifier("settings.allow")
                        }
                        if model.inputAccessNeedsRetry || model.accessNeeded {
                            Button("Open System Settings") { model.system.openAccessibilitySettings() }
                        }
                        if model.canRetry {
                            Button("Retry monitoring") { model.retry() }
                                .accessibilityIdentifier("settings.retry")
                        }
                        Button("Check again") { model.refresh() }
                            .accessibilityIdentifier("settings.check")
                    }.controlSize(.small).tint(Color.copperText)
                }
            }
        }
        .padding(.vertical, 14).padding(.horizontal, 16)
    }
}

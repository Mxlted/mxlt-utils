import CallQuitsCore
import MxltCore
import SwiftUI

private struct FeatureHeader: View {
    let section: SettingsSection
    let status: String
    let description: String
    @Binding var enabled: Bool

    var body: some View {
        HStack(spacing: 16) {
            FeatureArtwork(section: section).frame(width: 108, height: 84)
            VStack(alignment: .leading, spacing: 5) {
                Text(section.rawValue).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(description).foregroundStyle(Color.detail).fixedSize(horizontal: false, vertical: true)
                if enabled {
                    Text(status).font(.callout.weight(.medium))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("Enable \(section.rawValue)", isOn: $enabled)
                .labelsHidden().toggleStyle(.switch)
                .accessibilityIdentifier("settings.\(section).switch")
        }
        .padding(.trailing, 16)
    }
}

struct QuitPane: View {
    @ObservedObject var utility: UtilityModel
    @ObservedObject var model: QuitModel
    @State private var confirmForce = false
    @State private var showDetails = false

    var body: some View {
        FeatureHeader(section: .quit, status: utility.quitStatus,
                      description: "Ask apps to quit when you close their windows.", enabled: $model.enabled)
        if model.effectiveEnabled && (utility.accessNeeded || model.canRetryMonitoring) {
            SettingsGroup { AccessRow(model: utility) }
        }
        if model.needsExceptionReview { exceptions }
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Close behavior").sectionHeading()
                Spacer()
                Button("How it works", systemImage: "info.circle") { showDetails.toggle() }
                    .buttonStyle(.borderless).foregroundStyle(Color.copperText)
                    .popover(isPresented: $showDetails) { closeDetails }
            }
            SettingsGroup {
                HStack(spacing: 16) {
                    RowText(title: "Red close button", detail: model.behavior == .everyWindow
                            ? "Quitting can close other windows too." : nil)
                    Picker("Quit after closing", selection: $model.behavior) {
                        Text("Last window").tag(CloseBehavior.lastWindow)
                        Text("Any window").tag(CloseBehavior.everyWindow)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                    .tint(Color.copperFill)
                    .accessibilityIdentifier("settings.quit.behavior")
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                RowSeparator()
                SwitchRow(title: "Include ⌘W and tab closes",
                          detail: "⌘W, the × on a native tab and a middle click on a tab can quit the app only after the last window closes.",
                          isOn: $model.additionalCloseMethods)
                    .accessibilityIdentifier("settings.quit.methods")
                RowSeparator()
                SwitchRow(title: "Shift-click to force quit",
                          detail: "Shift-clicking the red button can discard unsaved work.",
                          isOn: Binding(get: { model.forceQuitEnabled }, set: { enabled in
                              if enabled { confirmForce = true } else { model.forceQuitEnabled = false }
                          }))
                    .tint(.red)
                    .accessibilityIdentifier("settings.quit.force")
                    .alert("Allow force quit?", isPresented: $confirmForce) {
                        Button("Cancel", role: .cancel) {}
                        Button("Allow force quit", role: .destructive) { model.forceQuitEnabled = true }
                    } message: {
                        Text("Shift-clicking a red close button can discard unsaved work. Exceptions and protected apps still apply. Normal closes always request a graceful quit.")
                    }
            }
        }
        if !model.needsExceptionReview { exceptions }
        Text("Finder, system processes and mxlt-utils are always protected.")
            .font(.callout).foregroundStyle(Color.detail).padding(.leading, 4)
    }

    private var exceptions: some View {
        ExceptionList(title: "Keep these apps running", exceptions: $model.exclusions,
                      needsReview: model.needsExceptionReview, confirm: model.confirmExceptions, add: model.addException)
    }

    private var closeDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("When an app quits").font(.headline)
            Text("Minimized windows and windows on other Spaces count. Save prompts, replacement windows and uncertain window state prevent automatic quitting.")
            Text("Canceling the last standalone dialog can also quit an app, such as when you cancel TextEdit’s opening file picker.")
            Text("Only the red close button supports quitting after any window or Shift-clicking to force quit.")
        }
        .fixedSize(horizontal: false, vertical: true).frame(width: 304).padding(18)
    }
}

struct ScrollPane: View {
    @ObservedObject var utility: UtilityModel
    @ObservedObject var model: ScrollModel
    @State private var showingPreview = false

    var body: some View {
        FeatureHeader(section: .scroll, status: model.status,
                      description: "Hold the wheel and move to scroll. Move farther to go faster. Release or press Esc to stop.",
                      enabled: $model.enabled)
        if model.enabled && !model.needsExceptionReview &&
            (utility.accessNeeded || utility.inputAccessNeedsRetry || utility.scrollNeedsRetry) {
            SettingsGroup { AccessRow(model: utility) }
        }
        if model.needsExceptionReview { exceptions }
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Motion").sectionHeading()
                Spacer()
                Button("Try scrolling", systemImage: "hand.draw") { showingPreview.toggle() }
                    .buttonStyle(.borderless).foregroundStyle(Color.copperText)
                    .accessibilityIdentifier("settings.scroll.preview")
                    .popover(isPresented: $showingPreview) { ScrollPreview(settings: model.settings) }
            }
            SettingsGroup {
                adjustment("Scroll speed", value: $model.sensitivity, range: ScrollSettings.sensitivityRange,
                           label: model.sensitivity.formatted(.number.precision(.fractionLength(1))) + "×",
                           help: "The speed multiplier for middle scrolling.")
                RowSeparator()
                adjustment("Dead zone", value: Binding(get: { model.deadZone }, set: { model.deadZone = $0.rounded() }),
                           range: ScrollSettings.deadZoneRange, label: "\(Int(model.deadZone)) pt",
                           help: "How far you can move from the starting point before scrolling begins.")
                RowSeparator()
                SwitchRow(title: "Smooth scrolling", detail: "Ease into speed changes. Returning to the center stops immediately.",
                          isOn: $model.smooth)
                RowSeparator()
                SwitchRow(title: "Reverse scroll direction", isOn: $model.reversed)
            }
        }
        if !model.needsExceptionReview { exceptions }
        Text("Short middle clicks still work. Scrolling stays with the window where you pressed.")
            .font(.callout).foregroundStyle(Color.detail).padding(.leading, 4)
    }

    private var exceptions: some View {
        ExceptionList(title: "Leave middle-drag unchanged", exceptions: $model.exclusions,
                      needsReview: model.needsExceptionReview, confirm: model.confirmExceptions, add: model.addException)
    }

    private func adjustment(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                            label: String, help: String) -> some View {
        HStack(spacing: 14) {
            Text(title).fontWeight(.medium).frame(width: 120, alignment: .leading)
            Slider(value: value, in: range) { Text(title) }
                .labelsHidden()
                .accessibilityValue(label)
                .help(help)
            Text(label).monospacedDigit().foregroundStyle(Color.detail)
                .frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

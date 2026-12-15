import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General", quit = "Quit on Close", scroll = "Middle scrolling", activity = "Activity"
    var id: String { rawValue }

    var key: KeyEquivalent {
        switch self {
        case .general: "1"
        case .quit: "2"
        case .scroll: "3"
        case .activity: "4"
        }
    }

    var icon: String {
        switch self {
        case .general: "square.grid.2x2"
        case .quit: "xmark.rectangle"
        case .scroll: "computermouse"
        case .activity: "waveform.path.ecg"
        }
    }
}

struct SettingsView: View {
    private let minimumContentSize: CGSize
    @ObservedObject var model: UtilityModel
    @State private var selection: SettingsSection

    init(model: UtilityModel, minimumContentSize: CGSize, selection: SettingsSection = .general) {
        self.model = model
        self.minimumContentSize = minimumContentSize
        _selection = State(initialValue: selection)
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsToolbar(selection: $selection)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch selection {
                    case .general: GeneralPane(model: model, selection: $selection)
                    case .quit: QuitPane(utility: model, model: model.quit)
                    case .scroll: ScrollPane(utility: model, model: model.scroll)
                    case .activity: ActivityPane(model: model.system)
                    }
                }
                .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 24)
                .frame(maxWidth: 780, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .id(selection)
            .scrollBounceBehavior(.basedOnSize)
            StatusBar(model: model, selection: $selection)
        }
        .frame(minWidth: minimumContentSize.width, maxWidth: .infinity,
               minHeight: minimumContentSize.height, maxHeight: .infinity)
        .background(Color.paper)
        .tint(Color.copper)
        .ignoresSafeArea(.container, edges: .top)
    }
}

private struct SettingsToolbar: View {
    @Binding var selection: SettingsSection
    @State private var hovered: SettingsSection?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var active
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder private var selectedBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if #available(macOS 26.0, *), !reduceTransparency, contrast == .standard {
            #if compiler(>=6.2)
            Color.clear.glassEffect(.regular, in: shape)
            #else
            shape.fill(Color.surface).overlay(shape.strokeBorder(Color.fineLine))
            #endif
        } else {
            shape.fill(Color.surface).overlay(shape.strokeBorder(Color.fineLine))
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SettingsSection.allCases) { section in
                let selected = selection == section
                Button { selection = section } label: {
                    VStack(spacing: 5) {
                        Image(systemName: section.icon)
                            .symbolVariant(selected ? .fill : .none)
                            .font(.system(size: 20, weight: .medium))
                            .frame(height: 21)
                        Text(section.rawValue).font(.callout.weight(.medium))
                    }
                    .foregroundStyle(selected ? Color.copperText : Color.primary)
                    .frame(width: section == .scroll ? 124 : 104, height: 56)
                    .contentShape(.rect)
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                        if selected {
                            selectedBackground.matchedGeometryEffect(id: "selection", in: active)
                        } else if hovered == section {
                            shape.fill(.primary.opacity(0.05))
                        }
                    }
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? section : nil }
                .keyboardShortcut(section.key, modifiers: .command)
                .help("\(section.rawValue)  ⌘\(String(section.key.character))")
                .accessibilityLabel(section.rawValue)
                .accessibilityIdentifier("settings.pane.\(section)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.top, 12).padding(.bottom, 8)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: selection)
    }
}

extension UtilityModel.Status {
    var symbol: String {
        switch self {
        case .ready: "checkmark.circle.fill"
        case .paused: "pause.circle.fill"
        case .inactive: "moon.fill"
        case .starting: "clock"
        case .idle: "power"
        case .accessNeeded, .inputUnavailable, .finderAccess: "hand.raised.fill"
        case .reviewQuit, .reviewScroll, .quitStopped, .scrollStopped, .bothStopped, .ejectUnavailable:
            "exclamationmark.triangle.fill"
        }
    }
    var tint: Color {
        switch self {
        case .ready: .positive
        case .inactive, .idle, .starting: .detail
        default: .copperText
        }
    }
    var recoveryPane: SettingsSection? {
        switch self {
        case .reviewQuit: .quit
        case .reviewScroll: .scroll
        case .accessNeeded, .inputUnavailable, .bothStopped, .quitStopped, .scrollStopped,
             .finderAccess, .ejectUnavailable: .general
        default: nil
        }
    }
}

private struct StatusBar: View {
    @ObservedObject var model: UtilityModel
    @Binding var selection: SettingsSection

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: model.state.symbol)
                .foregroundStyle(model.state.tint).accessibilityHidden(true)
            if let target = model.state.recoveryPane, selection != target {
                Button { selection = target } label: {
                    HStack(spacing: 4) {
                        Text(model.status)
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                }
                .buttonStyle(.plain).foregroundStyle(Color.copperText)
                .help("Open \(target.rawValue)")
            } else {
                Text(model.status).foregroundStyle(Color.detail)
            }
            Spacer()
            let title = model.paused ? "Resume features" : "Pause all features"
            Button { model.paused.toggle() } label: {
                Label(title, systemImage: model.paused ? "play.fill" : "pause.fill")
            }
            .accessibilityLabel(title)
            .accessibilityIdentifier("settings.pause")
            .tint(Color.copperText)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 24).frame(minHeight: 50)
        .background(.bar)
        .overlay(alignment: .top) { Color.fineLine.frame(height: 1) }
    }
}

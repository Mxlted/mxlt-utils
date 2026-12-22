import SwiftUI

extension Color {
    private static func adaptive(_ light: UInt32, _ dark: UInt32, contrast: NSColor? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua,
                                                     .accessibilityHighContrastDarkAqua])
            if let contrast, match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua {
                return contrast
            }
            let rgb = match == .darkAqua || match == .accessibilityHighContrastDarkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let paper = adaptive(0xF5F3F0, 0x201F1E)
    static let surface = adaptive(0xFFFEFD, 0x2D2C2B)
    static let fineLine = adaptive(0xE3DFDA, 0x44413F, contrast: .secondaryLabelColor)
    static let detail = adaptive(0x68635F, 0xBDB8B3, contrast: .labelColor)
    static let copper = adaptive(0xDC5924, 0xF58349)
    // White text on selected segments and default actions needs a darker fill.
    static let copperFill = Color(red: 0.70, green: 0.29, blue: 0.10)
    static let copperText = adaptive(0xA03E12, 0xFFA574, contrast: .labelColor)
    /// Outlines in the illustrations. Opaque, so lines can cross without showing the overlap.
    static let ink = adaptive(0x1F1D1C, 0xF3EFEB)
    static let positive = adaptive(0x217054, 0x7BD9AD, contrast: .labelColor)
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                shape.fill(Color.surface)
                    .shadow(color: .black.opacity(0.035), radius: 2, y: 1)
                    .overlay(shape.strokeBorder(Color.fineLine, lineWidth: 1))
            }
    }
}

struct RowSeparator: View {
    var inset: CGFloat = 16
    var body: some View {
        Color.fineLine.frame(height: 1).padding(.leading, inset).padding(.trailing, 16)
            .accessibilityHidden(true)
    }
}

struct RowText: View {
    let title: String
    var detail: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.body.weight(.medium))
            if let detail {
                Text(detail).font(.callout).foregroundStyle(Color.detail)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RowSymbol: View {
    let name: String
    var body: some View {
        Image(systemName: name).font(.system(size: 16, weight: .medium))
            .foregroundStyle(Color.detail).frame(width: 22).accessibilityHidden(true)
    }
}

struct SwitchRow: View {
    let title: String
    var detail: String?
    var symbol: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                if let symbol { RowSymbol(name: symbol) }
                RowText(title: title, detail: detail)
            }
        }
        .toggleStyle(.switch)
        .accessibilityLabel(title)
        .accessibilityHint(detail ?? "")
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

extension View {
    func sectionHeading() -> some View {
        font(.headline).accessibilityAddTraits(.isHeader).padding(.leading, 4)
    }
}

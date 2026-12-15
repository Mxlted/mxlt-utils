import SwiftUI

struct ExceptionList: View {
    let title: String
    @Binding var exceptions: [AppException]
    let needsReview: Bool
    let confirm: () -> Void
    let add: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(title).sectionHeading()
                Text("\(exceptions.count)").monospacedDigit().foregroundStyle(Color.detail)
                Spacer()
                Button("Add app…", systemImage: "plus", action: add).controlSize(.regular)
                    .tint(Color.copperText)
                    .accessibilityIdentifier("settings.exceptions.add")
            }
            SettingsGroup {
                if needsReview {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Review exceptions", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline).foregroundStyle(Color.copperText)
                        Text("Some saved exceptions couldn’t be read. Add any missing apps before resuming this feature.")
                        Button("Use reviewed list", action: confirm)
                            .accessibilityIdentifier("settings.exceptions.confirm")
                    }.padding(16)
                    RowSeparator()
                }
                if exceptions.isEmpty {
                    Text("No exceptions").foregroundStyle(Color.detail).padding(16)
                } else {
                    let counts = Dictionary(grouping: exceptions, by: \.name).mapValues(\.count)
                    LazyVStack(spacing: 0) {
                        ForEach(exceptions) { item in
                            if item.id != exceptions.first?.id { RowSeparator(inset: 50) }
                            ExceptionRow(item: item, ambiguous: counts[item.name, default: 0] > 1) {
                                exceptions.setExcluded(false, application: item)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct ExceptionRow: View {
    let item: AppException
    let ambiguous: Bool
    let remove: () -> Void
    @State private var icon: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "app.dashed").font(.title3).foregroundStyle(Color.detail)
                }
            }
            .frame(width: 24, height: 24).accessibilityHidden(true)
            .task(id: item.bundleID) {
                let workspace = NSWorkspace.shared
                if let url = workspace.urlForApplication(withBundleIdentifier: item.bundleID) {
                    icon = workspace.icon(forFile: url.path)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if ambiguous {
                    Text(item.bundleID).font(.callout).foregroundStyle(Color.detail)
                        .lineLimit(1).truncationMode(.middle)
                }
            }.help("\(item.name)\n\(item.bundleID)")
            Spacer()
            Button(action: remove) {
                Image(systemName: "minus.circle").font(.system(size: 16))
                    .frame(width: 24, height: 24).contentShape(.rect)
            }
            .buttonStyle(.plain).foregroundStyle(Color.detail)
            .help("Remove \(item.name)").accessibilityLabel("Remove \(item.name), \(item.bundleID)")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

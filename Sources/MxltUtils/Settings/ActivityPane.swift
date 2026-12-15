import SwiftUI

struct ActivityPane: View {
    @ObservedObject var model: SystemModel

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Activity").font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("Up to 80 events stay on this Mac until you quit mxlt-utils.")
                    .foregroundStyle(Color.detail)
            }
            Spacer()
            if !model.activity.isEmpty {
                Button("Clear activity") { model.activity.removeAll() }
                    .tint(Color.copperText)
                    .accessibilityIdentifier("settings.activity.clear")
            }
        }.padding(.horizontal, 4)
        if model.activity.isEmpty {
            VStack(spacing: 8) {
                ZStack {
                    HStack(spacing: 5) {
                        ForEach(0..<25, id: \.self) { index in
                            Capsule().fill(Color.detail.opacity(0.3))
                                .frame(width: 1, height: index.isMultiple(of: 4) ? 10 : 4)
                        }
                    }
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 36, weight: .medium)).foregroundStyle(Color.copper)
                        .padding(14).background(Color.surface, in: Circle())
                        .overlay(Circle().strokeBorder(Color.fineLine))
                        .shadow(color: .black.opacity(0.06), radius: 3, y: 2)
                }
                .accessibilityHidden(true).padding(.bottom, 8)
                Text("No activity yet").font(.title3.weight(.semibold))
                Text("Monitoring changes and verified close attempts will appear here.")
                    .foregroundStyle(Color.detail).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 240)
        } else {
            SettingsGroup {
                ForEach(model.activity) { entry in
                    if entry.id != model.activity.first?.id { RowSeparator() }
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(entry.date.formatted(date: .omitted, time: .standard))
                            .font(.callout.monospacedDigit()).foregroundStyle(Color.detail)
                            .frame(minWidth: 86, alignment: .leading)
                        Text(entry.message).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
            }
        }
        Label("No document names or input history are recorded.", systemImage: "lock")
            .font(.callout).foregroundStyle(Color.detail).padding(.leading, 4)
    }
}

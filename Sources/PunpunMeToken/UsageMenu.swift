import PunpunMeTokenCore
import SwiftUI

struct UsageMenu: View {
    @ObservedObject var model: UsageModel
    @AppStorage(AppTheme.storageKey) private var theme = AppTheme.p2sk8Cobalt

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(model.providers, id: \.name) { provider in
                ProviderSection(provider: provider, now: model.now)
                ThemedDivider()
            }
            HStack {
                Button("Refresh", systemImage: "arrow.clockwise") { model.refresh() }
                    .keyboardShortcut("r")
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(PillButtonStyle())
            HStack {
                Text("Theme")
                Spacer()
                Menu {
                    Picker("Theme", selection: $theme) {
                        ForEach(AppTheme.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Label(theme.displayName, systemImage: "paintpalette")
                }
                .menuStyle(.button)
                .buttonStyle(PillButtonStyle())
                .fixedSize()
            }
            Toggle("Launch at Login", isOn: Binding(
                get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                .toggleStyle(.checkbox)
            if let error = model.loginError {
                Text(error).font(.caption).foregroundStyle(theme.palette.secondary)
            }
        }
        .padding(14)
        .frame(width: 300)
        .themed(theme)
    }
}

private struct ThemedDivider: View {
    @Environment(\.palette) private var palette

    var body: some View {
        Rectangle().fill(palette.divider).frame(height: 1)
    }
}

private struct ProviderSection: View {
    @Environment(\.palette) private var palette
    let provider: any UsageProvider
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(provider.name).font(.headline)
                Spacer()
                Text(status).font(.caption).foregroundStyle(palette.secondary)
            }
            if let message = provider.message {
                Text(message).font(.caption).foregroundStyle(palette.secondary)
            }
            if provider.snapshot.groups.isEmpty {
                Text("–").foregroundStyle(palette.secondary)
            }
            ForEach(provider.snapshot.groups) { group in
                if let name = group.name {
                    Text(name).font(.subheadline).foregroundStyle(palette.secondary)
                }
                ForEach(group.limits) { LimitRow(limit: $0, now: now) }
            }
        }
    }

    private var status: String {
        let updated = UsageFormat.updated(provider.snapshot.updatedAt, now: now)
        return provider.isStale && provider.snapshot.updatedAt != nil ? "Stale · \(updated)" : updated
    }
}

private struct LimitRow: View {
    @Environment(\.palette) private var palette
    let limit: UsageLimit
    let now: Date

    var body: some View {
        let percent = limit.displayPercent(at: now)
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(limit.name)
                Spacer()
                Text(percent.map { "\($0)% used" } ?? "–").monospacedDigit()
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.pill)
                    if let percent {
                        Capsule().fill(palette.bar(UsageLevel(percent: percent)))
                            .frame(width: geometry.size.width * Double(percent) / 100)
                    }
                }
            }
            .frame(height: 6)
            Text(percent == nil && limit.resetsAt == nil ? "No data" : UsageFormat.countdown(to: limit.resetsAt, now: now))
                .font(.caption).foregroundStyle(palette.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

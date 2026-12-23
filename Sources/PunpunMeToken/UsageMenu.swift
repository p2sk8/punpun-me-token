import PunpunMeTokenCore
import SwiftUI

struct UsageMenu: View {
    @ObservedObject var model: UsageModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(model.providers, id: \.name) { provider in
                ProviderSection(provider: provider, now: model.now)
                Divider()
            }
            HStack {
                Button("Refresh", systemImage: "arrow.clockwise") { model.refresh() }
                    .keyboardShortcut("r")
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
            Toggle("Launch at Login", isOn: Binding(
                get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                .toggleStyle(.checkbox)
            if let error = model.loginError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

private struct ProviderSection: View {
    let provider: any UsageProvider
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(provider.name).font(.headline)
                Spacer()
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            if let message = provider.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            if provider.snapshot.groups.isEmpty {
                Text("–").foregroundStyle(.secondary)
            }
            ForEach(provider.snapshot.groups) { group in
                if let name = group.name {
                    Text(name).font(.subheadline).foregroundStyle(.secondary)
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
                    Capsule().fill(.quaternary)
                    if let percent {
                        Capsule().fill(color(percent))
                            .frame(width: geometry.size.width * Double(percent) / 100)
                    }
                }
            }
            .frame(height: 6)
            Text(percent == nil && limit.resetsAt == nil ? "No data" : UsageFormat.countdown(to: limit.resetsAt, now: now))
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func color(_ percent: Int) -> Color {
        switch UsageLevel(percent: percent) {
        case .normal: .green
        case .warning: .yellow
        case .critical: .red
        }
    }
}

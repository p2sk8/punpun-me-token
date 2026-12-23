import PunpunMeTokenCore
import ServiceManagement
import SwiftUI

@main
struct PunpunMeTokenApp: App {
    @StateObject private var model = UsageModel()

    var body: some Scene {
        MenuBarExtra {
            UsageMenu(model: model)
        } label: {
            Text(model.menuBarText)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class UsageModel: ObservableObject {
    let providers: [any UsageProvider] = [ClaudeProvider(), AntigravityProvider()]
    @Published private(set) var now = Date()
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var loginError: String?
    private var clock: Timer?

    init() {
        for provider in providers {
            provider.onChange = { [weak self] in self?.now = Date() }
            provider.start()
        }
        // Keeps countdowns, ages and expired windows current.
        let clock = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.now = Date() }
        }
        clock.tolerance = 3
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }

    var menuBarText: String {
        providers
            .map { "\($0.shortName) \(UsageFormat.percent($0.headlinePercent(at: now)))" }
            .joined(separator: " · ")
    }

    func refresh() {
        providers.forEach { $0.refresh() }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        if status == .requiresApproval { loginError = "Allow Punpun Me Token in System Settings > Login Items" }
    }
}

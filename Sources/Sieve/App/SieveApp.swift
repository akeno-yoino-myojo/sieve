import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onLaunch: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        onLaunch?()
    }
}

@main
struct SieveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState = AppState()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra {
            MenuPopoverView(appState: appState)
                .task {
                    appState.startServicesIfNeeded()
                }
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: MenuBarIconGenerator.makeTemplateImage(hasActiveUnlock: appState.primaryActiveOverride != nil))
                if appState.settings.showUnlockMinutesInMenuBar,
                   let minutes = appState.remainingUnlockMinutes {
                    Text("\(minutes)m")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                }
            }
            .onAppear {
                appDelegate.onLaunch = { [appState] in
                    Task { @MainActor in
                        appState.startServicesIfNeeded()
                        if !appState.settings.hasCompletedOnboarding {
                            openWindow(id: "onboarding")
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    }
                }
                appState.startServicesIfNeeded()
            }
        }
        .menuBarExtraStyle(.window)

        Window("Sieve 設定", id: "settings") {
            SettingsWindowView(appState: appState)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 620, height: 560)

        Window("Sieve ヘルプ", id: "help") {
            HelpWindowView()
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 680, height: 600)

        Window("Sieve 初期セットアップ", id: "onboarding") {
            OnboardingView(appState: appState)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 520, height: 540)
    }
}

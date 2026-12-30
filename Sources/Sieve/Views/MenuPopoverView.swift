import SwiftUI
import AppKit

public enum PopoverTab: String, CaseIterable, Identifiable {
    case today
    case rules
    case history

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .today: return "今日"
        case .rules: return "制限"
        case .history: return "履歴"
        }
    }

    public var systemImage: String {
        switch self {
        case .today: return "clock"
        case .rules: return "shield"
        case .history: return "chart.bar"
        }
    }

    public var activeSystemImage: String {
        switch self {
        case .today: return "clock.fill"
        case .rules: return "shield.fill"
        case .history: return "chart.bar.fill"
        }
    }
}

public struct MenuPopoverView: View {
    @Bindable var appState: AppState
    @Environment(\.openWindow) private var openWindow
    @State private var selectedTab: PopoverTab = .today
    @State private var editingRule: RuleEditorTarget?

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        HStack(spacing: 0) {
            leftRail
            Rectangle()
                .fill(SieveTheme.hairline)
                .frame(width: 1)
            rightMainArea
        }
        .frame(width: 390, height: 520)
        .background(SieveTheme.surface)
        .sheet(item: $editingRule) { target in
            RuleEditorSheet(appState: appState, existingRule: target.rule)
        }
        .sheet(item: $appState.activePasswordPrompt) { prompt in
            PasswordPromptView(
                appState: appState,
                request: prompt
            )
        }
        .sheet(item: $appState.activeUnlockTarget) { target in
            TemporaryUnlockSheet(
                appState: appState,
                targetRule: target.rule
            )
        }
        .onAppear {
            appState.refreshDashboard()
            appState.refreshPermissions()
        }
    }

    private var leftRail: some View {
        VStack(spacing: 0) {
            // Top monochrome Sieve mark
            SieveMarkView(size: 26, accentColor: SieveTheme.textPrimary, dotAccentColor: SieveTheme.textPrimary)
                .padding(.top, 18)
                .padding(.bottom, 18)

            // Navigation tabs
            VStack(spacing: 10) {
                ForEach(PopoverTab.allCases) { tab in
                    let isSelected = selectedTab == tab
                    Button {
                        selectedTab = tab
                        if tab == .history {
                            appState.refreshHistory()
                        } else {
                            appState.refreshDashboard()
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: isSelected ? tab.activeSystemImage : tab.systemImage)
                                .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? SieveTheme.textPrimary : SieveTheme.textSecondary)
                                .frame(width: 44, height: 34)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(isSelected ? SieveTheme.accentSoft : Color.clear)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(isSelected ? SieveTheme.accent : Color.clear, lineWidth: 1.5)
                                )

                            Text(tab.label)
                                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? SieveTheme.accent : SieveTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()

            // Bottom utility icons
            VStack(spacing: 12) {
                Button {
                    openWindow(id: "settings")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(SieveTheme.textSecondary)
                        .frame(width: 36, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("設定")

                Button {
                    openWindow(id: "help")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(SieveTheme.textSecondary)
                        .frame(width: 36, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("ヘルプ")
            }
            .padding(.bottom, 14)
        }
        .frame(width: 64)
        .frame(maxHeight: .infinity)
        .background(SieveTheme.railBackground)
    }

    private var rightMainArea: some View {
        VStack(spacing: 0) {
            Group {
                switch selectedTab {
                case .today:
                    TodayView(appState: appState)
                case .rules:
                    RulesView(appState: appState) { rule in
                        editingRule = RuleEditorTarget(rule: rule)
                    }
                case .history:
                    HistoryView(appState: appState)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle()
                .fill(SieveTheme.hairline)
                .frame(height: 1)

            footerBar
        }
        .background(SieveTheme.surface)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            footerUpdateControl
            Spacer()
            if let minutes = appState.remainingUnlockMinutes {
                HStack(spacing: 4) {
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 10))
                    Text("\(minutes)m")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(SieveTheme.warning)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(SieveTheme.warningSoft))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(SieveTheme.surface)
    }

    @ViewBuilder
    private var footerUpdateControl: some View {
        switch appState.updateStatus {
        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("確認中")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SieveTheme.textSecondary)
            }

        case .updateAvailable(let release):
            Button {
                appState.requestInstallUpdate(release)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 11))
                    Text("v\(release.cleanVersion) に更新")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(SieveTheme.accent))
            }
            .buttonStyle(.plain)

        case .downloading(let progress):
            HStack(spacing: 6) {
                ProgressView(value: progress)
                    .frame(width: 48)
                Text("取得中")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SieveTheme.accent)
            }

        case .installing:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("更新適用中")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SieveTheme.accent)
            }

        case .upToDate(let version):
            Button {
                Task { await appState.checkForUpdates() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(SieveTheme.textPrimary)
                    Text("v\(version) 最新")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(SieveTheme.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

        case .error(let message):
            Button {
                Task { await appState.checkForUpdates() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 10))
                        .foregroundStyle(SieveTheme.warning)
                    Text(message)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(SieveTheme.textSecondary)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

        case .idle:
            Button {
                Task { await appState.checkForUpdates() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                    Text("v\(AppConfig.currentVersion)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(SieveTheme.textSecondary)
            }
            .buttonStyle(.plain)
        }
    }
}

public struct RuleEditorTarget: Identifiable {
    public let id = UUID()
    public let rule: BlockRule?
}

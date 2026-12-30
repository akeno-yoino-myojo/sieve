import SwiftUI

private enum TodaySubTab: String, CaseIterable, Identifiable {
    case apps
    case sites
    case limited

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apps: return "アプリ"
        case .sites: return "サイト"
        case .limited: return "制限中"
        }
    }
}

public struct TodayView: View {
    @Bindable var appState: AppState
    @State private var subTab: TodaySubTab = .apps

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top metric header
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("今日")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(SieveTheme.textSecondary)
                    Text(SieveTheme.formatDuration(appState.todayTotalSeconds))
                        .font(.system(size: 30, weight: .bold).monospacedDigit())
                        .foregroundStyle(SieveTheme.textPrimary)
                }
                Spacer()
                HStack(spacing: 6) {
                    if !appState.isAccessibilityTrusted {
                        Button {
                            AccessibilityBridge.openAccessibilitySettings()
                        } label: {
                            Image(systemName: "hand.raised")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(SieveTheme.warning)
                                .padding(6)
                                .background(Circle().fill(SieveTheme.warningSoft))
                        }
                        .buttonStyle(.plain)
                        .help("アクセシビリティ権限")
                    }
                    Button {
                        appState.activeUnlockTarget = UnlockSheetTarget(rule: nil)
                    } label: {
                        Image(systemName: appState.primaryActiveOverride != nil ? "lock.open" : "lock")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(appState.primaryActiveOverride != nil ? SieveTheme.warning : SieveTheme.textSecondary)
                            .padding(6)
                            .background(
                                Circle()
                                    .fill(appState.primaryActiveOverride != nil ? SieveTheme.warningSoft : SieveTheme.railBackground)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("一時解除")
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 14)

            // Underline sub-tabs (Dropbox style)
            HStack(spacing: 20) {
                ForEach(TodaySubTab.allCases) { tab in
                    let isSelected = subTab == tab
                    Button {
                        subTab = tab
                    } label: {
                        VStack(spacing: 7) {
                            Text(tab.title)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? SieveTheme.textPrimary : SieveTheme.textSecondary)
                            Rectangle()
                                .fill(isSelected ? SieveTheme.textPrimary : Color.clear)
                                .frame(height: 2)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 18)

            Rectangle()
                .fill(SieveTheme.hairline)
                .frame(height: 1)

            // List content
            ScrollView {
                LazyVStack(spacing: 0) {
                    switch subTab {
                    case .apps:
                        appsList
                    case .sites:
                        sitesList
                    case .limited:
                        limitedRulesList
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder
    private var appsList: some View {
        if appState.todayApps.isEmpty {
            emptyState(icon: "app.dashed", label: "記録なし")
        } else {
            let maxSeconds = max(1, appState.todayApps.first?.seconds ?? 1)
            ForEach(appState.todayApps) { item in
                usageBarRow(
                    title: item.appName,
                    subtitle: nil,
                    seconds: item.seconds,
                    ratio: Double(item.seconds) / Double(maxSeconds),
                    tint: SieveTheme.accent
                )
            }
        }
    }

    @ViewBuilder
    private var sitesList: some View {
        if appState.todaySites.isEmpty {
            emptyState(icon: "globe", label: "記録なし")
        } else {
            let maxSeconds = max(1, appState.todaySites.first?.seconds ?? 1)
            ForEach(appState.todaySites) { item in
                usageBarRow(
                    title: item.displayName,
                    subtitle: item.siteKey != item.displayName ? item.siteKey : nil,
                    seconds: item.seconds,
                    ratio: Double(item.seconds) / Double(maxSeconds),
                    tint: SieveTheme.accent
                )
            }
        }
    }

    @ViewBuilder
    private var limitedRulesList: some View {
        let blockRules = appState.activeBlockRules
        if blockRules.isEmpty {
            emptyState(icon: "shield.slash", label: "制限なし")
        } else {
            ForEach(blockRules) { rule in
                let eval = appState.evaluation(for: rule)
                limitedRuleRow(rule: rule, evaluation: eval)
            }
        }
    }

    private func usageBarRow(title: String, subtitle: String?, seconds: Int, ratio: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SieveTheme.textPrimary)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(SieveTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text(SieveTheme.formatDuration(seconds))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(SieveTheme.textSecondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(SieveTheme.track)
                        .frame(height: 4)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(3, geo.size.width * min(1, max(0, ratio))), height: 4)
                }
            }
            .frame(height: 4)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private func limitedRuleRow(rule: BlockRule, evaluation: RuleEvaluation) -> some View {
        let ratio: Double = {
            if rule.limitSeconds <= 0 { return 1.0 }
            return min(1.0, max(0.0, Double(evaluation.usedSeconds) / Double(rule.limitSeconds)))
        }()

        let tint: Color = {
            switch evaluation {
            case .blocked: return SieveTheme.danger
            case .unlocked: return SieveTheme.warning
            case .allowed: return ratio > 0.8 ? SieveTheme.warning : SieveTheme.accent
            }
        }()

        let statusText: String = {
            switch evaluation {
            case .blocked(let reason, _, _, _):
                return reason == .alwaysBlocked ? "禁止" : "上限"
            case .unlocked(let expiresAt, _, _, _):
                return "〜\(SieveTheme.formatTimeHHMM(expiresAt))"
            case .allowed(let rem, _, _):
                return "残 \(SieveTheme.formatRemaining(rem))"
            }
        }()

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(rule.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SieveTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text(statusText)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(tint)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(SieveTheme.track).frame(height: 4)
                        Capsule()
                            .fill(tint)
                            .frame(width: max(3, geo.size.width * ratio), height: 4)
                    }
                }
                .frame(height: 4)
            }

            Button {
                appState.activeUnlockTarget = UnlockSheetTarget(rule: rule)
            } label: {
                Image(systemName: {
                    if case .unlocked = evaluation { return "lock.open.fill" }
                    return "lock.fill"
                }())
                .font(.system(size: 11))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(Circle().fill(SieveTheme.railBackground))
            }
            .buttonStyle(.plain)
            .help("一時解除")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private func emptyState(icon: String, label: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(SieveTheme.textSecondary.opacity(0.6))
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SieveTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
    }
}

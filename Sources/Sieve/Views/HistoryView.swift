import SwiftUI

public struct HistoryView: View {
    @Bindable var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header with 7d / 30d selector
            HStack {
                Text("履歴")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SieveTheme.textPrimary)
                Spacer()
                HStack(spacing: 2) {
                    rangeButton(days: 7, label: "7日")
                    rangeButton(days: 30, label: "30日")
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 7).fill(SieveTheme.railBackground))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            // Minimal bar chart
            barChart
                .padding(.horizontal, 16)
                .padding(.bottom, 12)

            Rectangle()
                .fill(SieveTheme.hairline)
                .frame(height: 1)

            // Selected day summary & breakdowns
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let selectedDay = appState.historyDays.first(where: { $0.dayKey == appState.selectedHistoryDayKey }) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(SieveTheme.formatShortDayLabel(selectedDay.dayKey))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(SieveTheme.textSecondary)
                            Spacer()
                            Text(SieveTheme.formatDuration(selectedDay.totalSeconds))
                                .font(.system(size: 18, weight: .bold).monospacedDigit())
                                .foregroundStyle(SieveTheme.textPrimary)
                        }
                    }

                    if !appState.selectedHistoryApps.isEmpty {
                        breakdownSection(title: "アプリ上位") {
                            let maxSec = max(1, appState.selectedHistoryApps.first?.seconds ?? 1)
                            ForEach(appState.selectedHistoryApps.prefix(5)) { item in
                                miniRow(name: item.appName, seconds: item.seconds, ratio: Double(item.seconds) / Double(maxSec))
                            }
                        }
                    }

                    if !appState.selectedHistorySites.isEmpty {
                        breakdownSection(title: "サイト上位") {
                            let maxSec = max(1, appState.selectedHistorySites.first?.seconds ?? 1)
                            ForEach(appState.selectedHistorySites.prefix(5)) { item in
                                miniRow(name: item.displayName, seconds: item.seconds, ratio: Double(item.seconds) / Double(maxSec))
                            }
                        }
                    }

                    if appState.selectedHistoryApps.isEmpty && appState.selectedHistorySites.isEmpty {
                        Text("データなし")
                            .font(.system(size: 12))
                            .foregroundStyle(SieveTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 36)
                    }
                }
                .padding(16)
            }
        }
    }

    private func rangeButton(days: Int, label: String) -> some View {
        let active = appState.historyRangeDays == days
        return Button {
            appState.refreshHistory(rangeDays: days)
        } label: {
            Text(label)
                .font(.system(size: 11, weight: active ? .semibold : .medium).monospacedDigit())
                .foregroundStyle(active ? SieveTheme.textPrimary : SieveTheme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(active ? Color.white : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private var barChart: some View {
        let maxSeconds = max(60, appState.historyDays.map(\.totalSeconds).max() ?? 60)
        return HStack(alignment: .bottom, spacing: appState.historyRangeDays > 10 ? 3 : 8) {
            ForEach(appState.historyDays) { day in
                let isSelected = day.dayKey == appState.selectedHistoryDayKey
                let heightRatio = Double(day.totalSeconds) / Double(maxSeconds)
                Button {
                    appState.loadHistoryDetails(for: day.dayKey)
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(SieveTheme.track)
                                .frame(height: 88)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(isSelected ? SieveTheme.accent : SieveTheme.accent.opacity(0.35))
                                .frame(height: day.totalSeconds > 0 ? max(4, 88 * heightRatio) : 0)
                        }
                        if appState.historyRangeDays <= 7 {
                            Text(SieveTheme.formatShortDayLabel(day.dayKey))
                                .font(.system(size: 9, weight: isSelected ? .bold : .regular).monospacedDigit())
                                .foregroundStyle(isSelected ? SieveTheme.accent : SieveTheme.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: appState.historyRangeDays <= 7 ? 106 : 92)
    }

    private func breakdownSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SieveTheme.textSecondary)
            content()
        }
    }

    private func miniRow(name: String, seconds: Int, ratio: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SieveTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text(SieveTheme.formatDuration(seconds))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(SieveTheme.textSecondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(SieveTheme.track).frame(height: 3)
                    Capsule().fill(SieveTheme.accent).frame(width: max(3, geo.size.width * min(1, ratio)), height: 3)
                }
            }
            .frame(height: 3)
        }
    }
}

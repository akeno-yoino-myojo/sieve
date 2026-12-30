import SwiftUI

public struct RulesView: View {
    @Bindable var appState: AppState
    let onEdit: (BlockRule?) -> Void

    public init(appState: AppState, onEdit: @escaping (BlockRule?) -> Void) {
        self.appState = appState
        self.onEdit = onEdit
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("制限ルール")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SieveTheme.textPrimary)
                Spacer()

                Menu {
                    ForEach(RulePreset.allPresets) { preset in
                        Button {
                            appState.addPreset(preset)
                        } label: {
                            Label(preset.title, systemImage: preset.systemImage)
                        }
                    }
                } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SieveTheme.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7).fill(SieveTheme.railBackground))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("プリセット追加")

                Button {
                    onEdit(nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7).fill(SieveTheme.accent))
                }
                .buttonStyle(.plain)
                .help("ルール追加")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Rectangle()
                .fill(SieveTheme.hairline)
                .frame(height: 1)

            if appState.rules.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "shield")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(SieveTheme.textSecondary.opacity(0.6))
                    Text("ルールなし")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SieveTheme.textSecondary)
                    HStack(spacing: 8) {
                        Button("Instagram") {
                            if let preset = RulePreset.allPresets.first(where: { $0.id == "instagram_dm_allowed" }) {
                                appState.addPreset(preset)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("YT Shorts") {
                            if let preset = RulePreset.allPresets.first(where: { $0.id == "youtube_shorts" }) {
                                appState.addPreset(preset)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(appState.rules) { rule in
                            ruleRow(rule)
                            Rectangle()
                                .fill(SieveTheme.hairline)
                                .frame(height: 1)
                                .padding(.leading, 16)
                        }
                    }
                }
            }
        }
    }

    private func ruleRow(_ rule: BlockRule) -> some View {
        let badgeFG: Color = {
            if rule.action == .allow { return SieveTheme.success }
            if rule.limitMinutes == 0 { return SieveTheme.danger }
            return SieveTheme.accent
        }()
        let badgeBG: Color = {
            if rule.action == .allow { return SieveTheme.successSoft }
            if rule.limitMinutes == 0 { return SieveTheme.dangerSoft }
            return SieveTheme.accentSoft
        }()

        return HStack(spacing: 10) {
            Button {
                onEdit(rule)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(rule.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(rule.isEnabled ? SieveTheme.textPrimary : SieveTheme.textSecondary)
                            .lineLimit(1)

                        Text(rule.badgeText)
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(badgeFG)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(badgeBG))
                    }

                    Text(rule.pattern)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(SieveTheme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { newValue in
                    appState.requestToggleRule(rule, enabled: newValue)
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

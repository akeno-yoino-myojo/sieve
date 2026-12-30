import SwiftUI

public struct RuleEditorSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let existingRule: BlockRule?

    @State private var name: String
    @State private var pattern: String
    @State private var includeSubdomains: Bool
    @State private var isEnabled: Bool
    @State private var action: RuleAction
    @State private var limitMode: LimitMode
    @State private var limitMinutes: Int
    @State private var hourlyWindowMode: HourlyWindowMode
    @State private var validationError: String?

    public init(appState: AppState, existingRule: BlockRule?) {
        self.appState = appState
        self.existingRule = existingRule
        _name = State(initialValue: existingRule?.name ?? "")
        _pattern = State(initialValue: existingRule?.pattern ?? "")
        _includeSubdomains = State(initialValue: existingRule?.includeSubdomains ?? true)
        _isEnabled = State(initialValue: existingRule?.isEnabled ?? true)
        _action = State(initialValue: existingRule?.action ?? .block)
        _limitMode = State(initialValue: existingRule?.limitMode ?? .daily)
        _limitMinutes = State(initialValue: existingRule?.limitMinutes ?? 15)
        _hourlyWindowMode = State(initialValue: existingRule?.hourlyWindowMode ?? .rolling60m)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(existingRule == nil ? "ルールを追加" : "ルールを編集")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("キャンセル") { dismiss() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(SieveTheme.textSecondary)
            }
            .padding(16)

            Rectangle().fill(SieveTheme.hairline).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if existingRule == nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("プリセット")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(SieveTheme.textSecondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(RulePreset.allPresets) { preset in
                                        Button {
                                            appState.addPreset(preset)
                                            dismiss()
                                        } label: {
                                            Label(preset.title, systemImage: preset.systemImage)
                                                .font(.system(size: 11, weight: .medium))
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 5)
                                                .background(Capsule().fill(SieveTheme.accentSoft))
                                                .foregroundStyle(SieveTheme.accent)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    field("名前") {
                        TextField("Instagram", text: $name)
                            .textFieldStyle(.roundedBorder)
                    }

                    field("URL / ドメインパターン") {
                        TextField("instagram.com または youtube.com/shorts", text: $pattern)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }

                    Toggle("サブドメインを含む", isOn: $includeSubdomains)
                        .font(.system(size: 12))

                    field("種別") {
                        Picker("", selection: $action) {
                            ForEach(RuleAction.allCases) { item in
                                Text(item.displayName).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    if action == .block {
                        field("集計単位") {
                            Picker("", selection: $limitMode) {
                                ForEach(LimitMode.allCases) { item in
                                    Text(item.displayName).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }

                        if limitMode == .hourly {
                            field("時間窓") {
                                Picker("", selection: $hourlyWindowMode) {
                                    ForEach(HourlyWindowMode.allCases) { item in
                                        Text(item.displayName).tag(item)
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                            }
                        }

                        field("上限分数（0 = 常時ブロック）") {
                            HStack(spacing: 10) {
                                TextField("15", value: $limitMinutes, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 80)
                                    .font(.system(size: 13).monospacedDigit())
                                Stepper("", value: $limitMinutes, in: 0...1440, step: 5)
                                    .labelsHidden()
                                Text(limitMinutes == 0 ? "常時ブロック" : "\(limitMinutes)分")
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(limitMinutes == 0 ? SieveTheme.danger : SieveTheme.textSecondary)
                            }
                        }
                    }

                    if let error = validationError {
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(SieveTheme.danger)
                    }
                }
                .padding(16)
            }

            Rectangle().fill(SieveTheme.hairline).frame(height: 1)

            HStack {
                if let existing = existingRule {
                    Button(role: .destructive) {
                        dismiss()
                        appState.performProtected(operation: .deleteRule, title: "「\(existing.name)」を削除") {
                            appState.deleteRule(id: existing.id)
                        }
                    } label: {
                        Text("削除")
                            .foregroundStyle(SieveTheme.danger)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button("保存") {
                    saveAction()
                }
                .buttonStyle(.borderedProminent)
                .tint(SieveTheme.accent)
            }
            .padding(14)
        }
        .frame(width: 360, height: 460)
        .background(SieveTheme.surface)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SieveTheme.textSecondary)
            content()
        }
    }

    private func saveAction() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            validationError = "名前を入力してください"
            return
        }
        guard URLNormalizer.normalize(trimmedPattern) != nil else {
            validationError = "有効なドメインまたはURLパターンを入力してください"
            return
        }

        let newRule = BlockRule(
            id: existingRule?.id ?? UUID(),
            name: trimmedName,
            pattern: trimmedPattern,
            includeSubdomains: includeSubdomains,
            isEnabled: isEnabled,
            action: action,
            limitMode: limitMode,
            limitMinutes: max(0, limitMinutes),
            hourlyWindowMode: hourlyWindowMode,
            createdAt: existingRule?.createdAt ?? Date(),
            updatedAt: Date()
        )

        let operation: SettingsOperation
        let title: String
        if let existing = existingRule {
            if newRule.action == .allow {
                operation = .editAllowRule
                title = "例外ルールを変更"
            } else if RuleEngine.isLooseningChange(old: existing, new: newRule) {
                operation = .loosenBlockRule
                title = "制限を緩和"
            } else {
                operation = .tightenBlockRule
                title = "制限を強化"
            }
        } else {
            operation = newRule.action == .allow ? .addAllowRule : .addBlockRule
            title = newRule.action == .allow ? "例外ルールを追加" : "制限ルールを追加"
        }

        dismiss()
        appState.performProtected(operation: operation, title: title) {
            appState.saveRule(newRule)
        }
    }
}

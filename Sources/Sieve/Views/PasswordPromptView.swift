import SwiftUI

public struct PasswordPromptView: View {
    @Bindable var appState: AppState
    let request: PasswordPromptRequest
    @Environment(\.dismiss) private var dismiss

    @State private var password = ""
    @State private var errorMessage: String?

    public init(appState: AppState, request: PasswordPromptRequest) {
        self.appState = appState
        self.request = request
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 16))
                    .foregroundStyle(SieveTheme.accent)
                Text(request.title)
                    .font(.system(size: 14, weight: .semibold))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(request.kind.displayName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SieveTheme.textSecondary)
                SecureField("パスワードを入力", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submit)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(SieveTheme.danger)
            }

            HStack {
                Spacer()
                Button("キャンセル") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("確認") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .tint(SieveTheme.accent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 300)
        .background(SieveTheme.surface)
    }

    private func submit() {
        guard appState.passwordService.verify(password, for: request.kind) else {
            errorMessage = "パスワードが正しくありません"
            password = ""
            return
        }
        let action = request.onSuccess
        dismiss()
        action()
    }
}

public struct TemporaryUnlockSheet: View {
    @Bindable var appState: AppState
    let targetRule: BlockRule?
    @Environment(\.dismiss) private var dismiss

    @State private var selectedDuration: UnlockDuration = .fiveMinutes
    @State private var unlockAll = false
    @State private var password = ""
    @State private var errorMessage: String?

    public init(appState: AppState, targetRule: BlockRule?) {
        self.appState = appState
        self.targetRule = targetRule
        _unlockAll = State(initialValue: targetRule == nil)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "lock.open")
                    .font(.system(size: 16))
                    .foregroundStyle(SieveTheme.warning)
                Text(targetRule.map { "\($0.name) を一時解除" } ?? "すべての制限を一時解除")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
            }

            // Active overrides quick revoke list
            if !appState.activeOverrides.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("現在の解除")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SieveTheme.textSecondary)
                    ForEach(appState.activeOverrides) { ov in
                        HStack {
                            Text(ov.ruleId.flatMap { id in appState.rules.first(where: { $0.id == id })?.name } ?? "全体")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Text("〜\(SieveTheme.formatTimeHHMM(ov.expiresAt))")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(SieveTheme.warning)
                            Button {
                                appState.revokeOverride(id: ov.id)
                            } label: {
                                Text("再ロック")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(SieveTheme.danger)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(SieveTheme.warningSoft.opacity(0.6)))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("解除時間")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SieveTheme.textSecondary)
                HStack(spacing: 5) {
                    ForEach(UnlockDuration.allCases) { duration in
                        let selected = selectedDuration == duration
                        Button {
                            selectedDuration = duration
                        } label: {
                            Text(duration.displayName)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium).monospacedDigit())
                                .foregroundStyle(selected ? SieveTheme.accent : SieveTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(selected ? SieveTheme.accentSoft : SieveTheme.railBackground)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(selected ? SieveTheme.accent : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if targetRule != nil {
                Toggle("すべての制限を一時解除", isOn: $unlockAll)
                    .font(.system(size: 12))
            }

            if appState.passwordService.hasPassword(for: .unlock) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("一時解除パスワード")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SieveTheme.textSecondary)
                    SecureField("パスワードを入力", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(submit)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(SieveTheme.danger)
            }

            HStack {
                Spacer()
                Button("閉じる") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("一時解除") { submit() }
                    .buttonStyle(.borderedProminent)
                    .tint(SieveTheme.accent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 330)
        .background(SieveTheme.surface)
    }

    private func submit() {
        if appState.passwordService.hasPassword(for: .unlock) {
            guard appState.passwordService.verify(password, for: .unlock) else {
                errorMessage = "パスワードが正しくありません"
                password = ""
                return
            }
        }
        let targetId = unlockAll ? nil : targetRule?.id
        appState.grantTemporaryUnlock(ruleId: targetId, duration: selectedDuration)
        dismiss()
    }
}

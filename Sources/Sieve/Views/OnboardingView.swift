import SwiftUI

public struct OnboardingView: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var step = 0
    @State private var unlockPassword = ""
    @State private var settingsPassword = ""
    @State private var errorMessage: String?
    @State private var addedPresetIDs: Set<String> = []

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                SieveMarkView(size: 26)
                Text("Sieve 初期セットアップ")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Text("\(step + 1) / 3")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(SieveTheme.textSecondary)
            }
            .padding(20)
            .background(Color.white)

            Rectangle().fill(SieveTheme.hairline).frame(height: 1)

            // Step content
            Group {
                switch step {
                case 0:
                    passwordStep
                case 1:
                    permissionStep
                default:
                    presetStep
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(SieveTheme.railBackground)

            Rectangle().fill(SieveTheme.hairline).frame(height: 1)

            // Footer buttons
            HStack {
                if step > 0 {
                    Button("戻る") {
                        errorMessage = nil
                        step -= 1
                    }
                }
                Spacer()
                if step == 0 {
                    Button("スキップして次へ") {
                        errorMessage = nil
                        step = 1
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(SieveTheme.textSecondary)
                    .padding(.trailing, 8)
                }

                Button(step == 2 ? "完了" : "次へ") {
                    advance()
                }
                .buttonStyle(.borderedProminent)
                .tint(SieveTheme.accent)
            }
            .padding(16)
            .background(Color.white)
        }
        .frame(width: 520, height: 500)
    }

    private var passwordStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("2種類のパスワードを設定")
                .font(.system(size: 15, weight: .semibold))
            Text("一時解除用と設定変更用で異なるパスワードを設定することを推奨します。ハッシュは Keychain に安全に保存されます。")
                .font(.system(size: 12))
                .foregroundStyle(SieveTheme.textSecondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("一時解除パスワード")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(SieveTheme.textSecondary)
                SecureField("5分・15分などの一時解除に使用", text: $unlockPassword)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("設定変更パスワード")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(SieveTheme.textSecondary)
                SecureField("ルール削除・上限延長・アプリ終了に使用", text: $settingsPassword)
                    .textFieldStyle(.roundedBorder)
            }

            if !unlockPassword.isEmpty && unlockPassword == settingsPassword {
                Label("異なる文字列を推奨します", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SieveTheme.warning)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SieveTheme.danger)
            }
        }
    }

    private var permissionStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ブラウザ監視の権限を許可")
                .font(.system(size: 15, weight: .semibold))
            Text("Safari / Chrome / Brave / Arc などの監視はオートメーション権限、Firefox / Zen Browser はアクセシビリティ権限が必要です。")
                .font(.system(size: 12))
                .foregroundStyle(SieveTheme.textSecondary)

            VStack(spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("アクセシビリティ")
                            .font(.system(size: 13, weight: .semibold))
                        Text(appState.isAccessibilityTrusted ? "許可済み" : "未許可（Firefox / Zen 等に必要）")
                            .font(.system(size: 11))
                            .foregroundStyle(appState.isAccessibilityTrusted ? SieveTheme.success : SieveTheme.warning)
                    }
                    Spacer()
                    Button("許可ダイアログ") {
                        AccessibilityBridge.promptForPermission()
                        appState.refreshPermissions()
                    }
                    .controlSize(.small)
                    Button("設定を開く") {
                        AccessibilityBridge.openAccessibilitySettings()
                    }
                    .controlSize(.small)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("オートメーション")
                            .font(.system(size: 13, weight: .semibold))
                        Text("各ブラウザ初回アクセス時に確認されます")
                            .font(.system(size: 11))
                            .foregroundStyle(SieveTheme.textSecondary)
                    }
                    Spacer()
                    Button("設定を開く") {
                        AccessibilityBridge.openAutomationSettings()
                    }
                    .controlSize(.small)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
            }
        }
    }

    private var presetStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("プリセットルールを追加")
                .font(.system(size: 15, weight: .semibold))
            Text("後から「制限」タブでいつでも変更・削除できます。")
                .font(.system(size: 12))
                .foregroundStyle(SieveTheme.textSecondary)

            VStack(spacing: 8) {
                ForEach(RulePreset.allPresets) { preset in
                    let isAdded = addedPresetIDs.contains(preset.id)
                    HStack(spacing: 12) {
                        Image(systemName: preset.systemImage)
                            .font(.system(size: 15))
                            .foregroundStyle(SieveTheme.accent)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 8).fill(SieveTheme.accentSoft))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.title)
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(preset.subtitle)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(SieveTheme.textSecondary)
                        }
                        Spacer()
                        Button(isAdded ? "追加済み" : "追加") {
                            appState.addPreset(preset)
                            addedPresetIDs.insert(preset.id)
                        }
                        .controlSize(.small)
                        .disabled(isAdded)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                }
            }
        }
    }

    private func advance() {
        if step == 0 {
            if !unlockPassword.isEmpty || !settingsPassword.isEmpty {
                guard !unlockPassword.isEmpty && !settingsPassword.isEmpty else {
                    errorMessage = "両方のパスワードを入力するか、スキップしてください"
                    return
                }
                do {
                    try appState.passwordService.setPassword(unlockPassword, for: .unlock)
                    try appState.passwordService.setPassword(settingsPassword, for: .settings)
                } catch {
                    errorMessage = error.localizedDescription
                    return
                }
            }
            errorMessage = nil
            step = 1
        } else if step == 1 {
            appState.refreshPermissions()
            step = 2
        } else {
            var updated = appState.settings
            updated.hasCompletedOnboarding = true
            appState.updateSettings(updated)
            dismiss()
        }
    }
}

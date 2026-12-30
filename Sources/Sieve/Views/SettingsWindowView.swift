import SwiftUI

public struct SettingsWindowView: View {
    @Bindable var appState: AppState

    @State private var githubOwner: String = ""
    @State private var githubRepo: String = ""
    @State private var githubToken: String = ""
    @State private var hasStoredToken: Bool = false

    @State private var newUnlockPassword: String = ""
    @State private var newSettingsPassword: String = ""
    @State private var launchAtLogin: Bool = LaunchAtLoginManager.isEnabled
    @State private var statusBanner: String?

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if let statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(SieveTheme.accent)
                        Text(statusBanner)
                            .font(.system(size: 12))
                        Spacer()
                        Button { self.statusBanner = nil } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10))
                                .foregroundStyle(SieveTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(SieveTheme.accentSoft))
                }

                // 1. Permissions
                sectionCard(title: "権限ステータス", icon: "hand.raised") {
                    HStack {
                        Label(
                            appState.isAccessibilityTrusted ? "アクセシビリティ: 許可済み" : "アクセシビリティ: 未許可",
                            systemImage: appState.isAccessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(appState.isAccessibilityTrusted ? SieveTheme.success : SieveTheme.warning)
                        Spacer()
                        Button("更新") { appState.refreshPermissions() }
                            .controlSize(.small)
                        Button("システム設定を開く") {
                            AccessibilityBridge.openAccessibilitySettings()
                        }
                        .controlSize(.small)
                    }

                    HStack {
                        Label(
                            appState.lastAutomationDeniedBundleId == nil ? "オートメーション: 正常 / 初回確認" : "オートメーション: 拒否されたブラウザあり",
                            systemImage: appState.lastAutomationDeniedBundleId == nil ? "checkmark.circle" : "exclamationmark.triangle.fill"
                        )
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(appState.lastAutomationDeniedBundleId == nil ? SieveTheme.textSecondary : SieveTheme.warning)
                        Spacer()
                        Button("システム設定を開く") {
                            AccessibilityBridge.openAutomationSettings()
                        }
                        .controlSize(.small)
                    }
                }

                // 2. General & Tracking
                sectionCard(title: "動作・トラッキング", icon: "slider.horizontal.3") {
                    HStack {
                        Text("1日のリセット時刻")
                            .font(.system(size: 12.5))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { appState.settings.dailyResetHour },
                            set: { newHour in
                                guard newHour != appState.settings.dailyResetHour else { return }
                                appState.performProtected(operation: .changeResetHour, title: "リセット時刻を変更") {
                                    var updated = appState.settings
                                    updated.dailyResetHour = newHour
                                    appState.updateSettings(updated)
                                }
                            }
                        )) {
                            ForEach(0...6, id: \.self) { hour in
                                Text(String(format: "%02d:00", hour)).tag(hour)
                            }
                        }
                        .frame(width: 110)
                    }

                    Toggle("全ウィンドウの全タブを監視（AppleScript対応ブラウザ）", isOn: Binding(
                        get: { appState.settings.scanAllTabs },
                        set: { value in
                            var updated = appState.settings
                            updated.scanAllTabs = value
                            appState.updateSettings(updated)
                        }
                    ))
                    .font(.system(size: 12.5))

                    Toggle("一時解除中に残り分数をメニューバーに表示", isOn: Binding(
                        get: { appState.settings.showUnlockMinutesInMenuBar },
                        set: { value in
                            var updated = appState.settings
                            updated.showUnlockMinutesInMenuBar = value
                            appState.updateSettings(updated)
                        }
                    ))
                    .font(.system(size: 12.5))

                    Toggle("厳格モード（制限を緩める操作のみパスワード必須）", isOn: Binding(
                        get: { appState.settings.strictMode },
                        set: { newValue in
                            let op: SettingsOperation = newValue ? .enableStrictMode : .disableStrictMode
                            let title = newValue ? "厳格モードを有効化" : "厳格モードを無効化"
                            appState.performProtected(operation: op, title: title) {
                                var updated = appState.settings
                                updated.strictMode = newValue
                                appState.updateSettings(updated)
                            }
                        }
                    ))
                    .font(.system(size: 12.5))

                    HStack {
                        Toggle("Macログイン時に自動起動", isOn: Binding(
                            get: { launchAtLogin },
                            set: { newValue in
                                if !newValue {
                                    appState.performProtected(operation: .disableLaunchAtLogin, title: "自動起動をオフ") {
                                        applyLaunchAtLogin(false)
                                    }
                                } else {
                                    applyLaunchAtLogin(true)
                                }
                            }
                        ))
                        .font(.system(size: 12.5))
                        Spacer()
                        Text(LaunchAtLoginManager.statusDescription)
                            .font(.system(size: 11))
                            .foregroundStyle(SieveTheme.textSecondary)
                    }
                }

                // 3. Passwords
                sectionCard(title: "パスワード（Keychain PBKDF2保存）", icon: "key") {
                    HStack {
                        SecureField("新しい一時解除パスワード", text: $newUnlockPassword)
                            .textFieldStyle(.roundedBorder)
                        Button("変更") {
                            let pw = newUnlockPassword
                            guard !pw.isEmpty else { return }
                            appState.performProtected(operation: .changePasswords, title: "一時解除パスワードを変更") {
                                do {
                                    try appState.passwordService.setPassword(pw, for: .unlock)
                                    newUnlockPassword = ""
                                    statusBanner = "一時解除パスワードを更新しました"
                                } catch {
                                    statusBanner = error.localizedDescription
                                }
                            }
                        }
                        .controlSize(.small)
                    }

                    HStack {
                        SecureField("新しい設定変更パスワード", text: $newSettingsPassword)
                            .textFieldStyle(.roundedBorder)
                        Button("変更") {
                            let pw = newSettingsPassword
                            guard !pw.isEmpty else { return }
                            appState.performProtected(operation: .changePasswords, title: "設定変更パスワードを変更") {
                                do {
                                    try appState.passwordService.setPassword(pw, for: .settings)
                                    newSettingsPassword = ""
                                    statusBanner = "設定変更パスワードを更新しました"
                                } catch {
                                    statusBanner = error.localizedDescription
                                }
                            }
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 12) {
                        passwordStatusPill(label: "一時解除", configured: appState.passwordService.hasPassword(for: .unlock))
                        passwordStatusPill(label: "設定変更", configured: appState.passwordService.hasPassword(for: .settings))
                    }
                }

                // 4. GitHub Auto-Update
                sectionCard(title: "GitHub 連携・アップデート", icon: "arrow.triangle.2.circlepath") {
                    HStack(spacing: 8) {
                        TextField("owner", text: $githubOwner)
                            .textFieldStyle(.roundedBorder)
                        Text("/")
                            .foregroundStyle(SieveTheme.textSecondary)
                        TextField("repo", text: $githubRepo)
                            .textFieldStyle(.roundedBorder)
                        Button("保存") {
                            var updated = appState.settings
                            updated.githubOwner = githubOwner
                            updated.githubRepo = githubRepo
                            appState.updateSettings(updated)
                            statusBanner = "リポジトリ設定を保存しました"
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        SecureField(hasStoredToken ? "保存済み（上書き時のみ入力）" : "GitHub PAT（Privateリポジトリ用・任意）", text: $githubToken)
                            .textFieldStyle(.roundedBorder)
                        Button("保存") {
                            do {
                                try appState.passwordService.saveGitHubToken(githubToken)
                                hasStoredToken = appState.passwordService.loadGitHubToken() != nil
                                githubToken = ""
                                statusBanner = "GitHubトークンを更新しました"
                            } catch {
                                statusBanner = error.localizedDescription
                            }
                        }
                        .controlSize(.small)
                        if hasStoredToken {
                            Button("削除") {
                                try? appState.passwordService.deleteGitHubToken()
                                hasStoredToken = false
                                statusBanner = "GitHubトークンを削除しました"
                            }
                            .controlSize(.small)
                        }
                    }

                    Toggle("更新実行時に設定変更パスワードを確認", isOn: Binding(
                        get: { appState.settings.requirePasswordForUpdate },
                        set: { value in
                            var updated = appState.settings
                            updated.requirePasswordForUpdate = value
                            appState.updateSettings(updated)
                        }
                    ))
                    .font(.system(size: 12.5))

                    HStack {
                        Text("現在: v\(AppConfig.currentVersion)")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(SieveTheme.textSecondary)
                        Spacer()
                        Button("今すぐ更新を確認") {
                            Task {
                                await appState.checkForUpdates()
                            }
                        }
                        .controlSize(.small)
                    }
                }

                // 5. Data & App Actions
                sectionCard(title: "データ・終了", icon: "externaldrive") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("利用履歴データを CSV 形式で書き出し")
                                .font(.system(size: 12.5))
                            Text(AppConfig.databaseURL.path)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(SieveTheme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button("CSV書き出し") {
                            appState.exportCSVInteractive()
                        }
                        .controlSize(.small)
                    }

                    Divider()

                    HStack {
                        Text("ローカルブロックサーバー: 127.0.0.1:\(appState.localServer.actualPort)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(SieveTheme.textSecondary)
                        Spacer()
                        Button("Sieve を終了", role: .destructive) {
                            appState.requestQuitApp()
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(24)
        }
        .frame(width: 620, height: 560)
        .background(SieveTheme.railBackground)
        .onAppear {
            githubOwner = appState.settings.githubOwner
            githubRepo = appState.settings.githubRepo
            hasStoredToken = appState.passwordService.loadGitHubToken() != nil
            launchAtLogin = LaunchAtLoginManager.isEnabled
            appState.refreshPermissions()
        }
        .sheet(item: $appState.activePasswordPrompt) { prompt in
            PasswordPromptView(appState: appState, request: prompt)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            SieveMarkView(size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text("Sieve 設定")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(SieveTheme.textPrimary)
                Text("v\(AppConfig.currentVersion) · \(AppConfig.bundleIdentifier)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(SieveTheme.textSecondary)
            }
            Spacer()
        }
    }

    private func sectionCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SieveTheme.accent)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SieveTheme.textPrimary)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(SieveTheme.hairline, lineWidth: 1))
    }

    private func passwordStatusPill(label: String, configured: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: configured ? "checkmark.shield.fill" : "exclamationmark.shield")
                .font(.system(size: 11))
            Text("\(label): \(configured ? "設定済み" : "未設定")")
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(configured ? SieveTheme.success : SieveTheme.warning)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(configured ? SieveTheme.successSoft : SieveTheme.warningSoft))
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        switch LaunchAtLoginManager.setEnabled(enabled) {
        case .success:
            launchAtLogin = enabled
            statusBanner = enabled ? "ログイン時の自動起動を有効にしました" : "ログイン時の自動起動を無効にしました"
        case .failure(let error):
            launchAtLogin = LaunchAtLoginManager.isEnabled
            statusBanner = "自動起動の設定に失敗しました: \(error.localizedDescription)"
        }
    }
}

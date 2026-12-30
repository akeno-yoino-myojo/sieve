import SwiftUI

public struct HelpWindowView: View {
    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    SieveMarkView(size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sieve ヘルプガイド")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(SieveTheme.textPrimary)
                        Text("制限ルール・例外パターン・権限・更新の仕組み")
                            .font(.system(size: 12))
                            .foregroundStyle(SieveTheme.textSecondary)
                    }
                    Spacer()
                }

                // 1. Permissions
                helpCard(title: "1. 初期権限の許可手順", icon: "hand.raised") {
                    stepRow(num: "1", text: "システム設定 → プライバシーとセキュリティ → アクセシビリティ で「Sieve」をオン（Firefox / Zen Browser 等の監視・リダイレクトに必須）。")
                    stepRow(num: "2", text: "システム設定 → プライバシーとセキュリティ → オートメーション で「Sieve」による各ブラウザ操作を許可（Brave / Chrome / Arc / Safari 等）。")
                    HStack(spacing: 8) {
                        Button("アクセシビリティを開く") { AccessibilityBridge.openAccessibilitySettings() }
                            .controlSize(.small)
                        Button("オートメーションを開く") { AccessibilityBridge.openAutomationSettings() }
                            .controlSize(.small)
                    }
                }

                // 2. Rules & Exceptions
                helpCard(title: "2. ルールと例外パターンの書き方", icon: "shield.lefthalf.filled") {
                    Text("判定優先順位")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(SieveTheme.textSecondary)

                    HStack(spacing: 8) {
                        priorityPill(step: "優先 1", title: "例外 (allow)", color: SieveTheme.success, bg: SieveTheme.successSoft)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11))
                            .foregroundStyle(SieveTheme.textSecondary)
                        priorityPill(step: "優先 2", title: "最長の制限 (block)", color: SieveTheme.accent, bg: SieveTheme.accentSoft)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11))
                            .foregroundStyle(SieveTheme.textSecondary)
                        priorityPill(step: "その他", title: "許可", color: SieveTheme.textSecondary, bg: SieveTheme.railBackground)
                    }

                    Divider()

                    exampleRow(
                        title: "Instagram（DMだけ常時許可）",
                        lines: [
                            "制限: instagram.com  →  15m / 日",
                            "例外: instagram.com/direct  →  常に許可・カウント対象外"
                        ],
                        note: "/direct/inbox などは許可され、/directory やホーム・リールは制限対象になります。"
                    )

                    exampleRow(
                        title: "YouTube Shorts のみ常時ブロック",
                        lines: [
                            "制限: youtube.com/shorts  →  0m（常時禁止）"
                        ],
                        note: "通常の横動画（watch?v=...）は制限されません。http/https や www.、クエリ文字列は自動正規化されます。"
                    )
                }

                // 3. Two passwords
                helpCard(title: "3. 2つのパスワードと厳格モード", icon: "key") {
                    bulletRow(title: "一時解除パスワード", detail: "5分 / 15分 / 30分 / 60分 / 本日中 の一時解除に使用します。時間経過で自動的に再ロックされます。")
                    bulletRow(title: "設定変更パスワード", detail: "ルール削除・上限延長・例外追加・パスワード変更・アプリ終了・自動起動OFFに使用します。")
                    bulletRow(title: "厳格モード", detail: "ONにすると、制限を厳しくする操作（追加・時間短縮）はパスワード不要、緩める操作のみ必須になります。")
                    bulletRow(title: "保存方式", detail: "平文は保存しません。ランダムソルト付き PBKDF2-HMAC-SHA256 ハッシュを macOS Keychain に保存します。")
                }

                // 4. Tracking policy & GitHub update
                helpCard(title: "4. 計測ルールと GitHub 自動更新", icon: "arrow.triangle.2.circlepath") {
                    bulletRow(title: "無操作判定なし", detail: "マウスやキーボードの無操作による停止は行いません。Mac のスリープ・ディスプレイオフ・画面ロック中のみ計測を停止します。")
                    bulletRow(title: "ブロック画面", detail: "アプリ内蔵サーバー (127.0.0.1:48912) のブロック画面表示中は、そのルールの消費時間を加算しません。")
                    bulletRow(title: "ワンクリック更新", detail: "起動時と6時間ごとに GitHub Releases を確認します。Private リポジトリは設定画面から PAT を Keychain 保存できます。")
                }

                // 5. Supported browsers
                helpCard(title: "5. 対応ブラウザ一覧", icon: "globe") {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("AppleScript 層（高速・全タブ対応）")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(SieveTheme.accent)
                            ForEach(["Brave Browser", "Google Chrome", "Arc", "Safari", "Microsoft Edge", "Vivaldi", "Opera / Opera GX", "Chromium", "Orion"], id: \.self) { name in
                                Text("・\(name)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(SieveTheme.textPrimary)
                            }
                        }
                        Spacer()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Accessibility 層（AXUIElement）")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(SieveTheme.textSecondary)
                            ForEach(["Firefox", "Firefox Developer Edition", "Zen Browser", "Floorp", "LibreWolf", "Waterfox"], id: \.self) { name in
                                Text("・\(name)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(SieveTheme.textPrimary)
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .frame(width: 680, height: 600)
        .background(SieveTheme.railBackground)
    }

    private func helpCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(SieveTheme.accent)
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(SieveTheme.textPrimary)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(SieveTheme.hairline, lineWidth: 1))
    }

    private func stepRow(num: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(num)
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(SieveTheme.accent)
                .frame(width: 20, height: 20)
                .background(Circle().fill(SieveTheme.accentSoft))
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(SieveTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func priorityPill(step: String, title: String, color: Color, bg: Color) -> some View {
        VStack(spacing: 2) {
            Text(step)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(color.opacity(0.85))
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(bg))
    }

    private func exampleRow(title: String, lines: [String], note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(SieveTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(SieveTheme.railBackground))
            }
            Text(note)
                .font(.system(size: 11))
                .foregroundStyle(SieveTheme.textSecondary)
        }
    }

    private func bulletRow(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(SieveTheme.textPrimary)
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(SieveTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

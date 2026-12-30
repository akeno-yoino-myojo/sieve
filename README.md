# Sieve

macOS（Apple Silicon / macOS 14+）向けの、SNS・特定URL制限＆PC利用時間トラッキングのメニューバー常駐アプリ。

## 構成
- Swift 5.9+ / SwiftUI / AppKit（`MenuBarExtra(.window)`）
- SQLite3 C API / CommonCrypto PBKDF2-HMAC-SHA256 / Security.framework (Keychain) / Network.framework / Accessibility (`AXUIElement`) / `SMAppService`

## テスト・ビルド・リリース

```bash
# 単体テスト
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk swift test

# Release ビルド + /Applications/Sieve.app 配置
./scripts/build.sh

# リリース用 .zip 作成 + GitHub Releases 公開
./scripts/release.sh 1.0.1
```

> Private リポジトリのため、アプリ内のワンクリック更新を使う場合は「設定」画面で GitHub Personal Access Token（対象リポジトリの `Contents: Read` 権限）を Keychain に保存してください。

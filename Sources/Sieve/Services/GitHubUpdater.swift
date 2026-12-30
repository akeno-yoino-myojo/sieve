import Foundation
import AppKit

public struct GitHubReleaseAsset: Decodable, Equatable {
    public let name: String
    public let url: String
    public let browserDownloadUrl: String

    enum CodingKeys: String, CodingKey {
        case name
        case url
        case browserDownloadUrl = "browser_download_url"
    }
}

public struct GitHubReleaseInfo: Decodable, Equatable {
    public let tagName: String
    public let name: String?
    public let body: String?
    public let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case assets
    }

    public var cleanVersion: String {
        tagName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
    }

    public var zipAsset: GitHubReleaseAsset? {
        assets.first { $0.name.lowercased().hasSuffix(".zip") }
    }
}

public enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(version: String)
    case updateAvailable(GitHubReleaseInfo)
    case downloading(progress: Double)
    case installing
    case error(String)
}

public final class GitHubUpdater {
    private let session: URLSession
    private var periodicTimer: Timer?

    public init(session: URLSession = .shared) {
        self.session = session
    }

    deinit {
        stopPeriodicCheck()
    }

    public func startPeriodicCheck(interval: TimeInterval = 6 * 60 * 60, handler: @escaping () -> Void) {
        stopPeriodicCheck()
        periodicTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            handler()
        }
    }

    public func stopPeriodicCheck() {
        periodicTimer?.invalidate()
        periodicTimer = nil
    }

    public func checkLatestRelease(
        owner: String,
        repo: String,
        token: String?
    ) async -> UpdateStatus {
        let cleanOwner = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRepo = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOwner.isEmpty, !cleanRepo.isEmpty,
              let url = URL(string: "https://api.github.com/repos/\(cleanOwner)/\(cleanRepo)/releases/latest") else {
            return .error("リポジトリ設定が不正です")
        }

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Sieve/\(AppConfig.currentVersion)", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .error("応答を確認できませんでした")
            }
            if http.statusCode == 404 {
                return .error("リリースが見つかりません (404)")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return .error("GitHub認証エラー (\(http.statusCode))")
            }
            guard (200..<300).contains(http.statusCode) else {
                return .error("確認失敗 (\(http.statusCode))")
            }

            let release = try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
            if Self.isNewerVersion(release.cleanVersion, than: AppConfig.currentVersion) {
                return .updateAvailable(release)
            } else {
                return .upToDate(version: AppConfig.currentVersion)
            }
        } catch {
            return .error("オフラインまたは接続失敗")
        }
    }

    public func downloadAndInstall(
        release: GitHubReleaseInfo,
        token: String?,
        progressHandler: @escaping (UpdateStatus) -> Void
    ) async {
        guard let asset = release.zipAsset else {
            progressHandler(.error(".zip アセットが見つかりません"))
            return
        }

        let downloadURLString = (token?.isEmpty == false) ? asset.url : asset.browserDownloadUrl
        guard let downloadURL = URL(string: downloadURLString) else {
            progressHandler(.error("ダウンロードURLが不正です"))
            return
        }

        progressHandler(.downloading(progress: 0.1))

        var request = URLRequest(url: downloadURL, timeoutInterval: 120)
        request.setValue("Sieve/\(AppConfig.currentVersion)", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        }

        do {
            let (tempZipURL, response) = try await session.download(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                progressHandler(.error("ダウンロードに失敗しました"))
                return
            }

            progressHandler(.downloading(progress: 0.7))

            let fm = FileManager.default
            let workDir = fm.temporaryDirectory.appendingPathComponent("sieve-update-\(UUID().uuidString)", isDirectory: true)
            let zipPath = workDir.appendingPathComponent(asset.name)
            let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)

            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try fm.moveItem(at: tempZipURL, to: zipPath)

            // Extract using ditto to preserve macOS bundle attributes & symlinks
            let unzipProcess = Process()
            unzipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzipProcess.arguments = ["-xk", zipPath.path, extractDir.path]
            try unzipProcess.run()
            unzipProcess.waitUntilExit()
            guard unzipProcess.terminationStatus == 0 else {
                progressHandler(.error("アーカイブの展開に失敗しました"))
                return
            }

            // Locate & validate .app bundle
            let extractedItems = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
            guard let newAppURL = extractedItems.first(where: { $0.pathExtension == "app" }),
                  fm.fileExists(atPath: newAppURL.appendingPathComponent("Contents/Info.plist").path),
                  fm.fileExists(atPath: newAppURL.appendingPathComponent("Contents/MacOS/\(AppConfig.appName)").path) else {
                progressHandler(.error("無効な .app バンドルです"))
                return
            }

            let targetAppURL = Bundle.main.bundleURL.pathExtension == "app"
                ? Bundle.main.bundleURL
                : URL(fileURLWithPath: "/Applications/\(AppConfig.appName).app")

            progressHandler(.installing)

            let scriptURL = workDir.appendingPathComponent("apply_update.sh")
            let backupAppURL = workDir.appendingPathComponent("backup-\(AppConfig.appName).app")
            let pid = ProcessInfo.processInfo.processIdentifier

            let script = """
            #!/bin/bash
            set -u
            OLD_PID="$1"
            NEW_APP="$2"
            TARGET_APP="$3"
            BACKUP_APP="$4"
            WORK_DIR="$5"

            # Wait up to 15s for the current process to exit
            for _ in $(seq 1 30); do
              if ! kill -0 "$OLD_PID" 2>/dev/null; then
                break
              fi
              sleep 0.5
            done

            if [ -e "$TARGET_APP" ]; then
              mv "$TARGET_APP" "$BACKUP_APP" || exit 1
            fi

            if mv "$NEW_APP" "$TARGET_APP"; then
              xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
              open "$TARGET_APP"
              rm -rf "$WORK_DIR"
              exit 0
            else
              # Rollback on failure
              if [ -e "$BACKUP_APP" ]; then
                mv "$BACKUP_APP" "$TARGET_APP"
              fi
              open "$TARGET_APP" 2>/dev/null || true
              exit 1
            fi
            """

            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let installer = Process()
            installer.executableURL = URL(fileURLWithPath: "/bin/bash")
            installer.arguments = [
                scriptURL.path,
                "\(pid)",
                newAppURL.path,
                targetAppURL.path,
                backupAppURL.path,
                workDir.path
            ]
            installer.standardOutput = FileHandle.nullDevice
            installer.standardError = FileHandle.nullDevice
            try installer.run()

            await MainActor.run {
                NSApplication.shared.terminate(nil)
            }
        } catch {
            progressHandler(.error("更新処理に失敗しました"))
        }
    }

    public static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let lhs = parseVersion(candidate)
        let rhs = parseVersion(current)
        let count = max(lhs.count, rhs.count)
        for idx in 0..<count {
            let l = idx < lhs.count ? lhs[idx] : 0
            let r = idx < rhs.count ? rhs[idx] : 0
            if l != r { return l > r }
        }
        return false
    }

    private static func parseVersion(_ raw: String) -> [Int] {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
            .split(separator: "-").first.map(String.init) ?? raw
        return cleaned.split(separator: ".").map { Int($0) ?? 0 }
    }
}

import Foundation

public enum AppConfig {
    public static let appName = "Sieve"
    public static let bundleIdentifier = "io.github.akeno-yoino-myojo.sieve"
    public static let fallbackVersion = "1.0.2"

    public static var currentVersion: String {
        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return version
        }
        return fallbackVersion
    }

    public static let defaultGitHubOwner = "akeno-yoino-myojo"
    public static let defaultGitHubRepo = "sieve"

    public static let defaultLocalServerPort: UInt16 = 48912
    public static let keychainService = "io.github.akeno-yoino-myojo.sieve"
    public static let signingIdentityName = "Sieve Local Dev"

    public static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(appName, isDirectory: true)
    }

    public static var databaseURL: URL {
        appSupportDirectory.appendingPathComponent("sieve.sqlite")
    }

    public static func ensureAppSupportDirectoryExists() throws {
        try FileManager.default.createDirectory(
            at: appSupportDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )
    }
}

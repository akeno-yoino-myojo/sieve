import Foundation

public struct AppSettings: Codable, Equatable {
    public var dailyResetHour: Int
    public var strictMode: Bool
    public var scanAllTabs: Bool
    public var showUnlockMinutesInMenuBar: Bool
    public var requirePasswordForUpdate: Bool
    public var githubOwner: String
    public var githubRepo: String
    public var hasCompletedOnboarding: Bool

    public init(
        dailyResetHour: Int = 4,
        strictMode: Bool = false,
        scanAllTabs: Bool = false,
        showUnlockMinutesInMenuBar: Bool = true,
        requirePasswordForUpdate: Bool = true,
        githubOwner: String = AppConfig.defaultGitHubOwner,
        githubRepo: String = AppConfig.defaultGitHubRepo,
        hasCompletedOnboarding: Bool = false
    ) {
        self.dailyResetHour = min(6, max(0, dailyResetHour))
        self.strictMode = strictMode
        self.scanAllTabs = scanAllTabs
        self.showUnlockMinutesInMenuBar = showUnlockMinutesInMenuBar
        self.requirePasswordForUpdate = requirePasswordForUpdate
        self.githubOwner = githubOwner
        self.githubRepo = githubRepo
        self.hasCompletedOnboarding = hasCompletedOnboarding
    }

    public mutating func clamp() {
        dailyResetHour = min(6, max(0, dailyResetHour))
        githubOwner = githubOwner.trimmingCharacters(in: .whitespacesAndNewlines)
        githubRepo = githubRepo.trimmingCharacters(in: .whitespacesAndNewlines)
        if githubOwner.isEmpty { githubOwner = AppConfig.defaultGitHubOwner }
        if githubRepo.isEmpty { githubRepo = AppConfig.defaultGitHubRepo }
    }
}

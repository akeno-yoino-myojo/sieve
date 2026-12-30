import Foundation
import Testing
@testable import Sieve

@Suite("Database and Password Service Tests")
struct DatabaseAndPasswordTests {
    @Test("SQLite persists rules, usage totals, buckets, overrides, and exports CSV")
    func sqlitePersistence() throws {
        let db = try DatabaseManager(path: ":memory:")
        let rule = BlockRule(name: "Instagram", pattern: "instagram.com", limitMode: .daily, limitMinutes: 15)
        try db.upsertRule(rule)

        let rules = db.fetchRules()
        #expect(rules.count == 1)
        #expect(rules.first?.name == "Instagram")

        let day = "2026-05-10"
        db.incrementDailyTotal(dayKey: day, seconds: 120)
        db.incrementAppUsage(dayKey: day, bundleId: "com.brave.Browser", appName: "Brave Browser", seconds: 90)
        db.incrementSiteUsage(dayKey: day, siteKey: "instagram.com", displayName: "Instagram", seconds: 45)
        db.incrementRuleUsage(dayKey: day, ruleId: rule.id, minuteEpoch: 1000, seconds: 30)
        db.incrementRuleUsage(dayKey: day, ruleId: rule.id, minuteEpoch: 1000, seconds: 15)

        #expect(db.fetchDailyTotal(dayKey: day) == 120)
        #expect(db.fetchAppUsage(dayKey: day).first?.seconds == 90)
        #expect(db.fetchSiteUsage(dayKey: day).first?.seconds == 45)
        #expect(db.fetchRuleDailySeconds(dayKey: day, ruleId: rule.id) == 45)

        let buckets = db.fetchRuleMinuteBuckets(ruleId: rule.id, fromMinuteEpoch: 990, toMinuteEpoch: 1010)
        #expect(buckets.count == 1)
        #expect(buckets.first?.seconds == 45)

        let override = TemporaryOverride(ruleId: rule.id, expiresAt: Date().addingTimeInterval(300))
        try db.saveOverride(override)
        #expect(db.fetchActiveOverrides().count == 1)

        let csv = db.exportCSV()
        #expect(csv.contains("pc_total,2026-05-10,pc"))
        #expect(csv.contains("app,2026-05-10,com.brave.Browser"))
        #expect(csv.contains("site,2026-05-10,instagram.com"))

        // Settings persistence
        var settings = AppSettings()
        settings.dailyResetHour = 3
        settings.strictMode = true
        try db.saveSettings(settings)
        let loaded = db.loadSettings()
        #expect(loaded.dailyResetHour == 3)
        #expect(loaded.strictMode == true)
    }

    @Test("PasswordService hashes with PBKDF2 and applies strict mode rules")
    func passwordServiceAndStrictMode() throws {
        let store = InMemorySecretStore()
        let service = PasswordService(store: store)

        #expect(!service.hasBothPasswords)
        try service.setPassword("unlock-secret", for: .unlock)
        try service.setPassword("settings-secret", for: .settings)
        #expect(service.hasBothPasswords)

        #expect(service.verify("unlock-secret", for: .unlock))
        #expect(!service.verify("settings-secret", for: .unlock))
        #expect(service.verify("settings-secret", for: .settings))
        #expect(!service.verify("wrong", for: .settings))

        // Confirm raw password is never stored in secret store
        if let rawData = try store.load(forKey: PasswordKind.unlock.rawValue),
           let rawText = String(data: rawData, encoding: .utf8) {
            #expect(!rawText.contains("unlock-secret"))
            #expect(rawText.contains("PBKDF2-HMAC-SHA256"))
        } else {
            Issue.record("Expected stored hash record")
        }

        // Strict mode ON: tightening ops require NO password, loosening ops DO
        #expect(!service.requiresSettingsPassword(for: .addBlockRule, strictMode: true))
        #expect(!service.requiresSettingsPassword(for: .tightenBlockRule, strictMode: true))
        #expect(service.requiresSettingsPassword(for: .deleteRule, strictMode: true))
        #expect(service.requiresSettingsPassword(for: .loosenBlockRule, strictMode: true))
        #expect(service.requiresSettingsPassword(for: .quitApp, strictMode: true))

        // Strict mode OFF: both require password
        #expect(service.requiresSettingsPassword(for: .addBlockRule, strictMode: false))
        #expect(service.requiresSettingsPassword(for: .deleteRule, strictMode: false))

        // GitHub PAT storage
        try service.saveGitHubToken("ghp_example123")
        #expect(service.loadGitHubToken() == "ghp_example123")
        try service.deleteGitHubToken()
        #expect(service.loadGitHubToken() == nil)
    }
}

import Foundation
import AppKit
import Observation

@MainActor
@Observable
public final class AppState {
    public let database: DatabaseManager
    public let passwordService: PasswordService
    public let localServer: LocalBlockServer
    public let appleScriptBridge = AppleScriptBridge()
    public let accessibilityBridge = AccessibilityBridge()
    public let updater = GitHubUpdater()

    public private(set) var browserMonitor: BrowserMonitor!
    public private(set) var activityTracker: ActivityTracker!

    // Observable UI state
    public var rules: [BlockRule] = []
    public var settings: AppSettings = AppSettings()
    public var activeOverrides: [TemporaryOverride] = []

    public var todayTotalSeconds: Int = 0
    public var todayApps: [AppUsageRecord] = []
    public var todaySites: [SiteUsageRecord] = []
    public var ruleDailySeconds: [UUID: Int] = [:]
    public var recentMinuteBuckets: [UUID: [RuleMinuteBucket]] = [:]

    public var historyDays: [HistoryDaySummary] = []
    public var selectedHistoryDayKey: String = ""
    public var selectedHistoryApps: [AppUsageRecord] = []
    public var selectedHistorySites: [SiteUsageRecord] = []
    public var historyRangeDays: Int = 7

    public var updateStatus: UpdateStatus = .upToDate(version: AppConfig.currentVersion)
    public var isAccessibilityTrusted: Bool = AccessibilityBridge.isTrusted()
    public var lastAutomationDeniedBundleId: String?
    public var lastErrorMessage: String?
    public var hasStartedServices = false

    // Password prompt routing
    public var activePasswordPrompt: PasswordPromptRequest?
    public var activeUnlockTarget: UnlockSheetTarget?

    private var uiRefreshCounter = 0

    public init() {
        do {
            try AppConfig.ensureAppSupportDirectoryExists()
            self.database = try DatabaseManager(url: AppConfig.databaseURL)
        } catch {
            // In-memory fallback prevents crash if disk is unavailable
            self.database = try! DatabaseManager(path: ":memory:")
            self.lastErrorMessage = "データベースの初期化に失敗しました"
        }

        self.passwordService = PasswordService(store: KeychainManager.shared)
        self.localServer = LocalBlockServer(preferredPort: AppConfig.defaultLocalServerPort)

        self.settings = database.loadSettings()
        self.rules = database.fetchRules()
        self.activeOverrides = database.fetchActiveOverrides()

        configureServices()
        refreshDashboard()
        refreshHistory(rangeDays: 7)
    }

    private func configureServices() {
        localServer.contextProvider = { [weak self] ruleId, blockedURL in
            guard let self else {
                return BlockPageContext(
                    ruleId: ruleId,
                    ruleName: "アクセス制限",
                    rulePattern: "—",
                    blockedURL: blockedURL,
                    reasonText: "制限中",
                    nextAvailableText: "—"
                )
            }
            return self.makeBlockPageContext(ruleId: ruleId, blockedURL: blockedURL)
        }

        localServer.unlockHandler = { [weak self] request in
            guard let self else {
                return .badRequest(message: "内部エラー")
            }
            return self.processWebUnlockRequest(request)
        }

        let db = self.database
        self.browserMonitor = BrowserMonitor(
            database: db,
            appleScriptBridge: appleScriptBridge,
            accessibilityBridge: accessibilityBridge,
            localServer: localServer,
            rulesProvider: { db.fetchRules() },
            settingsProvider: { db.loadSettings() },
            isTrackingActiveProvider: { [weak self] in
                self?.activityTracker?.isTrackingActive ?? true
            },
            onBlockTriggered: { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.lastAutomationDeniedBundleId = self?.browserMonitor.lastAutomationDeniedBundleId
                    self?.refreshDashboard()
                }
            }
        )

        self.activityTracker = ActivityTracker(
            database: db,
            rulesProvider: { db.fetchRules() },
            resetHourProvider: { db.loadSettings().dailyResetHour },
            browserSnapshotProvider: { [weak self] in
                self?.browserMonitor?.currentSnapshot()
            },
            onTickCompleted: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.uiRefreshCounter += 1
                    self.refreshDashboard()
                    if self.uiRefreshCounter % 15 == 0 {
                        self.isAccessibilityTrusted = AccessibilityBridge.isTrusted()
                        self.lastAutomationDeniedBundleId = self.browserMonitor.lastAutomationDeniedBundleId
                    }
                }
            }
        )
    }

    public func startServicesIfNeeded() {
        guard !hasStartedServices else { return }
        hasStartedServices = true

        localServer.start()
        activityTracker.start()
        browserMonitor.start()

        Task {
            await checkForUpdates()
        }
        updater.startPeriodicCheck { [weak self] in
            Task { @MainActor [weak self] in
                await self?.checkForUpdates()
            }
        }
    }

    // MARK: - Data Refresh

    public func refreshDashboard() {
        let now = Date()
        let resetHour = settings.dailyResetHour
        let dayKey = RuleEngine.dayKey(for: now, resetHour: resetHour)
        let currentMin = RuleEngine.minuteEpoch(for: now)

        todayTotalSeconds = database.fetchDailyTotal(dayKey: dayKey)
        todayApps = database.fetchAppUsage(dayKey: dayKey, limit: 30)
        todaySites = database.fetchSiteUsage(dayKey: dayKey, limit: 30)
        ruleDailySeconds = database.fetchAllRuleDailySeconds(dayKey: dayKey)
        recentMinuteBuckets = database.fetchRecentMinuteBucketsGrouped(
            fromMinuteEpoch: currentMin - 65,
            toMinuteEpoch: currentMin
        )
        activeOverrides = database.fetchActiveOverrides(now: now)
    }

    public func refreshHistory(rangeDays: Int? = nil) {
        let days = rangeDays ?? historyRangeDays
        historyRangeDays = days
        let dayKeys = RuleEngine.recentDayKeys(count: days, endingAt: Date(), resetHour: settings.dailyResetHour)
        let totalsMap = database.fetchDailyTotals(dayKeys: dayKeys)

        historyDays = dayKeys.compactMap { key in
            guard let date = RuleEngine.dateFromDayKey(key) else { return nil }
            return HistoryDaySummary(dayKey: key, date: date, totalSeconds: totalsMap[key] ?? 0)
        }

        if selectedHistoryDayKey.isEmpty || !dayKeys.contains(selectedHistoryDayKey) {
            selectedHistoryDayKey = dayKeys.last ?? RuleEngine.dayKey(for: Date(), resetHour: settings.dailyResetHour)
        }
        loadHistoryDetails(for: selectedHistoryDayKey)
    }

    public func loadHistoryDetails(for dayKey: String) {
        selectedHistoryDayKey = dayKey
        selectedHistoryApps = database.fetchAppUsage(dayKey: dayKey, limit: 20)
        selectedHistorySites = database.fetchSiteUsage(dayKey: dayKey, limit: 20)
    }

    // MARK: - Rule Evaluation Helpers

    public func evaluation(for rule: BlockRule, now: Date = Date()) -> RuleEvaluation {
        let dailyUsed = ruleDailySeconds[rule.id] ?? 0
        let buckets = recentMinuteBuckets[rule.id] ?? []
        return RuleEngine.evaluate(
            rule: rule,
            now: now,
            dailyUsedSeconds: dailyUsed,
            recentMinuteBuckets: buckets,
            activeOverrides: activeOverrides,
            resetHour: settings.dailyResetHour
        )
    }

    public var activeBlockRules: [BlockRule] {
        rules.filter { $0.isEnabled && $0.action == .block }
    }

    public var primaryActiveOverride: TemporaryOverride? {
        let now = Date()
        return activeOverrides.filter { $0.isActive(at: now) }.max { $0.expiresAt < $1.expiresAt }
    }

    public var remainingUnlockMinutes: Int? {
        guard let override = primaryActiveOverride else { return nil }
        let secs = override.expiresAt.timeIntervalSince(Date())
        guard secs > 0 else { return nil }
        return max(1, Int(ceil(secs / 60.0)))
    }

    // MARK: - Block Page & Unlock

    private func makeBlockPageContext(ruleId: UUID?, blockedURL: String) -> BlockPageContext {
        let allRules = database.fetchRules()
        let rule = ruleId.flatMap { id in allRules.first(where: { $0.id == id }) }
        guard let rule else {
            return BlockPageContext(
                ruleId: ruleId,
                ruleName: "アクセス制限",
                rulePattern: "—",
                blockedURL: blockedURL,
                reasonText: "制限中",
                nextAvailableText: "—"
            )
        }

        let now = Date()
        let resetHour = database.loadSettings().dailyResetHour
        let dayKey = RuleEngine.dayKey(for: now, resetHour: resetHour)
        let currentMin = RuleEngine.minuteEpoch(for: now)
        let dailyUsed = database.fetchRuleDailySeconds(dayKey: dayKey, ruleId: rule.id)
        let buckets = database.fetchRuleMinuteBuckets(ruleId: rule.id, fromMinuteEpoch: currentMin - 65, toMinuteEpoch: currentMin)
        let overrides = database.fetchActiveOverrides(now: now)

        let eval = RuleEngine.evaluate(
            rule: rule,
            now: now,
            dailyUsedSeconds: dailyUsed,
            recentMinuteBuckets: buckets,
            activeOverrides: overrides,
            resetHour: resetHour
        )

        let reasonText: String
        let nextAvailableText: String
        switch eval {
        case .blocked(let reason, let nextAt, _, _):
            reasonText = reason.displayName
            if let nextAt {
                nextAvailableText = SieveTheme.formatTimeHHMM(nextAt)
            } else {
                nextAvailableText = "常時制限"
            }
        case .unlocked(let expiresAt, _, _, _):
            reasonText = "一時解除中"
            nextAvailableText = "\(SieveTheme.formatTimeHHMM(expiresAt)) まで"
        case .allowed:
            reasonText = "許可"
            nextAvailableText = "今すぐ利用可"
        }

        return BlockPageContext(
            ruleId: rule.id,
            ruleName: rule.name,
            rulePattern: rule.pattern,
            blockedURL: blockedURL,
            reasonText: reasonText,
            nextAvailableText: nextAvailableText
        )
    }

    private func processWebUnlockRequest(_ request: UnlockAPIRequest) -> UnlockAPIResult {
        guard passwordService.hasPassword(for: .unlock) else {
            return .forbidden(message: "一時解除パスワードが未設定です")
        }
        guard passwordService.verify(request.password, for: .unlock) else {
            return .unauthorized(message: "パスワードが正しくありません")
        }
        guard let duration = UnlockDuration.from(apiValue: request.duration) else {
            return .badRequest(message: "解除時間が不正です")
        }

        let isGlobal = (request.scope?.lowercased() == "all")
        let ruleId: UUID? = isGlobal ? nil : request.ruleId.flatMap { UUID(uuidString: $0) }
        let resetHour = database.loadSettings().dailyResetHour
        let expiresAt = duration.expirationDate(from: Date(), resetHour: resetHour)
        let override = TemporaryOverride(ruleId: ruleId, expiresAt: expiresAt)

        do {
            try database.saveOverride(override)
            Task { @MainActor [weak self] in
                self?.refreshDashboard()
            }
        } catch {
            return .badRequest(message: "解除状態の保存に失敗しました")
        }

        let target = request.url ?? "about:blank"
        if let parsed = URL(string: target), let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return .success(redirectURL: target)
        }
        return .success(redirectURL: "about:blank")
    }

    public func grantTemporaryUnlock(ruleId: UUID?, duration: UnlockDuration) {
        let expiresAt = duration.expirationDate(from: Date(), resetHour: settings.dailyResetHour)
        let override = TemporaryOverride(ruleId: ruleId, expiresAt: expiresAt)
        try? database.saveOverride(override)
        refreshDashboard()
    }

    public func revokeOverride(id: UUID) {
        database.deleteOverride(id: id)
        refreshDashboard()
    }

    // MARK: - Password Gating

    public func performProtected(
        operation: SettingsOperation,
        title: String,
        action: @escaping () -> Void
    ) {
        if passwordService.requiresSettingsPassword(for: operation, strictMode: settings.strictMode) {
            activePasswordPrompt = PasswordPromptRequest(
                kind: .settings,
                title: title,
                onSuccess: action
            )
        } else {
            action()
        }
    }

    // MARK: - Rule Mutations

    public func saveRule(_ rule: BlockRule) {
        var updated = rule
        updated.updatedAt = Date()
        do {
            try database.upsertRule(updated)
            rules = database.fetchRules()
            refreshDashboard()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func deleteRule(id: UUID) {
        do {
            try database.deleteRule(id: id)
            rules = database.fetchRules()
            refreshDashboard()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func addPreset(_ preset: RulePreset) {
        let existingPatterns = Set(rules.map { $0.pattern.lowercased() + "|" + $0.action.rawValue })
        for rule in preset.rules {
            let key = rule.pattern.lowercased() + "|" + rule.action.rawValue
            if !existingPatterns.contains(key) {
                var copy = rule
                copy.id = UUID()
                copy.createdAt = Date()
                copy.updatedAt = Date()
                try? database.upsertRule(copy)
            }
        }
        rules = database.fetchRules()
        refreshDashboard()
    }

    public func requestToggleRule(_ rule: BlockRule, enabled: Bool) {
        if rule.action == .allow {
            performProtected(operation: .editAllowRule, title: "例外ルールの変更") { [weak self] in
                var updated = rule
                updated.isEnabled = enabled
                self?.saveRule(updated)
            }
            return
        }
        let op: SettingsOperation = enabled ? .enableBlockRule : .disableBlockRule
        let title = enabled ? "ルールを有効化" : "ルールを無効化"
        performProtected(operation: op, title: title) { [weak self] in
            var updated = rule
            updated.isEnabled = enabled
            self?.saveRule(updated)
        }
    }

    // MARK: - Settings Mutations

    public func updateSettings(_ newSettings: AppSettings) {
        var clamped = newSettings
        clamped.clamp()
        do {
            try database.saveSettings(clamped)
            settings = clamped
            refreshDashboard()
            refreshHistory()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func refreshPermissions() {
        isAccessibilityTrusted = AccessibilityBridge.isTrusted()
    }

    public func exportCSVInteractive() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "sieve-usage-\(RuleEngine.dayKey(for: Date(), resetHour: settings.dailyResetHour)).csv"
        if panel.runModal() == .OK, let url = panel.url {
            let csv = database.exportCSV()
            try? csv.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    public func requestQuitApp() {
        performProtected(operation: .quitApp, title: "Sieve を終了") {
            NSApplication.shared.terminate(nil)
        }
    }

    // MARK: - GitHub Auto-Update

    public func checkForUpdates() async {
        updateStatus = .checking
        let token = passwordService.loadGitHubToken()
        let result = await updater.checkLatestRelease(
            owner: settings.githubOwner,
            repo: settings.githubRepo,
            token: token
        )
        updateStatus = result
    }

    public func requestInstallUpdate(_ release: GitHubReleaseInfo) {
        let runInstall = { [weak self] in
            guard let self else { return }
            let token = self.passwordService.loadGitHubToken()
            Task { [weak self] in
                guard let self else { return }
                await self.updater.downloadAndInstall(release: release, token: token) { status in
                    Task { @MainActor [weak self] in
                        self?.updateStatus = status
                    }
                }
            }
        }

        if settings.requirePasswordForUpdate {
            performProtected(operation: .updateApp, title: "v\(release.cleanVersion) へ更新", action: runInstall)
        } else {
            runInstall()
        }
    }
}

public struct PasswordPromptRequest: Identifiable {
    public let id = UUID()
    public let kind: PasswordKind
    public let title: String
    public let onSuccess: () -> Void
}

public struct UnlockSheetTarget: Identifiable {
    public let id = UUID()
    public let rule: BlockRule?
}

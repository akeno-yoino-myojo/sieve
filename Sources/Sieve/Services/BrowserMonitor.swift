import Foundation
import AppKit

public final class BrowserMonitor {
    private let database: DatabaseManager
    private let appleScriptBridge: AppleScriptBridge
    private let accessibilityBridge: AccessibilityBridge
    private let localServer: LocalBlockServer

    private let rulesProvider: () -> [BlockRule]
    private let settingsProvider: () -> AppSettings
    private let isTrackingActiveProvider: () -> Bool
    private let onBlockTriggered: ((BlockRule, String) -> Void)?

    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "io.github.akeno-yoino-myojo.sieve.browsermonitor", qos: .userInitiated)
    private var workspaceObserver: NSObjectProtocol?

    private let snapshotLock = NSLock()
    private var latestSnapshot: BrowserActivitySnapshot?
    private var lastRedirectByPID: [pid_t: Date] = [:]
    private var pollCount = 0

    public private(set) var isRunning = false
    public private(set) var lastAutomationDeniedBundleId: String?

    public init(
        database: DatabaseManager,
        appleScriptBridge: AppleScriptBridge = AppleScriptBridge(),
        accessibilityBridge: AccessibilityBridge = AccessibilityBridge(),
        localServer: LocalBlockServer,
        rulesProvider: @escaping () -> [BlockRule],
        settingsProvider: @escaping () -> AppSettings,
        isTrackingActiveProvider: @escaping () -> Bool,
        onBlockTriggered: ((BlockRule, String) -> Void)? = nil
    ) {
        self.database = database
        self.appleScriptBridge = appleScriptBridge
        self.accessibilityBridge = accessibilityBridge
        self.localServer = localServer
        self.rulesProvider = rulesProvider
        self.settingsProvider = settingsProvider
        self.isTrackingActiveProvider = isTrackingActiveProvider
        self.onBlockTriggered = onBlockTriggered
    }

    deinit {
        stop()
    }

    public func currentSnapshot() -> BrowserActivitySnapshot? {
        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        return latestSnapshot
    }

    private func setSnapshot(_ snapshot: BrowserActivitySnapshot?) {
        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        latestSnapshot = snapshot
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.queue.async {
                self?.pollActiveBrowser()
            }
        }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.45, repeating: 0.45, leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in
            self?.pollTick()
        }
        self.timer = timer
        timer.resume()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.cancel()
        timer = nil
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceObserver = nil
        }
    }

    private func pollTick() {
        guard isTrackingActiveProvider() else { return }
        pollActiveBrowser()

        pollCount += 1
        // When scanAllTabs is enabled, sweep background tabs every ~2.25s (every 5th tick)
        if settingsProvider().scanAllTabs && pollCount % 5 == 0 {
            scanAllBrowserTabs()
        }
    }

    private func pollActiveBrowser() {
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              let bundleId = frontApp.bundleIdentifier,
              let browser = SupportedBrowser.browser(for: bundleId) else {
            setSnapshot(nil)
            return
        }

        let pid = frontApp.processIdentifier
        let rawURL: String?

        if browser.engine == .accessibilityOnly {
            rawURL = accessibilityBridge.readActiveURL(pid: pid)
        } else {
            switch appleScriptBridge.fetchActiveTabURL(bundleId: bundleId) {
            case .url(let url):
                rawURL = url
                lastAutomationDeniedBundleId = nil
            case .permissionDenied:
                lastAutomationDeniedBundleId = bundleId
                rawURL = nil
            case .noWindow, .unsupported, .error:
                rawURL = nil
            }
        }

        guard let urlString = rawURL, !urlString.isEmpty else {
            setSnapshot(nil)
            return
        }

        if localServer.isBlockServerURL(urlString) {
            setSnapshot(BrowserActivitySnapshot(bundleId: bundleId, rawURL: urlString, isBlockPage: true))
            return
        }

        setSnapshot(BrowserActivitySnapshot(bundleId: bundleId, rawURL: urlString, isBlockPage: false))

        guard let blockedRule = evaluateShouldBlock(urlString: urlString) else {
            return
        }

        // Prevent rapid key-event storms on AX browsers while page is navigating
        let now = Date()
        if let lastRedirect = lastRedirectByPID[pid], now.timeIntervalSince(lastRedirect) < (browser.engine == .accessibilityOnly ? 1.5 : 0.6) {
            return
        }
        lastRedirectByPID[pid] = now

        let blockURL = localServer.blockURL(ruleId: blockedRule.id, originalURL: urlString)
        if browser.engine == .accessibilityOnly {
            accessibilityBridge.redirectOrCloseTab(pid: pid, blockURL: blockURL)
        } else {
            appleScriptBridge.redirectActiveTab(bundleId: bundleId, to: blockURL)
        }

        setSnapshot(BrowserActivitySnapshot(bundleId: bundleId, rawURL: blockURL, isBlockPage: true))
        onBlockTriggered?(blockedRule, urlString)
    }

    private func scanAllBrowserTabs() {
        let runningApps = NSWorkspace.shared.runningApplications
        for app in runningApps {
            guard let bundleId = app.bundleIdentifier,
                  let browser = SupportedBrowser.browser(for: bundleId),
                  browser.engine != .accessibilityOnly else {
                continue
            }
            let tabs = appleScriptBridge.fetchAllTabURLs(bundleId: bundleId)
            for tab in tabs {
                if localServer.isBlockServerURL(tab.url) { continue }
                if let blockedRule = evaluateShouldBlock(urlString: tab.url) {
                    let blockURL = localServer.blockURL(ruleId: blockedRule.id, originalURL: tab.url)
                    appleScriptBridge.redirectTab(
                        bundleId: bundleId,
                        windowIndex: tab.windowIndex,
                        tabIndex: tab.tabIndex,
                        to: blockURL
                    )
                    onBlockTriggered?(blockedRule, tab.url)
                }
            }
        }
    }

    private func evaluateShouldBlock(urlString: String) -> BlockRule? {
        let rules = rulesProvider()
        guard case .blockedCandidate(let rule) = RuleEngine.matchRule(for: urlString, rules: rules) else {
            return nil
        }

        let now = Date()
        let resetHour = settingsProvider().dailyResetHour
        let dayKey = RuleEngine.dayKey(for: now, resetHour: resetHour)
        let currentMin = RuleEngine.minuteEpoch(for: now)

        let dailyUsed = database.fetchRuleDailySeconds(dayKey: dayKey, ruleId: rule.id)
        let buckets = database.fetchRuleMinuteBuckets(
            ruleId: rule.id,
            fromMinuteEpoch: currentMin - 65,
            toMinuteEpoch: currentMin
        )
        let overrides = database.fetchActiveOverrides(now: now)

        let evaluation = RuleEngine.evaluate(
            rule: rule,
            now: now,
            dailyUsedSeconds: dailyUsed,
            recentMinuteBuckets: buckets,
            activeOverrides: overrides,
            resetHour: resetHour
        )
        return evaluation.isBlocked ? rule : nil
    }
}

import Foundation
import AppKit

public struct BrowserActivitySnapshot: Equatable {
    public let bundleId: String
    public let rawURL: String
    public let isBlockPage: Bool
    public let updatedAt: Date

    public init(bundleId: String, rawURL: String, isBlockPage: Bool, updatedAt: Date = Date()) {
        self.bundleId = bundleId
        self.rawURL = rawURL
        self.isBlockPage = isBlockPage
        self.updatedAt = updatedAt
    }
}

/// Tracks PC / App / Site usage strictly while the Mac is awake, display is on, and screen is unlocked.
/// Intentionally does NOT implement any mouse/keyboard/audio/assertion idle detection.
public final class ActivityTracker {
    private let database: DatabaseManager
    private let rulesProvider: () -> [BlockRule]
    private let resetHourProvider: () -> Int
    private let browserSnapshotProvider: () -> BrowserActivitySnapshot?
    private let onTickCompleted: (() -> Void)?

    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "io.github.akeno-yoino-myojo.sieve.activitytracker", qos: .utility)

    private var isSleeping = false
    private var isDisplayAsleep = false
    private var isScreenLocked = false
    private var tickCount = 0

    private var observers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    public private(set) var isRunning = false

    public var isTrackingActive: Bool {
        !isSleeping && !isDisplayAsleep && !isScreenLocked
    }

    public init(
        database: DatabaseManager,
        rulesProvider: @escaping () -> [BlockRule],
        resetHourProvider: @escaping () -> Int,
        browserSnapshotProvider: @escaping () -> BrowserActivitySnapshot?,
        onTickCompleted: (() -> Void)? = nil
    ) {
        self.database = database
        self.rulesProvider = rulesProvider
        self.resetHourProvider = resetHourProvider
        self.browserSnapshotProvider = browserSnapshotProvider
        self.onTickCompleted = onTickCompleted
    }

    deinit {
        stop()
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        registerSystemNotifications()

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            self?.handleTick()
        }
        self.timer = timer
        timer.resume()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.cancel()
        timer = nil

        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in observers {
            wsCenter.removeObserver(observer)
        }
        observers.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        for observer in distributedObservers {
            distCenter.removeObserver(observer)
        }
        distributedObservers.removeAll()
    }

    private func registerSystemNotifications() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        observers.append(wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            self?.isSleeping = true
        })
        observers.append(wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.isSleeping = false
        })
        observers.append(wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: nil) { [weak self] _ in
            self?.isDisplayAsleep = true
        })
        observers.append(wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.isDisplayAsleep = false
        })

        let distCenter = DistributedNotificationCenter.default()
        distributedObservers.append(distCenter.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: nil) { [weak self] _ in
            self?.isScreenLocked = true
        })
        distributedObservers.append(distCenter.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: nil) { [weak self] _ in
            self?.isScreenLocked = false
        })
    }

    private func handleTick() {
        guard isTrackingActive else { return }

        let now = Date()
        let resetHour = resetHourProvider()
        let dayKey = RuleEngine.dayKey(for: now, resetHour: resetHour)
        let minuteEpoch = RuleEngine.minuteEpoch(for: now)

        // 1. PC Total (+1s)
        database.incrementDailyTotal(dayKey: dayKey, seconds: 1)

        // 2. Frontmost App (+1s)
        let frontApp = NSWorkspace.shared.frontmostApplication
        let bundleId = frontApp?.bundleIdentifier ?? "unknown"
        let appName = frontApp?.localizedName ?? bundleId
        database.incrementAppUsage(dayKey: dayKey, bundleId: bundleId, appName: appName, seconds: 1)

        // 3. Site & Rule Usage (+1s when frontmost app is a supported browser)
        if SupportedBrowser.browser(for: bundleId) != nil,
           let snapshot = browserSnapshotProvider(),
           snapshot.bundleId == bundleId,
           now.timeIntervalSince(snapshot.updatedAt) < 3.0,
           !snapshot.isBlockPage,
           let normalized = URLNormalizer.normalize(snapshot.rawURL) {

            let rules = rulesProvider()
            let match = RuleEngine.matchRule(for: normalized, rules: rules)

            switch match {
            case .allowed(let allowRule):
                // Exception rule: track site usage for visibility, NEVER consume any block rule quota
                database.incrementSiteUsage(
                    dayKey: dayKey,
                    siteKey: allowRule.pattern.lowercased(),
                    displayName: allowRule.name,
                    seconds: 1
                )

            case .blockedCandidate(let blockRule):
                let siteKey = URLNormalizer.normalize(blockRule.pattern)?.canonicalString ?? normalized.host
                database.incrementSiteUsage(
                    dayKey: dayKey,
                    siteKey: siteKey,
                    displayName: blockRule.name,
                    seconds: 1
                )
                database.incrementRuleUsage(
                    dayKey: dayKey,
                    ruleId: blockRule.id,
                    minuteEpoch: minuteEpoch,
                    seconds: 1
                )

            case .unmatched:
                database.incrementSiteUsage(
                    dayKey: dayKey,
                    siteKey: normalized.host,
                    displayName: normalized.host,
                    seconds: 1
                )
            }
        }

        // Prune minute buckets older than 24h and expired overrides every 60 ticks
        tickCount += 1
        if tickCount % 60 == 0 {
            database.pruneOldMinuteBuckets(olderThanMinuteEpoch: minuteEpoch - 24 * 60)
            database.pruneExpiredOverrides(now: now)
        }

        onTickCompleted?()
    }
}

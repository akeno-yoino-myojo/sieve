import Foundation
import Testing
@testable import Sieve

@Suite("URL Normalization and RuleEngine Tests")
struct RuleEngineTests {
    private var jstCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        jstCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    @Test("URL normalization strips scheme, www, query, fragment, trailing slash")
    func urlNormalization() {
        let a = URLNormalizer.normalize("https://www.Instagram.com/Direct/Inbox/?hl=ja#top")
        let b = URLNormalizer.normalize("http://instagram.com/direct/inbox/")
        let c = URLNormalizer.normalize("instagram.com/direct/inbox")
        #expect(a == b)
        #expect(b == c)
        #expect(a?.host == "instagram.com")
        #expect(a?.pathSegments == ["direct", "inbox"])

        // Ignore internal schemes and loopback
        #expect(URLNormalizer.normalize("chrome://settings") == nil)
        #expect(URLNormalizer.normalize("about:blank") == nil)
        #expect(URLNormalizer.normalize("http://127.0.0.1:48912/blocked?rule=abc") == nil)
        #expect(URLNormalizer.normalize("http://localhost:3000/") == nil)
    }

    @Test("Instagram DM exception allows /direct and blocks home/reels/directory")
    func instagramDMException() {
        let blockIG = BlockRule(name: "Instagram", pattern: "instagram.com", action: .block, limitMode: .daily, limitMinutes: 15)
        let allowDM = BlockRule(name: "Instagram DM", pattern: "instagram.com/direct", action: .allow)
        let rules = [blockIG, allowDM]

        #expect(RuleEngine.matchRule(for: "https://www.instagram.com/direct/", rules: rules) == .allowed(allowDM))
        #expect(RuleEngine.matchRule(for: "https://instagram.com/direct/t/12345?foo=bar", rules: rules) == .allowed(allowDM))
        #expect(RuleEngine.matchRule(for: "https://www.instagram.com/", rules: rules) == .blockedCandidate(blockIG))
        #expect(RuleEngine.matchRule(for: "https://www.instagram.com/reels/abc/", rules: rules) == .blockedCandidate(blockIG))
        // Segment boundary check: /directory must NOT match /direct
        #expect(RuleEngine.matchRule(for: "https://www.instagram.com/directory/profiles/", rules: rules) == .blockedCandidate(blockIG))
    }

    @Test("YouTube Shorts 0-minute block leaves regular watch videos allowed")
    func youtubeShortsOnlyBlock() {
        let shortsRule = BlockRule(name: "YouTube Shorts", pattern: "youtube.com/shorts", action: .block, limitMode: .daily, limitMinutes: 0)
        let rules = [shortsRule]

        #expect(RuleEngine.matchRule(for: "https://www.youtube.com/shorts/dQw4w9WgXcQ", rules: rules) == .blockedCandidate(shortsRule))
        #expect(RuleEngine.matchRule(for: "https://m.youtube.com/shorts/abc123?feature=share", rules: rules) == .blockedCandidate(shortsRule))
        #expect(RuleEngine.matchRule(for: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", rules: rules) == .unmatched)
        #expect(RuleEngine.matchRule(for: "https://www.youtube.com/", rules: rules) == .unmatched)

        let eval = RuleEngine.evaluate(
            rule: shortsRule,
            now: makeDate(2026, 5, 10, 12, 0),
            dailyUsedSeconds: 0,
            recentMinuteBuckets: [],
            activeOverrides: [],
            resetHour: 4,
            calendar: jstCalendar
        )
        if case .blocked(let reason, let nextAvailable, _, let limit) = eval {
            #expect(reason == .alwaysBlocked)
            #expect(nextAvailable == nil)
            #expect(limit == 0)
        } else {
            Issue.record("Expected alwaysBlocked evaluation")
        }
    }

    @Test("Longest matching block rule wins")
    func longestBlockPatternWins() {
        let broad = BlockRule(name: "Example", pattern: "example.com", action: .block, limitMode: .daily, limitMinutes: 30)
        let specific = BlockRule(name: "Example Feed", pattern: "example.com/feed", action: .block, limitMode: .daily, limitMinutes: 5)
        let rules = [broad, specific]

        #expect(RuleEngine.matchRule(for: "https://example.com/feed/latest", rules: rules) == .blockedCandidate(specific))
        #expect(RuleEngine.matchRule(for: "https://example.com/about", rules: rules) == .blockedCandidate(broad))
    }

    @Test("04:00 daily reset boundary separates 03:59 and 04:00")
    func dailyResetBoundary() {
        let beforeReset = makeDate(2026, 5, 10, 3, 59)
        let atReset = makeDate(2026, 5, 10, 4, 0)

        #expect(RuleEngine.dayKey(for: beforeReset, resetHour: 4, calendar: jstCalendar) == "2026-05-09")
        #expect(RuleEngine.dayKey(for: atReset, resetHour: 4, calendar: jstCalendar) == "2026-05-10")

        let nextFromBefore = RuleEngine.nextDailyResetDate(after: beforeReset, resetHour: 4, calendar: jstCalendar)
        #expect(nextFromBefore == atReset)

        let nextFromAt = RuleEngine.nextDailyResetDate(after: atReset, resetHour: 4, calendar: jstCalendar)
        #expect(nextFromAt == makeDate(2026, 5, 11, 4, 0))

        // Custom reset hour 02:00
        #expect(RuleEngine.dayKey(for: makeDate(2026, 5, 10, 1, 30), resetHour: 2, calendar: jstCalendar) == "2026-05-09")
        #expect(RuleEngine.dayKey(for: makeDate(2026, 5, 10, 2, 0), resetHour: 2, calendar: jstCalendar) == "2026-05-10")
    }

    @Test("Rolling 60m window sums recent buckets and computes recovery timestamp")
    func rolling60MinuteWindow() {
        let rule = BlockRule(name: "Reddit", pattern: "reddit.com", action: .block, limitMode: .hourly, limitMinutes: 10, hourlyWindowMode: .rolling60m)
        let now = makeDate(2026, 5, 10, 14, 0)
        let nowEpoch = RuleEngine.minuteEpoch(for: now)

        let buckets = [
            RuleMinuteBucket(ruleId: rule.id, minuteEpoch: nowEpoch - 70, seconds: 300), // outside window
            RuleMinuteBucket(ruleId: rule.id, minuteEpoch: nowEpoch - 50, seconds: 240), // 4m
            RuleMinuteBucket(ruleId: rule.id, minuteEpoch: nowEpoch - 20, seconds: 360)  // 6m -> total 10m
        ]

        let blockedEval = RuleEngine.evaluate(
            rule: rule,
            now: now,
            dailyUsedSeconds: 0,
            recentMinuteBuckets: buckets,
            activeOverrides: [],
            resetHour: 4,
            calendar: jstCalendar
        )

        if case .blocked(let reason, let nextAvailable, let used, let limit) = blockedEval {
            #expect(reason == .hourlyRollingLimitExceeded)
            #expect(used == 600)
            #expect(limit == 600)
            // Oldest in-window bucket (-50) expires at nowEpoch + 10
            let expected = Date(timeIntervalSince1970: Double((nowEpoch - 50 + 60) * 60))
            #expect(nextAvailable == expected)
        } else {
            Issue.record("Expected blocked evaluation for rolling 60m window")
        }

        // Advance 11 minutes: oldest bucket (-50 -> -61) drops out
        let later = now.addingTimeInterval(11 * 60)
        let laterEval = RuleEngine.evaluate(
            rule: rule,
            now: later,
            dailyUsedSeconds: 0,
            recentMinuteBuckets: buckets,
            activeOverrides: [],
            resetHour: 4,
            calendar: jstCalendar
        )
        #expect(!laterEval.isBlocked)
        #expect(laterEval.usedSeconds == 360)
        #expect(laterEval.remainingSeconds == 240)
    }

    @Test("Clock-hour mode resets at the top of the hour")
    func clockHourWindow() {
        let rule = BlockRule(name: "X", pattern: "x.com", action: .block, limitMode: .hourly, limitMinutes: 5, hourlyWindowMode: .clockHour)
        let now = makeDate(2026, 5, 10, 14, 15)
        let prevHourBucketEpoch = RuleEngine.minuteEpoch(for: makeDate(2026, 5, 10, 13, 55))
        let thisHourBucketEpoch = RuleEngine.minuteEpoch(for: makeDate(2026, 5, 10, 14, 5))

        let buckets = [
            RuleMinuteBucket(ruleId: rule.id, minuteEpoch: prevHourBucketEpoch, seconds: 300),
            RuleMinuteBucket(ruleId: rule.id, minuteEpoch: thisHourBucketEpoch, seconds: 120)
        ]

        let eval = RuleEngine.evaluate(
            rule: rule,
            now: now,
            dailyUsedSeconds: 0,
            recentMinuteBuckets: buckets,
            activeOverrides: [],
            resetHour: 4,
            calendar: jstCalendar
        )
        #expect(!eval.isBlocked)
        #expect(eval.usedSeconds == 120)
        #expect(eval.remainingSeconds == 180)
    }

    @Test("Temporary override unlocks blocked rule until expiration")
    func temporaryOverrideUnlocks() {
        let rule = BlockRule(name: "TikTok", pattern: "tiktok.com", action: .block, limitMode: .daily, limitMinutes: 0)
        let now = makeDate(2026, 5, 10, 12, 0)
        let override = TemporaryOverride(ruleId: rule.id, expiresAt: now.addingTimeInterval(15 * 60), createdAt: now)

        let eval = RuleEngine.evaluate(
            rule: rule,
            now: now,
            dailyUsedSeconds: 0,
            recentMinuteBuckets: [],
            activeOverrides: [override],
            resetHour: 4,
            calendar: jstCalendar
        )
        if case .unlocked(let expiresAt, _, _, _) = eval {
            #expect(expiresAt == override.expiresAt)
        } else {
            Issue.record("Expected unlocked evaluation")
        }

        // Expired override should re-lock
        let expiredEval = RuleEngine.evaluate(
            rule: rule,
            now: now.addingTimeInterval(16 * 60),
            dailyUsedSeconds: 0,
            recentMinuteBuckets: [],
            activeOverrides: [override],
            resetHour: 4,
            calendar: jstCalendar
        )
        #expect(expiredEval.isBlocked)

        // Global override unlocks any rule
        let globalOverride = TemporaryOverride(ruleId: nil, expiresAt: now.addingTimeInterval(5 * 60), createdAt: now)
        let globalEval = RuleEngine.evaluate(
            rule: rule,
            now: now,
            dailyUsedSeconds: 0,
            recentMinuteBuckets: [],
            activeOverrides: [globalOverride],
            resetHour: 4,
            calendar: jstCalendar
        )
        #expect(!globalEval.isBlocked)
    }

    @Test("Loosening vs tightening detection")
    func looseningDetection() {
        let base = BlockRule(name: "IG", pattern: "instagram.com", action: .block, limitMode: .daily, limitMinutes: 15)
        var tighter = base
        tighter.limitMinutes = 10
        #expect(!RuleEngine.isLooseningChange(old: base, new: tighter))

        var looser = base
        looser.limitMinutes = 30
        #expect(RuleEngine.isLooseningChange(old: base, new: looser))

        var disabled = base
        disabled.isEnabled = false
        #expect(RuleEngine.isLooseningChange(old: base, new: disabled))

        var switchedToAllow = base
        switchedToAllow.action = .allow
        #expect(RuleEngine.isLooseningChange(old: base, new: switchedToAllow))
    }
}

import Foundation

public struct NormalizedURL: Equatable, Hashable {
    public let host: String
    public let pathSegments: [String]

    public var canonicalPath: String {
        pathSegments.isEmpty ? "" : "/" + pathSegments.joined(separator: "/")
    }

    public var canonicalString: String {
        host + canonicalPath
    }

    public var length: Int {
        canonicalString.count
    }
}

public enum URLNormalizer {
    private static let ignoredSchemes: Set<String> = [
        "about", "chrome", "chrome-extension", "brave", "edge", "vivaldi",
        "opera", "arc", "file", "javascript", "data", "blob", "moz-extension",
        "safari-extension", "safari-web-extension", "mailto", "tel", "ftp"
    ]

    public static func normalize(_ raw: String) -> NormalizedURL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Reject special browser/internal schemes explicitly
        if let colonIndex = trimmed.firstIndex(of: ":") {
            let prefix = String(trimmed[..<colonIndex]).lowercased()
            let afterColon = trimmed[trimmed.index(after: colonIndex)...]
            if ignoredSchemes.contains(prefix) {
                return nil
            }
            if prefix != "http" && prefix != "https" && afterColon.hasPrefix("//") {
                return nil
            }
        }

        // Prepend https:// when schemeless (e.g. "instagram.com/direct")
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            if trimmed.hasPrefix("//") {
                trimmed = "https:" + trimmed
            } else {
                trimmed = "https://" + trimmed
            }
        }

        guard let components = URLComponents(string: trimmed),
              let rawHost = components.host?.lowercased(),
              !rawHost.isEmpty else {
            // Fallback manual parsing for strings with unescaped characters
            return fallbackNormalize(trimmed)
        }

        var host = rawHost
        if host.hasPrefix("www.") && host.count > 4 {
            host = String(host.dropFirst(4))
        }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))

        guard !host.isEmpty else { return nil }

        // Ignore loopback addresses so local block page or dev servers are never blocked
        if host == "127.0.0.1" || host == "localhost" || host == "::1" {
            return nil
        }

        let segments = components.path
            .split(separator: "/")
            .map { String($0).lowercased() }
            .filter { !$0.isEmpty }

        return NormalizedURL(host: host, pathSegments: segments)
    }

    private static func fallbackNormalize(_ input: String) -> NormalizedURL? {
        var working = input
        if let range = working.range(of: "://") {
            working = String(working[range.upperBound...])
        }
        if let qIdx = working.firstIndex(of: "?") {
            working = String(working[..<qIdx])
        }
        if let hIdx = working.firstIndex(of: "#") {
            working = String(working[..<hIdx])
        }

        let hostPart: String
        let pathPart: String
        if let slashIdx = working.firstIndex(of: "/") {
            hostPart = String(working[..<slashIdx])
            pathPart = String(working[slashIdx...])
        } else {
            hostPart = working
            pathPart = ""
        }

        var host = hostPart.lowercased()
        if let portIdx = host.firstIndex(of: ":") {
            host = String(host[..<portIdx])
        }
        if host.hasPrefix("www.") && host.count > 4 {
            host = String(host.dropFirst(4))
        }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !host.isEmpty, host != "127.0.0.1", host != "localhost", host != "::1" else {
            return nil
        }

        let segments = pathPart
            .split(separator: "/")
            .map { String($0).lowercased() }
            .filter { !$0.isEmpty }

        return NormalizedURL(host: host, pathSegments: segments)
    }

    public static func hostMatches(
        candidateHost: String,
        patternHost: String,
        includeSubdomains: Bool
    ) -> Bool {
        if candidateHost == patternHost {
            return true
        }
        if includeSubdomains && candidateHost.hasSuffix("." + patternHost) {
            return true
        }
        return false
    }

    public static func matches(
        url: NormalizedURL,
        pattern: NormalizedURL,
        includeSubdomains: Bool
    ) -> Bool {
        guard hostMatches(
            candidateHost: url.host,
            patternHost: pattern.host,
            includeSubdomains: includeSubdomains
        ) else {
            return false
        }

        // Segment-boundary prefix match:
        // "instagram.com/direct" matches "/direct" and "/direct/inbox", NOT "/directory"
        guard url.pathSegments.count >= pattern.pathSegments.count else {
            return false
        }
        for (idx, segment) in pattern.pathSegments.enumerated() {
            if url.pathSegments[idx] != segment {
                return false
            }
        }
        return true
    }
}

public enum RuleMatchResult: Equatable {
    case allowed(BlockRule)
    case blockedCandidate(BlockRule)
    case unmatched
}

public enum BlockReason: Equatable {
    case alwaysBlocked
    case dailyLimitExceeded
    case hourlyRollingLimitExceeded
    case hourlyClockLimitExceeded

    public var displayName: String {
        switch self {
        case .alwaysBlocked: return "常時ブロック"
        case .dailyLimitExceeded: return "1日上限に到達"
        case .hourlyRollingLimitExceeded: return "直近60分の上限に到達"
        case .hourlyClockLimitExceeded: return "1時間上限に到達"
        }
    }
}

public enum RuleEvaluation: Equatable {
    case allowed(remainingSeconds: Int, usedSeconds: Int, limitSeconds: Int)
    case unlocked(expiresAt: Date, remainingQuotaSeconds: Int, usedSeconds: Int, limitSeconds: Int)
    case blocked(reason: BlockReason, nextAvailableAt: Date?, usedSeconds: Int, limitSeconds: Int)

    public var isBlocked: Bool {
        if case .blocked = self { return true }
        return false
    }

    public var usedSeconds: Int {
        switch self {
        case .allowed(_, let used, _): return used
        case .unlocked(_, _, let used, _): return used
        case .blocked(_, _, let used, _): return used
        }
    }

    public var limitSeconds: Int {
        switch self {
        case .allowed(_, _, let limit): return limit
        case .unlocked(_, _, _, let limit): return limit
        case .blocked(_, _, _, let limit): return limit
        }
    }

    public var remainingSeconds: Int {
        switch self {
        case .allowed(let rem, _, _): return rem
        case .unlocked(_, let rem, _, _): return rem
        case .blocked: return 0
        }
    }
}

public enum RuleEngine {
    /// Priority:
    /// 1. Any enabled `allow` rule matching the URL -> `.allowed(rule)` (excluded from time tracking consumption)
    /// 2. Enabled `block` rules matching the URL -> pick the longest/most specific normalized pattern
    public static func matchRule(for rawURL: String, rules: [BlockRule]) -> RuleMatchResult {
        guard let normalized = URLNormalizer.normalize(rawURL) else {
            return .unmatched
        }
        return matchRule(for: normalized, rules: rules)
    }

    public static func matchRule(for normalizedURL: NormalizedURL, rules: [BlockRule]) -> RuleMatchResult {
        let enabledRules = rules.filter(\.isEnabled)

        var matchedAllow: [(rule: BlockRule, pattern: NormalizedURL)] = []
        var matchedBlock: [(rule: BlockRule, pattern: NormalizedURL)] = []

        for rule in enabledRules {
            guard let pattern = URLNormalizer.normalize(rule.pattern) else { continue }
            guard URLNormalizer.matches(
                url: normalizedURL,
                pattern: pattern,
                includeSubdomains: rule.includeSubdomains
            ) else { continue }

            if rule.action == .allow {
                matchedAllow.append((rule, pattern))
            } else {
                matchedBlock.append((rule, pattern))
            }
        }

        if let bestAllow = selectMostSpecific(matchedAllow) {
            return .allowed(bestAllow.rule)
        }
        if let bestBlock = selectMostSpecific(matchedBlock) {
            return .blockedCandidate(bestBlock.rule)
        }
        return .unmatched
    }

    private static func selectMostSpecific(
        _ candidates: [(rule: BlockRule, pattern: NormalizedURL)]
    ) -> (rule: BlockRule, pattern: NormalizedURL)? {
        candidates.max { lhs, rhs in
            if lhs.pattern.length != rhs.pattern.length {
                return lhs.pattern.length < rhs.pattern.length
            }
            if lhs.pattern.pathSegments.count != rhs.pattern.pathSegments.count {
                return lhs.pattern.pathSegments.count < rhs.pattern.pathSegments.count
            }
            if lhs.rule.includeSubdomains != rhs.rule.includeSubdomains {
                // Exact host rule (!includeSubdomains) beats subdomain wildcard rule
                return lhs.rule.includeSubdomains && !rhs.rule.includeSubdomains
            }
            return lhs.rule.id.uuidString < rhs.rule.id.uuidString
        }
    }

    public static func dayKey(for date: Date, resetHour: Int, calendar: Calendar = .current) -> String {
        let clampedHour = min(6, max(0, resetHour))
        let shifted = calendar.date(byAdding: .hour, value: -clampedHour, to: date) ?? date
        let components = calendar.dateComponents([.year, .month, .day], from: shifted)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func dateFromDayKey(_ dayKey: String, calendar: Calendar = .current) -> Date? {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    public static func recentDayKeys(
        count: Int,
        endingAt date: Date = Date(),
        resetHour: Int,
        calendar: Calendar = .current
    ) -> [String] {
        let currentKey = dayKey(for: date, resetHour: resetHour, calendar: calendar)
        guard let anchor = dateFromDayKey(currentKey, calendar: calendar) else { return [currentKey] }
        return (0..<max(1, count)).reversed().compactMap { offset in
            guard let dayDate = calendar.date(byAdding: .day, value: -offset, to: anchor) else { return nil }
            let comps = calendar.dateComponents([.year, .month, .day], from: dayDate)
            return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
        }
    }

    public static func nextDailyResetDate(after date: Date, resetHour: Int, calendar: Calendar = .current) -> Date {
        let clampedHour = min(6, max(0, resetHour))
        var comps = calendar.dateComponents([.year, .month, .day], from: date)
        comps.hour = clampedHour
        comps.minute = 0
        comps.second = 0
        let todayReset = calendar.date(from: comps) ?? date
        if todayReset > date {
            return todayReset
        }
        return calendar.date(byAdding: .day, value: 1, to: todayReset) ?? date.addingTimeInterval(86400)
    }

    public static func nextClockHourDate(after date: Date, calendar: Calendar = .current) -> Date {
        var comps = calendar.dateComponents([.year, .month, .day, .hour], from: date)
        comps.minute = 0
        comps.second = 0
        let currentHourStart = calendar.date(from: comps) ?? date
        return calendar.date(byAdding: .hour, value: 1, to: currentHourStart) ?? date.addingTimeInterval(3600)
    }

    public static func currentClockHourStartMinuteEpoch(for date: Date, calendar: Calendar = .current) -> Int {
        var comps = calendar.dateComponents([.year, .month, .day, .hour], from: date)
        comps.minute = 0
        comps.second = 0
        let hourStart = calendar.date(from: comps) ?? date
        return Int(floor(hourStart.timeIntervalSince1970 / 60.0))
    }

    public static func minuteEpoch(for date: Date) -> Int {
        Int(floor(date.timeIntervalSince1970 / 60.0))
    }

    public static func evaluate(
        rule: BlockRule,
        now: Date = Date(),
        dailyUsedSeconds: Int,
        recentMinuteBuckets: [RuleMinuteBucket],
        activeOverrides: [TemporaryOverride],
        resetHour: Int,
        calendar: Calendar = .current
    ) -> RuleEvaluation {
        let limitSeconds = rule.limitSeconds
        let currentMinEpoch = minuteEpoch(for: now)

        let usedSeconds: Int
        let blockReason: BlockReason
        let nextAvailableAt: Date?

        if rule.action == .allow || !rule.isEnabled {
            return .allowed(remainingSeconds: Int.max, usedSeconds: 0, limitSeconds: 0)
        }

        if limitSeconds <= 0 {
            usedSeconds = 0
            blockReason = .alwaysBlocked
            nextAvailableAt = nil
        } else if rule.limitMode == .daily {
            usedSeconds = max(0, dailyUsedSeconds)
            blockReason = .dailyLimitExceeded
            nextAvailableAt = nextDailyResetDate(after: now, resetHour: resetHour, calendar: calendar)
        } else if rule.hourlyWindowMode == .clockHour {
            let hourStartEpoch = currentClockHourStartMinuteEpoch(for: now, calendar: calendar)
            usedSeconds = recentMinuteBuckets
                .filter { $0.ruleId == rule.id && $0.minuteEpoch >= hourStartEpoch && $0.minuteEpoch <= currentMinEpoch }
                .reduce(0) { $0 + max(0, $1.seconds) }
            blockReason = .hourlyClockLimitExceeded
            nextAvailableAt = nextClockHourDate(after: now, calendar: calendar)
        } else {
            let windowStartEpoch = currentMinEpoch - 59
            let inWindow = recentMinuteBuckets
                .filter { $0.ruleId == rule.id && $0.minuteEpoch >= windowStartEpoch && $0.minuteEpoch <= currentMinEpoch }
                .sorted { $0.minuteEpoch < $1.minuteEpoch }
            usedSeconds = inWindow.reduce(0) { $0 + max(0, $1.seconds) }
            blockReason = .hourlyRollingLimitExceeded

            if usedSeconds >= limitSeconds {
                var freed = 0
                var recoveryDate: Date?
                for bucket in inWindow {
                    freed += max(0, bucket.seconds)
                    if usedSeconds - freed < limitSeconds {
                        recoveryDate = Date(timeIntervalSince1970: Double((bucket.minuteEpoch + 60) * 60))
                        break
                    }
                }
                nextAvailableAt = recoveryDate ?? now.addingTimeInterval(60)
            } else {
                nextAvailableAt = nil
            }
        }

        let remainingQuota = max(0, limitSeconds - usedSeconds)

        // Check temporary overrides (rule-specific or global)
        let matchingOverride = activeOverrides
            .filter { $0.isActive(at: now) && $0.applies(to: rule.id) }
            .max { $0.expiresAt < $1.expiresAt }

        if let override = matchingOverride {
            return .unlocked(
                expiresAt: override.expiresAt,
                remainingQuotaSeconds: remainingQuota,
                usedSeconds: usedSeconds,
                limitSeconds: limitSeconds
            )
        }

        if limitSeconds <= 0 || usedSeconds >= limitSeconds {
            return .blocked(
                reason: blockReason,
                nextAvailableAt: nextAvailableAt,
                usedSeconds: usedSeconds,
                limitSeconds: limitSeconds
            )
        }

        return .allowed(
            remainingSeconds: remainingQuota,
            usedSeconds: usedSeconds,
            limitSeconds: limitSeconds
        )
    }

    public static func isLooseningChange(old: BlockRule, new: BlockRule) -> Bool {
        // Turning off a block rule is loosening
        if old.action == .block && old.isEnabled && !new.isEnabled {
            return true
        }
        // Switching block -> allow is loosening
        if old.action == .block && new.action == .allow {
            return true
        }
        // Changing an allow rule in any way requires settings password
        if old.action == .allow {
            return true
        }
        // Narrowing pattern or disabling subdomains on a block rule
        if old.action == .block && new.action == .block {
            if old.pattern != new.pattern {
                return true
            }
            if old.includeSubdomains && !new.includeSubdomains {
                return true
            }
            // Increasing limit minutes or switching from always-block (0) to timed
            if old.limitMinutes == 0 && new.limitMinutes > 0 {
                return true
            }
            if old.limitMinutes > 0 && new.limitMinutes > old.limitMinutes {
                return true
            }
            // Switching daily -> hourly allows more total time per day (potentially)
            if old.limitMode == .daily && new.limitMode == .hourly && new.limitMinutes > 0 {
                return true
            }
            // Switching rolling60m -> clockHour can double allowance across hour boundary
            if old.limitMode == .hourly && new.limitMode == .hourly &&
                old.hourlyWindowMode == .rolling60m && new.hourlyWindowMode == .clockHour {
                return true
            }
        }
        return false
    }
}

import Foundation

public enum RuleAction: String, Codable, CaseIterable, Identifiable {
    case block
    case allow

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .block: return "制限"
        case .allow: return "例外（許可）"
        }
    }
}

public enum LimitMode: String, Codable, CaseIterable, Identifiable {
    case daily
    case hourly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .daily: return "1日上限"
        case .hourly: return "1時間上限"
        }
    }

    public var shortUnit: String {
        switch self {
        case .daily: return "日"
        case .hourly: return "時"
        }
    }
}

public enum HourlyWindowMode: String, Codable, CaseIterable, Identifiable {
    case rolling60m
    case clockHour

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rolling60m: return "直近60分（ローリング）"
        case .clockHour: return "毎正時リセット"
        }
    }
}

public struct BlockRule: Codable, Identifiable, Equatable, Hashable {
    public var id: UUID
    public var name: String
    public var pattern: String
    public var includeSubdomains: Bool
    public var isEnabled: Bool
    public var action: RuleAction
    public var limitMode: LimitMode
    public var limitMinutes: Int
    public var hourlyWindowMode: HourlyWindowMode
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        pattern: String,
        includeSubdomains: Bool = true,
        isEnabled: Bool = true,
        action: RuleAction = .block,
        limitMode: LimitMode = .daily,
        limitMinutes: Int = 15,
        hourlyWindowMode: HourlyWindowMode = .rolling60m,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.includeSubdomains = includeSubdomains
        self.isEnabled = isEnabled
        self.action = action
        self.limitMode = limitMode
        self.limitMinutes = max(0, limitMinutes)
        self.hourlyWindowMode = hourlyWindowMode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var limitSeconds: Int {
        max(0, limitMinutes) * 60
    }

    public var badgeText: String {
        if action == .allow {
            return "例外"
        }
        if limitMinutes <= 0 {
            return "0m 禁止"
        }
        return "\(limitMinutes)m / \(limitMode.shortUnit)"
    }
}

public struct RulePreset: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let rules: [BlockRule]

    public static let allPresets: [RulePreset] = [
        RulePreset(
            id: "instagram_dm_allowed",
            title: "Instagram（DM除外）",
            subtitle: "15m/日・/direct 除外",
            systemImage: "camera",
            rules: [
                BlockRule(
                    name: "Instagram",
                    pattern: "instagram.com",
                    includeSubdomains: true,
                    isEnabled: true,
                    action: .block,
                    limitMode: .daily,
                    limitMinutes: 15,
                    hourlyWindowMode: .rolling60m
                ),
                BlockRule(
                    name: "Instagram DM",
                    pattern: "instagram.com/direct",
                    includeSubdomains: true,
                    isEnabled: true,
                    action: .allow,
                    limitMode: .daily,
                    limitMinutes: 0,
                    hourlyWindowMode: .rolling60m
                )
            ]
        ),
        RulePreset(
            id: "youtube_shorts",
            title: "YouTube Shorts（常時ブロック）",
            subtitle: "youtube.com/shorts 禁止",
            systemImage: "play.rectangle.on.rectangle",
            rules: [
                BlockRule(
                    name: "YouTube Shorts",
                    pattern: "youtube.com/shorts",
                    includeSubdomains: true,
                    isEnabled: true,
                    action: .block,
                    limitMode: .daily,
                    limitMinutes: 0,
                    hourlyWindowMode: .rolling60m
                )
            ]
        ),
        RulePreset(
            id: "x_twitter",
            title: "X / Twitter（1日15分）",
            subtitle: "x.com, twitter.com",
            systemImage: "bubble.left.and.bubble.right",
            rules: [
                BlockRule(
                    name: "X",
                    pattern: "x.com",
                    includeSubdomains: true,
                    isEnabled: true,
                    action: .block,
                    limitMode: .daily,
                    limitMinutes: 15,
                    hourlyWindowMode: .rolling60m
                ),
                BlockRule(
                    name: "Twitter",
                    pattern: "twitter.com",
                    includeSubdomains: true,
                    isEnabled: true,
                    action: .block,
                    limitMode: .daily,
                    limitMinutes: 15,
                    hourlyWindowMode: .rolling60m
                )
            ]
        ),
        RulePreset(
            id: "tiktok",
            title: "TikTok（常時ブロック）",
            subtitle: "tiktok.com 禁止",
            systemImage: "music.note.tv",
            rules: [
                BlockRule(
                    name: "TikTok",
                    pattern: "tiktok.com",
                    includeSubdomains: true,
                    isEnabled: true,
                    action: .block,
                    limitMode: .daily,
                    limitMinutes: 0,
                    hourlyWindowMode: .rolling60m
                )
            ]
        ),
        RulePreset(
            id: "reddit",
            title: "Reddit（1時間10分）",
            subtitle: "10m/時・ローリング60分",
            systemImage: "text.bubble",
            rules: [
                BlockRule(
                    name: "Reddit",
                    pattern: "reddit.com",
                    includeSubdomains: true,
                    isEnabled: true,
                    action: .block,
                    limitMode: .hourly,
                    limitMinutes: 10,
                    hourlyWindowMode: .rolling60m
                )
            ]
        )
    ]
}

public struct TemporaryOverride: Codable, Identifiable, Equatable {
    public var id: UUID
    /// nil indicates a global override across all rules
    public var ruleId: UUID?
    public var expiresAt: Date
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        ruleId: UUID?,
        expiresAt: Date,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.ruleId = ruleId
        self.expiresAt = expiresAt
        self.createdAt = createdAt
    }

    public func isActive(at date: Date) -> Bool {
        expiresAt > date
    }

    public func applies(to targetRuleId: UUID) -> Bool {
        guard let ruleId else { return true }
        return ruleId == targetRuleId
    }
}

public enum UnlockDuration: String, CaseIterable, Identifiable, Codable {
    case fiveMinutes = "5m"
    case fifteenMinutes = "15m"
    case thirtyMinutes = "30m"
    case sixtyMinutes = "60m"
    case restOfDay = "today"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fiveMinutes: return "5分"
        case .fifteenMinutes: return "15分"
        case .thirtyMinutes: return "30分"
        case .sixtyMinutes: return "60分"
        case .restOfDay: return "本日中"
        }
    }

    public func expirationDate(from now: Date, resetHour: Int, calendar: Calendar = .current) -> Date {
        switch self {
        case .fiveMinutes:
            return now.addingTimeInterval(5 * 60)
        case .fifteenMinutes:
            return now.addingTimeInterval(15 * 60)
        case .thirtyMinutes:
            return now.addingTimeInterval(30 * 60)
        case .sixtyMinutes:
            return now.addingTimeInterval(60 * 60)
        case .restOfDay:
            return RuleEngine.nextDailyResetDate(after: now, resetHour: resetHour, calendar: calendar)
        }
    }

    public static func from(apiValue: String) -> UnlockDuration? {
        switch apiValue.lowercased() {
        case "5", "5m": return .fiveMinutes
        case "15", "15m": return .fifteenMinutes
        case "30", "30m": return .thirtyMinutes
        case "60", "60m": return .sixtyMinutes
        case "today", "day", "restofday": return .restOfDay
        default: return nil
        }
    }
}

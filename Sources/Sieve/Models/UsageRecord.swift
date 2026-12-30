import Foundation

public struct DailyTotalRecord: Identifiable, Equatable, Codable {
    public var id: String { dayKey }
    public var dayKey: String
    public var totalSeconds: Int

    public init(dayKey: String, totalSeconds: Int) {
        self.dayKey = dayKey
        self.totalSeconds = totalSeconds
    }
}

public struct AppUsageRecord: Identifiable, Equatable, Codable {
    public var id: String { "\(dayKey)|\(bundleId)" }
    public var dayKey: String
    public var bundleId: String
    public var appName: String
    public var seconds: Int

    public init(dayKey: String, bundleId: String, appName: String, seconds: Int) {
        self.dayKey = dayKey
        self.bundleId = bundleId
        self.appName = appName
        self.seconds = seconds
    }
}

public struct SiteUsageRecord: Identifiable, Equatable, Codable {
    public var id: String { "\(dayKey)|\(siteKey)" }
    public var dayKey: String
    public var siteKey: String
    public var displayName: String
    public var seconds: Int

    public init(dayKey: String, siteKey: String, displayName: String, seconds: Int) {
        self.dayKey = dayKey
        self.siteKey = siteKey
        self.displayName = displayName
        self.seconds = seconds
    }
}

public struct RuleMinuteBucket: Equatable, Codable {
    public var ruleId: UUID
    /// floor(unixTimestamp / 60)
    public var minuteEpoch: Int
    public var seconds: Int

    public init(ruleId: UUID, minuteEpoch: Int, seconds: Int) {
        self.ruleId = ruleId
        self.minuteEpoch = minuteEpoch
        self.seconds = seconds
    }
}

public struct HistoryDaySummary: Identifiable, Equatable {
    public var id: String { dayKey }
    public var dayKey: String
    public var date: Date
    public var totalSeconds: Int

    public init(dayKey: String, date: Date, totalSeconds: Int) {
        self.dayKey = dayKey
        self.date = date
        self.totalSeconds = totalSeconds
    }
}

import SwiftUI

public enum SieveTheme {
    public static let surface = Color.white
    public static let railBackground = Color(red: 245 / 255, green: 246 / 255, blue: 248 / 255) // #F5F6F8
    public static let textPrimary = Color(red: 17 / 255, green: 24 / 255, blue: 39 / 255) // #111827
    public static let textSecondary = Color(red: 107 / 255, green: 114 / 255, blue: 128 / 255) // #6B7280
    public static let accent = Color(red: 11 / 255, green: 139 / 255, blue: 238 / 255) // #0B8BEE
    public static let accentSoft = Color(red: 230 / 255, green: 243 / 255, blue: 254 / 255) // #E6F3FE
    public static let warning = Color(red: 217 / 255, green: 119 / 255, blue: 6 / 255) // #D97706
    public static let warningSoft = Color(red: 254 / 255, green: 243 / 255, blue: 199 / 255)
    public static let danger = Color(red: 220 / 255, green: 38 / 255, blue: 38 / 255) // #DC2626
    public static let dangerSoft = Color(red: 254 / 255, green: 242 / 255, blue: 242 / 255)
    public static let success = Color(red: 16 / 255, green: 185 / 255, blue: 129 / 255)
    public static let successSoft = Color(red: 236 / 255, green: 253 / 255, blue: 245 / 255)
    public static let hairline = Color.black.opacity(0.06)
    public static let hairlineStrong = Color.black.opacity(0.11)
    public static let track = Color.black.opacity(0.07)

    public static func formatDuration(_ seconds: Int, compact: Bool = false) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60

        if hours > 0 {
            return compact ? "\(hours)h \(minutes)m" : "\(hours)h \(minutes)m"
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        return "\(secs)s"
    }

    public static func formatRemaining(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let minutes = clamped / 60
        let secs = clamped % 60
        if minutes >= 60 {
            return "\(minutes / 60)h \(minutes % 60)m"
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        return "\(secs)s"
    }

    public static func formatTimeHHMM(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    public static func formatShortDayLabel(_ dayKey: String) -> String {
        let parts = dayKey.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]) else {
            return dayKey
        }
        return "\(month)/\(day)"
    }
}

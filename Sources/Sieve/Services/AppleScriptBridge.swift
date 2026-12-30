import Foundation
import AppKit

public enum BrowserEngineKind {
    case chromium
    case safari
    case arc
    case orion
    case accessibilityOnly
}

public struct SupportedBrowser: Identifiable, Equatable {
    public var id: String { bundleId }
    public let bundleId: String
    public let displayName: String
    public let engine: BrowserEngineKind
    public let appleScriptAppName: String?

    public static let all: [SupportedBrowser] = [
        SupportedBrowser(bundleId: "com.brave.Browser", displayName: "Brave Browser", engine: .chromium, appleScriptAppName: "Brave Browser"),
        SupportedBrowser(bundleId: "com.brave.Browser.beta", displayName: "Brave Browser Beta", engine: .chromium, appleScriptAppName: "Brave Browser Beta"),
        SupportedBrowser(bundleId: "com.brave.Browser.nightly", displayName: "Brave Browser Nightly", engine: .chromium, appleScriptAppName: "Brave Browser Nightly"),
        SupportedBrowser(bundleId: "com.google.Chrome", displayName: "Google Chrome", engine: .chromium, appleScriptAppName: "Google Chrome"),
        SupportedBrowser(bundleId: "com.google.Chrome.beta", displayName: "Google Chrome Beta", engine: .chromium, appleScriptAppName: "Google Chrome Beta"),
        SupportedBrowser(bundleId: "com.google.Chrome.canary", displayName: "Google Chrome Canary", engine: .chromium, appleScriptAppName: "Google Chrome Canary"),
        SupportedBrowser(bundleId: "company.thebrowser.Browser", displayName: "Arc", engine: .arc, appleScriptAppName: "Arc"),
        SupportedBrowser(bundleId: "com.apple.Safari", displayName: "Safari", engine: .safari, appleScriptAppName: "Safari"),
        SupportedBrowser(bundleId: "com.apple.SafariTechnologyPreview", displayName: "Safari Technology Preview", engine: .safari, appleScriptAppName: "Safari Technology Preview"),
        SupportedBrowser(bundleId: "com.microsoft.edgemac", displayName: "Microsoft Edge", engine: .chromium, appleScriptAppName: "Microsoft Edge"),
        SupportedBrowser(bundleId: "com.microsoft.edgemac.Beta", displayName: "Microsoft Edge Beta", engine: .chromium, appleScriptAppName: "Microsoft Edge Beta"),
        SupportedBrowser(bundleId: "com.vivaldi.Vivaldi", displayName: "Vivaldi", engine: .chromium, appleScriptAppName: "Vivaldi"),
        SupportedBrowser(bundleId: "com.operasoftware.Opera", displayName: "Opera", engine: .chromium, appleScriptAppName: "Opera"),
        SupportedBrowser(bundleId: "com.operasoftware.OperaGX", displayName: "Opera GX", engine: .chromium, appleScriptAppName: "Opera GX"),
        SupportedBrowser(bundleId: "org.chromium.Chromium", displayName: "Chromium", engine: .chromium, appleScriptAppName: "Chromium"),
        SupportedBrowser(bundleId: "com.kagi.kagimacOS", displayName: "Orion", engine: .orion, appleScriptAppName: "Orion"),
        SupportedBrowser(bundleId: "org.mozilla.firefox", displayName: "Firefox", engine: .accessibilityOnly, appleScriptAppName: nil),
        SupportedBrowser(bundleId: "org.mozilla.firefoxdeveloperedition", displayName: "Firefox Developer Edition", engine: .accessibilityOnly, appleScriptAppName: nil),
        SupportedBrowser(bundleId: "org.mozilla.nightly", displayName: "Firefox Nightly", engine: .accessibilityOnly, appleScriptAppName: nil),
        SupportedBrowser(bundleId: "app.zen-browser.zen", displayName: "Zen Browser", engine: .accessibilityOnly, appleScriptAppName: nil),
        SupportedBrowser(bundleId: "io.github.zen-browser.zen", displayName: "Zen Browser", engine: .accessibilityOnly, appleScriptAppName: nil),
        SupportedBrowser(bundleId: "one.ablaze.floorp", displayName: "Floorp", engine: .accessibilityOnly, appleScriptAppName: nil),
        SupportedBrowser(bundleId: "org.mozilla.librewolf", displayName: "LibreWolf", engine: .accessibilityOnly, appleScriptAppName: nil),
        SupportedBrowser(bundleId: "net.waterfox.waterfox", displayName: "Waterfox", engine: .accessibilityOnly, appleScriptAppName: nil)
    ]

    public static let byBundleId: [String: SupportedBrowser] = Dictionary(
        all.map { ($0.bundleId, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    public static func browser(for bundleId: String) -> SupportedBrowser? {
        byBundleId[bundleId]
    }
}

public enum AppleScriptURLResult: Equatable {
    case url(String)
    case noWindow
    case permissionDenied
    case unsupported
    case error(String)
}

public struct BrowserTabLocation: Equatable {
    public let windowIndex: Int
    public let tabIndex: Int
    public let url: String

    public init(windowIndex: Int, tabIndex: Int, url: String) {
        self.windowIndex = windowIndex
        self.tabIndex = tabIndex
        self.url = url
    }
}

public final class AppleScriptBridge {
    private let queue = DispatchQueue(label: "io.github.akeno-yoino-myojo.sieve.applescript", qos: .userInitiated)
    private let tabSeparator = "|||SIEVE_TAB|||"
    private let fieldSeparator = "|||SIEVE_FLD|||"

    public init() {}

    public func isSupported(bundleId: String) -> Bool {
        guard let browser = SupportedBrowser.browser(for: bundleId) else { return false }
        return browser.engine != .accessibilityOnly
    }

    public static func escapeAppleScriptString(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
    }

    public func fetchActiveTabURL(bundleId: String) -> AppleScriptURLResult {
        guard let browser = SupportedBrowser.browser(for: bundleId),
              browser.engine != .accessibilityOnly,
              let appName = browser.appleScriptAppName else {
            return .unsupported
        }

        let escapedApp = Self.escapeAppleScriptString(appName)
        let script: String
        switch browser.engine {
        case .chromium, .arc:
            script = """
            tell application "\(escapedApp)"
                if (count of windows) is 0 then return ""
                return URL of active tab of front window
            end tell
            """
        case .safari, .orion:
            script = """
            tell application "\(escapedApp)"
                if (count of windows) is 0 then return ""
                if (count of tabs of front window) is 0 then return ""
                return URL of current tab of front window
            end tell
            """
        case .accessibilityOnly:
            return .unsupported
        }

        return queue.sync {
            executeStringScript(script)
        }
    }

    @discardableResult
    public func redirectActiveTab(bundleId: String, to targetURL: String) -> Bool {
        guard let browser = SupportedBrowser.browser(for: bundleId),
              browser.engine != .accessibilityOnly,
              let appName = browser.appleScriptAppName else {
            return false
        }

        let escapedApp = Self.escapeAppleScriptString(appName)
        let escapedURL = Self.escapeAppleScriptString(targetURL)
        let script: String
        switch browser.engine {
        case .chromium, .arc:
            script = """
            tell application "\(escapedApp)"
                if (count of windows) is 0 then return false
                set URL of active tab of front window to "\(escapedURL)"
                return true
            end tell
            """
        case .safari, .orion:
            script = """
            tell application "\(escapedApp)"
                if (count of windows) is 0 then return false
                if (count of tabs of front window) is 0 then return false
                set URL of current tab of front window to "\(escapedURL)"
                return true
            end tell
            """
        case .accessibilityOnly:
            return false
        }

        return queue.sync {
            let result = executeBoolScript(script)
            return result
        }
    }

    public func fetchAllTabURLs(bundleId: String) -> [BrowserTabLocation] {
        guard let browser = SupportedBrowser.browser(for: bundleId),
              browser.engine != .accessibilityOnly,
              let appName = browser.appleScriptAppName else {
            return []
        }

        let escapedApp = Self.escapeAppleScriptString(appName)
        let script = """
        set outList to {}
        tell application "\(escapedApp)"
            set wCount to count of windows
            repeat with w from 1 to wCount
                set tCount to count of tabs of window w
                repeat with t from 1 to tCount
                    try
                        set u to URL of tab t of window w
                        if u is not missing value then
                            set end of outList to ((w as text) & "\(fieldSeparator)" & (t as text) & "\(fieldSeparator)" & (u as text))
                        end if
                    end try
                end repeat
            end repeat
        end tell
        set AppleScript's text item delimiters to "\(tabSeparator)"
        set joinedText to outList as text
        set AppleScript's text item delimiters to ""
        return joinedText
        """

        let result = queue.sync {
            executeStringScript(script)
        }

        guard case .url(let joined) = result, !joined.isEmpty else {
            return []
        }

        return joined
            .components(separatedBy: tabSeparator)
            .compactMap { entry -> BrowserTabLocation? in
                let parts = entry.components(separatedBy: fieldSeparator)
                guard parts.count == 3,
                      let w = Int(parts[0]),
                      let t = Int(parts[1]),
                      !parts[2].isEmpty else {
                    return nil
                }
                return BrowserTabLocation(windowIndex: w, tabIndex: t, url: parts[2])
            }
    }

    @discardableResult
    public func redirectTab(bundleId: String, windowIndex: Int, tabIndex: Int, to targetURL: String) -> Bool {
        guard let browser = SupportedBrowser.browser(for: bundleId),
              browser.engine != .accessibilityOnly,
              let appName = browser.appleScriptAppName else {
            return false
        }

        let escapedApp = Self.escapeAppleScriptString(appName)
        let escapedURL = Self.escapeAppleScriptString(targetURL)
        let script = """
        tell application "\(escapedApp)"
            try
                set URL of tab \(tabIndex) of window \(windowIndex) to "\(escapedURL)"
                return true
            on error
                return false
            end try
        end tell
        """

        return queue.sync {
            executeBoolScript(script)
        }
    }

    private func executeStringScript(_ source: String) -> AppleScriptURLResult {
        guard let appleScript = NSAppleScript(source: source) else {
            return .error("Failed to compile script")
        }
        var errorDict: NSDictionary?
        let descriptor = appleScript.executeAndReturnError(&errorDict)
        if let error = errorDict {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            let message = error[NSAppleScript.errorMessage] as? String ?? "Unknown AppleScript error"
            if code == -1743 {
                return .permissionDenied
            }
            if code == -1719 || code == -1728 {
                return .noWindow
            }
            return .error("(\(code)) \(message)")
        }
        let value = descriptor.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if value.isEmpty {
            return .noWindow
        }
        return .url(value)
    }

    private func executeBoolScript(_ source: String) -> Bool {
        guard let appleScript = NSAppleScript(source: source) else {
            return false
        }
        var errorDict: NSDictionary?
        let descriptor = appleScript.executeAndReturnError(&errorDict)
        if errorDict != nil {
            return false
        }
        return descriptor.booleanValue
    }
}

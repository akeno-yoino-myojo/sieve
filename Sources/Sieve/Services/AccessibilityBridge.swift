import Foundation
import ApplicationServices
import AppKit

public final class AccessibilityBridge {
    private let maxDepth = 10
    private let maxNodes = 400
    private let pasteboardLock = NSLock()

    public init() {}

    public static func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public static func promptForPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public static func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    public func readActiveURL(pid: pid_t) -> String? {
        guard Self.isTrusted() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)

        var focusedWindowRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindowRef)
        guard err == .success, let windowElement = focusedWindowRef else {
            return nil
        }

        let window = windowElement as! AXUIElement
        guard let addressBar = findAddressBarElement(in: window) else {
            return nil
        }

        return extractURLValue(from: addressBar)
    }

    @discardableResult
    public func redirectOrCloseTab(pid: pid_t, blockURL: String) -> Bool {
        guard Self.isTrusted() else { return false }

        // Strategy 1: Focus address bar directly via AX and write URL, then press Return
        let appElement = AXUIElementCreateApplication(pid)
        var focusedWindowRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindowRef) == .success,
           let windowElement = focusedWindowRef {
            let window = windowElement as! AXUIElement
            if let addressBar = findAddressBarElement(in: window) {
                let focusErr = AXUIElementSetAttributeValue(addressBar, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                let setErr = AXUIElementSetAttributeValue(addressBar, kAXValueAttribute as CFString, blockURL as CFTypeRef)
                if focusErr == .success && setErr == .success {
                    sendKeyPress(virtualKey: 36, flags: []) // Return
                    return true
                }
            }
        }

        // Strategy 2: Cmd+L -> paste blockURL -> Return (restores previous pasteboard)
        if pasteURLIntoAddressBar(blockURL) {
            return true
        }

        // Strategy 3: Fallback — close violating tab with Cmd+W
        sendKeyPress(virtualKey: 13, flags: .maskCommand) // W
        return true
    }

    private func findAddressBarElement(in root: AXUIElement) -> AXUIElement? {
        var queue: [(element: AXUIElement, depth: Int)] = [(root, 0)]
        var visited = 0
        var fallbackCandidate: AXUIElement?

        while !queue.isEmpty && visited < maxNodes {
            let current = queue.removeFirst()
            visited += 1

            let role = copyStringAttribute(current.element, kAXRoleAttribute)
            if role == kAXTextFieldRole as String || role == kAXComboBoxRole as String {
                if let value = extractURLValue(from: current.element), looksLikeURL(value) {
                    return current.element
                }
                let desc = (copyStringAttribute(current.element, kAXDescriptionAttribute) ?? "").lowercased()
                let title = (copyStringAttribute(current.element, kAXTitleAttribute) ?? "").lowercased()
                let placeholder = (copyStringAttribute(current.element, "AXPlaceholderValue") ?? "").lowercased()
                if desc.contains("address") || desc.contains("url") || desc.contains("search") ||
                    desc.contains("アドレス") || title.contains("url") ||
                    placeholder.contains("search") || placeholder.contains("url") || placeholder.contains("アドレス") {
                    fallbackCandidate = fallbackCandidate ?? current.element
                }
            }

            guard current.depth < maxDepth else { continue }
            var childrenRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current.element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                  let children = childrenRef as? [AXUIElement] else {
                continue
            }

            // Prioritize AXToolbar branches at the front of the BFS queue
            var priorityChildren: [(AXUIElement, Int)] = []
            var normalChildren: [(AXUIElement, Int)] = []
            for child in children {
                let childRole = copyStringAttribute(child, kAXRoleAttribute)
                if childRole == kAXToolbarRole as String || childRole == kAXGroupRole as String {
                    priorityChildren.append((child, current.depth + 1))
                } else {
                    normalChildren.append((child, current.depth + 1))
                }
            }
            queue.insert(contentsOf: priorityChildren, at: 0)
            queue.append(contentsOf: normalChildren)
        }

        return fallbackCandidate
    }

    private func extractURLValue(from element: AXUIElement) -> String? {
        guard let raw = copyStringAttribute(element, kAXValueAttribute) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func copyStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &valueRef) == .success else {
            return nil
        }
        return valueRef as? String
    }

    private func looksLikeURL(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return true
        }
        if lower.contains(".") && !lower.contains(" ") && !lower.hasPrefix(".") {
            return true
        }
        return false
    }

    private func pasteURLIntoAddressBar(_ urlString: String) -> Bool {
        guard pasteboardLock.try() else { return false }

        let pasteboard = NSPasteboard.general
        let previousString = pasteboard.string(forType: .string)
        let previousChangeCount = pasteboard.changeCount

        pasteboard.clearContents()
        pasteboard.setString(urlString, forType: .string)
        let tempChangeCount = pasteboard.changeCount

        // Cmd+L to focus address bar
        sendKeyPress(virtualKey: 37, flags: .maskCommand)
        usleep(60_000)
        // Cmd+V to paste block URL
        sendKeyPress(virtualKey: 9, flags: .maskCommand)
        usleep(40_000)
        // Return to navigate
        sendKeyPress(virtualKey: 36, flags: [])

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.18) { [weak self] in
            defer { self?.pasteboardLock.unlock() }
            if pasteboard.changeCount == tempChangeCount {
                pasteboard.clearContents()
                if let previousString, previousChangeCount >= 0 {
                    pasteboard.setString(previousString, forType: .string)
                }
            }
        }
        return true
    }

    private func sendKeyPress(virtualKey: CGKeyCode, flags: CGEventFlags) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) else {
            return
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}

import AppKit
@preconcurrency import ApplicationServices

@MainActor
protocol ReplacementAccessibility {
    var isTrusted: Bool { get }
    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef?
    func isSettable(_ element: AXUIElement, _ name: String) -> Bool
    func set(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool
}

@MainActor
struct SystemReplacementAccessibility: ReplacementAccessibility {
    var isTrusted: Bool { AXIsProcessTrusted() }
    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
    func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        var result = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &result) == .success && result.boolValue
    }
    func set(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(element, name as CFString, value) == .success
    }
}

/// Retains only the explicitly selected editable element for the current operation.
/// Replacement never falls back to sending Paste into whichever app happens to be frontmost.
@MainActor
final class SelectionReplacementController {
    private struct Target {
        let element: AXUIElement
        let pid: pid_t
        let range: CFRange
        let selected: String
    }
    private struct Undo {
        let target: Target
        let inserted: String
        let expectedDocument: String
    }
    private let accessibility: any ReplacementAccessibility
    init(accessibility: any ReplacementAccessibility = SystemReplacementAccessibility()) {
        self.accessibility = accessibility
    }
    private var target: Target?
    private var undo: Undo?
    var canReplace: Bool { target != nil }
    var canUndo: Bool { undo != nil }
    func clearTarget() { target = nil }

    func capture(expectedText: String, pid: pid_t?) {
        target = nil
        guard accessibility.isTrusted, let pid, pid != ProcessInfo.processInfo.processIdentifier else { return }
        let app = AXUIElementCreateApplication(pid)
        guard let focused = attribute(app, kAXFocusedUIElementAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return }
        var element = unsafeDowncast(focused, to: AXUIElement.self)
        for _ in 0..<6 {
            let role = attribute(element, kAXRoleAttribute) as? String
            let subrole = attribute(element, kAXSubroleAttribute) as? String
            guard subrole != kAXSecureTextFieldSubrole else { return }
            if [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role ?? ""),
               accessibility.isSettable(element, kAXSelectedTextAttribute),
               let selected = attribute(element, kAXSelectedTextAttribute) as? String,
               selected.trimmingCharacters(in: .whitespacesAndNewlines) == expectedText.trimmingCharacters(in: .whitespacesAndNewlines),
               let range = selectedRange(element), range.length > 0 {
                target = Target(element: element, pid: pid, range: range, selected: selected)
                return
            }
            guard let parent = attribute(element, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return }
            element = unsafeDowncast(parent, to: AXUIElement.self)
        }
    }

    func replace(with text: String) -> Bool {
        guard let target, let range = selectedRange(target.element),
              range.location == target.range.location, range.length == target.range.length,
              attribute(target.element, kAXSelectedTextAttribute) as? String == target.selected,
              accessibility.set(target.element, kAXSelectedTextAttribute, text as CFString) else { return false }
        // Only offer our own undo when the host lets us restore an exact range.
        if accessibility.isSettable(target.element, kAXSelectedTextRangeAttribute), let document = attribute(target.element, kAXValueAttribute) as? String {
            undo = Undo(target: target, inserted: text, expectedDocument: document)
        } else { undo = nil }
        self.target = nil
        NSRunningApplication(processIdentifier: target.pid)?.activate()
        return true
    }

    func undoReplacement() -> Bool {
        guard let undo,
              attribute(undo.target.element, kAXValueAttribute) as? String == undo.expectedDocument else { return false }
        var range = CFRange(location: undo.target.range.location, length: (undo.inserted as NSString).length)
        let document = undo.expectedDocument as NSString
        guard range.location >= 0, range.location + range.length <= document.length,
              document.substring(with: NSRange(location: range.location, length: range.length)) == undo.inserted,
              let value = AXValueCreate(.cfRange, &range),
              accessibility.set(undo.target.element, kAXSelectedTextRangeAttribute, value),
              accessibility.set(undo.target.element, kAXSelectedTextAttribute, undo.target.selected as CFString) else { return false }
        self.undo = nil
        NSRunningApplication(processIdentifier: undo.target.pid)?.activate()
        return true
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        accessibility.attribute(element, name)
    }
    private func selectedRange(_ element: AXUIElement) -> CFRange? {
        guard let value = attribute(element, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &range) else { return nil }
        return range
    }
}

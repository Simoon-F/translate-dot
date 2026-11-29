import AppKit
@preconcurrency import ApplicationServices
import XCTest
@testable import TranslateDot

@MainActor
final class SelectionReplacementTests: XCTestCase {
    func testReplacesOriginalSelectionAndCanUndo() {
        let access = MockReplacementAccessibility()
        let controller = SelectionReplacementController(accessibility: access)
        controller.capture(expectedText: "Hello", pid: 999999)
        XCTAssertTrue(controller.canReplace)
        XCTAssertTrue(controller.replace(with: "你好"))
        XCTAssertEqual(access.document, "prefix 你好 suffix")
        XCTAssertFalse(controller.canReplace)
        XCTAssertTrue(controller.canUndo)
        XCTAssertTrue(controller.undoReplacement())
        XCTAssertEqual(access.document, "prefix Hello suffix")
        XCTAssertFalse(controller.canUndo)
    }

    func testChangedSelectionCannotReceiveTranslation() {
        let access = MockReplacementAccessibility()
        let controller = SelectionReplacementController(accessibility: access)
        controller.capture(expectedText: "Hello", pid: 999999)
        access.range = NSRange(location: 0, length: 6)
        XCTAssertFalse(controller.replace(with: "你好"))
        XCTAssertEqual(access.writes, 0)
    }

    func testChangedOriginalCannotReceiveTranslationEvenAtSameRange() {
        let access = MockReplacementAccessibility()
        let controller = SelectionReplacementController(accessibility: access)
        controller.capture(expectedText: "Hello", pid: 999999)
        access.document = "prefix Other suffix"
        XCTAssertFalse(controller.replace(with: "你好"))
        XCTAssertEqual(access.writes, 0)
    }

    func testSecureAndReadOnlyFieldsAreExcluded() {
        let access = MockReplacementAccessibility()
        let controller = SelectionReplacementController(accessibility: access)
        access.secure = true
        controller.capture(expectedText: "Hello", pid: 999999)
        XCTAssertFalse(controller.canReplace)
        access.secure = false
        access.writable = false
        controller.capture(expectedText: "Hello", pid: 999999)
        XCTAssertFalse(controller.canReplace)
        XCTAssertEqual(access.writes, 0)
    }

    func testHostWithoutRangeWritingDoesNotOfferUnsupportedUndo() {
        let access = MockReplacementAccessibility()
        access.rangeWritable = false
        let controller = SelectionReplacementController(accessibility: access)
        controller.capture(expectedText: "Hello", pid: 999999)
        XCTAssertTrue(controller.replace(with: "你好"))
        XCTAssertFalse(controller.canUndo)
        XCTAssertFalse(controller.undoReplacement())
    }

    func testUndoDoesNotOverwriteLaterDocumentEdits() {
        let access = MockReplacementAccessibility()
        let controller = SelectionReplacementController(accessibility: access)
        controller.capture(expectedText: "Hello", pid: 999999)
        XCTAssertTrue(controller.replace(with: "你好"))
        access.document += " edited"
        XCTAssertFalse(controller.undoReplacement())
        XCTAssertEqual(access.document, "prefix 你好 suffix edited")
        XCTAssertEqual(access.writes, 1)
    }

    func testUnicodeRangesAndOriginalWhitespaceAreRestored() {
        let access = MockReplacementAccessibility()
        access.document = "Before 😀你好 After"
        access.range = NSRange(location: 7, length: ("😀你好" as NSString).length)
        let controller = SelectionReplacementController(accessibility: access)
        controller.capture(expectedText: "😀你好", pid: 999999)
        XCTAssertTrue(controller.replace(with: "Hello 👋"))
        XCTAssertTrue(controller.undoReplacement())
        XCTAssertEqual(access.document, "Before 😀你好 After")
    }

    func testClearingTargetAndRevokedPermissionPreventWrites() {
        let access = MockReplacementAccessibility()
        let controller = SelectionReplacementController(accessibility: access)
        controller.capture(expectedText: "Hello", pid: 999999)
        controller.clearTarget()
        XCTAssertFalse(controller.replace(with: "你好"))
        access.isTrusted = false
        controller.capture(expectedText: "Hello", pid: 999999)
        XCTAssertFalse(controller.canReplace)
        XCTAssertEqual(access.writes, 0)
    }
}

@MainActor
private final class MockReplacementAccessibility: ReplacementAccessibility {
    var isTrusted = true
    var secure = false
    var writable = true
    var rangeWritable = true
    var document = "prefix Hello suffix"
    var range = NSRange(location: 7, length: 5)
    var writes = 0
    let element = AXUIElementCreateSystemWide()
    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        switch name {
        case kAXFocusedUIElementAttribute: return self.element
        case kAXRoleAttribute: return kAXTextAreaRole as CFString
        case kAXSubroleAttribute: return secure ? kAXSecureTextFieldSubrole as CFString : nil
        case kAXValueAttribute: return document as CFString
        case kAXSelectedTextAttribute:
            guard range.location + range.length <= (document as NSString).length else { return nil }
            return (document as NSString).substring(with: range) as CFString
        case kAXSelectedTextRangeAttribute:
            var value = CFRange(location: range.location, length: range.length)
            return AXValueCreate(.cfRange, &value)
        default: return nil
        }
    }
    func isSettable(_ element: AXUIElement, _ name: String) -> Bool { writable && (name != kAXSelectedTextRangeAttribute || rangeWritable) }
    func set(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool {
        guard writable else { return false }
        if name == kAXSelectedTextAttribute, let text = value as? String {
            document = (document as NSString).replacingCharacters(in: range, with: text)
            range = NSRange(location: range.location + (text as NSString).length, length: 0)
        } else if name == kAXSelectedTextRangeAttribute {
            var decoded = CFRange()
            guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &decoded) else { return false }
            range = NSRange(location: decoded.location, length: decoded.length)
        } else { return false }
        writes += 1
        return true
    }
}

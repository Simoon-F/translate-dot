import AppKit
import SwiftUI
import XCTest
@preconcurrency import Translation
@testable import TranslateDot

@MainActor
final class WorkflowTests: XCTestCase {
    private func result(_ text: String = "你好") -> TranslationResult {
        TranslationResult(translatedText: text, sourceLanguage: Locale.Language(identifier: "en"), targetLanguage: Locale.Language(identifier: "zh-Hans"))
    }

    func testSessionHistoryIsBoundedDeduplicatedAndCanBeCleared() {
        var history = SessionHistory()
        for index in 0..<30 { history.append(original: "Hello \(index)", result: result(), direction: nil, engine: "Apple") }
        XCTAssertEqual(history.entries.count, 20)
        XCTAssertEqual(history.entries.first?.original, "Hello 29")
        history.append(original: "Hello 12", result: result("更新"), direction: .englishToChinese, engine: "Local")
        XCTAssertEqual(history.entries.count, 20)
        XCTAssertEqual(history.entries.first?.result.translatedText, "更新")
        XCTAssertEqual(history.entries.filter { $0.original == "Hello 12" }.count, 1)
        history.clear()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertTrue(SessionHistory().entries.isEmpty)
    }

    func testHistoryRestorationDoesNotSubmitOrReinsertAndClearsReplacementTarget() {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        viewModel.showSuccess(result(), for: request, sourceLabel: "English", targetLabel: "Chinese")
        guard let entry = viewModel.history.entries.first else { return XCTFail("Missing history") }
        viewModel.setReplacementAvailable(true)
        viewModel.onRetranslate = { _ in XCTFail("History must not submit a network request") }
        viewModel.restoreHistory(entry)
        XCTAssertEqual(viewModel.history.entries.count, 1)
        XCTAssertEqual(viewModel.translationText, "你好")
        XCTAssertFalse(viewModel.canReplaceSelection)
        XCTAssertEqual(viewModel.metrics.requests, 1)
        XCTAssertEqual(viewModel.metrics.successes, 1)
    }

    func testExtractedTextIsCopiedAndCanBeEditedWithoutTranslation() {
        let pasteboard = NSPasteboard(name: .init("TranslateDotTests.\(UUID())"))
        let viewModel = TranslationViewModel(pasteboard: pasteboard)
        viewModel.onManualTranslate = { _ in XCTFail("OCR-only must not translate") }
        viewModel.showRecognizedText("Recognized text")
        XCTAssertEqual(pasteboard.string(forType: .string), "Recognized text")
        XCTAssertEqual(viewModel.activeOriginalText, "Recognized text")
        XCTAssertTrue(viewModel.canSubmitManualInput)
        XCTAssertTrue(viewModel.history.entries.isEmpty)
        XCTAssertEqual(viewModel.metrics.requests, 0)
    }

    func testReplacementIsDisabledUntilEditedOriginalHasBeenTranslated() {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        viewModel.showSuccess(result(), for: request, sourceLabel: "en", targetLabel: "zh")
        viewModel.setReplacementAvailable(true)
        XCTAssertTrue(viewModel.canReplaceCurrentTranslation)
        viewModel.updateDraftOriginal("Edited original")
        XCTAssertFalse(viewModel.canReplaceCurrentTranslation)
        viewModel.updateDraftOriginal(String(repeating: "a", count: TranslationViewModel.maximumEditableCharacterCount + 1))
        XCTAssertFalse(viewModel.canReplaceCurrentTranslation)
    }

    func testCompactModeAppliesToReadingResultsAndExpandsForManualInput() {
        let viewModel = TranslationViewModel()
        viewModel.compactReadingMode = true
        viewModel.showManualInput(hint: "")
        XCTAssertFalse(viewModel.showsCompactResult)
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        XCTAssertFalse(viewModel.showsCompactResult)
        viewModel.showSuccess(result(), for: request, sourceLabel: "en", targetLabel: "zh")
        XCTAssertTrue(viewModel.showsCompactResult)
        viewModel.showManualInput(hint: "")
        XCTAssertFalse(viewModel.showsCompactResult)
    }

    func testSavedCaptureRegionTracksDisplayMovementAndRejectsChangedResolution() {
        let region = SavedCaptureRegion(displayID: 7, selection: CGRect(x: -900, y: 200, width: 300, height: 100),
                                        screenFrame: CGRect(x: -1000, y: 0, width: 1000, height: 800))
        XCTAssertEqual(region.bounds(in: CGRect(x: 1000, y: 500, width: 1000, height: 800)), CGRect(x: 1100, y: 700, width: 300, height: 100))
        XCTAssertNil(region.bounds(in: CGRect(x: 0, y: 0, width: 200, height: 100)))
    }

    func testMetricsExcludeDownloadsAndCountTerminalsOnce() {
        var metrics = SessionMetrics()
        let a = TranslationRequest(text: "A"), b = TranslationRequest(text: "B"), c = TranslationRequest(text: "C")
        metrics.start(a); metrics.start(a)
        metrics.excludePreparationLatency(a)
        metrics.finish(a, succeeded: true); metrics.finish(a, succeeded: false)
        metrics.start(b); metrics.finish(b, succeeded: false)
        metrics.start(c); metrics.cancel(c); metrics.cancel(c)
        XCTAssertEqual(metrics.requests, 3)
        XCTAssertEqual(metrics.successes, 1)
        XCTAssertEqual(metrics.failures, 1)
        XCTAssertEqual(metrics.cancellations, 1)
        XCTAssertTrue(metrics.durations.isEmpty)
    }

    func testNewRequestCancelsPreviousMetricWithoutCountingItAsFailure() {
        let viewModel = TranslationViewModel()
        viewModel.showLoading(for: TranslationRequest(text: "Old"))
        viewModel.showLoading(for: TranslationRequest(text: "New"))
        XCTAssertEqual(viewModel.metrics.requests, 2)
        XCTAssertEqual(viewModel.metrics.cancellations, 1)
        XCTAssertEqual(viewModel.metrics.failures, 0)
    }

    func testNewSettingsDefaultToLocalAppleWithoutAnyBackupService() {
        let name = "TranslateDotTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.backupEngine.enabled)
        XCTAssertFalse(settings.hasSeenReadiness)
        settings.markReadinessSeen()
        XCTAssertTrue(settings.hasSeenReadiness)
        XCTAssertNil(defaults.object(forKey: "api-key"))
    }

    func testInstalledAppleModelTranslatesThroughHost() async throws {
        guard ProcessInfo.processInfo.environment["TRANSLATEDOT_INTEGRATION"] == "1" else {
            throw XCTSkip("Set TRANSLATEDOT_INTEGRATION=1 for installed-model integration")
        }
        let status = await LanguageAvailability().status(from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "zh-Hans"))
        guard status == .installed else { throw XCTSkip("English/Chinese model is not installed") }
        let suite = "TranslateDotTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let viewModel = TranslationViewModel()
        let coordinator = TranslationCoordinator(viewModel: viewModel, settings: AppSettings(defaults: defaults))
        let host = NSHostingView(rootView: AppleTranslationHost(coordinator: coordinator) { Color.clear.frame(width: 200, height: 100) })
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        let finished = expectation(description: "Real Apple translation completed")
        var observedTerminal = false
        let observation = viewModel.$state.sink { state in
            switch state {
            case .success, .failure, .unsupported:
                if !observedTerminal { observedTerminal = true; finished.fulfill() }
            default: break
            }
        }
        defer { coordinator.cancel(); observation.cancel(); window.orderOut(nil) }
        let request = TranslationRequest(text: "Hello world.")
        viewModel.showLoading(for: request)
        await coordinator.submit(request, preferences: QuickTranslationDirection.englishToChinese.preferences).value
        await fulfillment(of: [finished], timeout: 20)
        guard case .success(_, let translated, _, _, _) = viewModel.state else {
            return XCTFail("Installed Apple translation did not succeed: \(viewModel.state)")
        }
        XCTAssertFalse(translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertNotEqual(translated, request.text)
    }

    func testPanelPreviewLayouts() async throws {
        guard ProcessInfo.processInfo.environment["TRANSLATEDOT_RENDER_SNAPSHOTS"] == "1" else {
            throw XCTSkip("Set TRANSLATEDOT_RENDER_SNAPSHOTS=1 for visual QA")
        }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("TranslateDot-previews")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["expanded", "compact", "failure", "failure-narrow", "readiness"] {
            let viewModel = TranslationViewModel()
            let request = TranslationRequest(text: "Read a paragraph, translate it, and continue working without switching apps.")
            viewModel.showLoading(for: request)
            if name == "readiness" { viewModel.showReadiness() }
            else if name.hasPrefix("failure") { viewModel.showFailure("Couldn't identify this short phrase. Select a source language or use a screenshot.", requestID: request.id) }
            else {
                viewModel.showSuccess(result("阅读一段文字，完成翻译，无需切换应用即可继续工作。"), for: request, sourceLabel: "English", targetLabel: "Chinese")
                viewModel.setReplacementAvailable(true)
            }
            viewModel.compactReadingMode = name == "compact"
            let size = name == "compact" ? CGSize(width: 460, height: 300)
                : name == "failure-narrow" ? CGSize(width: 520, height: 500) : CGSize(width: 640, height: 520)
            let hosting = NSHostingView(rootView: TranslationPanelView(viewModel: viewModel).environment(\.locale, Locale(identifier: "zh-Hans")))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            window.orderFront(nil)
            try await Task.sleep(for: .milliseconds(180))
            hosting.layoutSubtreeIfNeeded()
            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return XCTFail("Missing snapshot") }
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent(name + ".png"))
            XCTAssertGreaterThan(data.count, 1000)
            window.orderOut(nil)
        }
        print("Panel previews: \(directory.path)")
    }
}

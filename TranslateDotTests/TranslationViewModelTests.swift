import AVFoundation
import AppKit
import Foundation
import XCTest
@preconcurrency import Translation
@testable import TranslateDot

@MainActor
final class TranslationViewModelTests: XCTestCase {
    func testLoadingToSuccess() async {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        XCTAssertEqual(viewModel.state, .loading(original: "Hello"))

        await viewModel.execute(request: request, sourceLabel: "English", targetLabel: "Chinese") {
            TranslationResult(
                translatedText: "你好",
                sourceLanguage: Locale.Language(identifier: "en"),
                targetLanguage: Locale.Language(identifier: "zh-Hans")
            )
        }

        guard case .success(_, let translated, _, _, _) = viewModel.state else {
            return XCTFail("Expected success")
        }
        XCTAssertEqual(translated, "你好")
        XCTAssertEqual(viewModel.sourceLanguageIdentifier, "en")
        XCTAssertEqual(viewModel.targetLanguageIdentifier, "zh-CN")
    }

    func testChineseSpeechDefaultsToMandarinVoices() {
        XCTAssertEqual(
            TranslationViewModel.speechIdentifier(for: Locale.Language(identifier: "zh-Hans")),
            "zh-CN"
        )
        XCTAssertEqual(
            TranslationViewModel.speechIdentifier(for: Locale.Language(identifier: "zh-Hant")),
            "zh-CN"
        )
        XCTAssertEqual(
            TranslationViewModel.speechIdentifier(for: Locale.Language(identifier: "yue")),
            "zh-CN"
        )
        XCTAssertEqual(
            TranslationViewModel.speechIdentifier(for: Locale.Language(identifier: "zh-HK")),
            "zh-CN"
        )
    }

    func testChineseSpeechPinsTingtingMandarinVoice() {
        let voice = SpeechVoiceResolver.voice(for: "zh-CN")
        XCTAssertEqual(voice?.identifier, SpeechVoiceResolver.mandarinVoiceIdentifier)
        XCTAssertEqual(voice?.language, "zh-CN")
        XCTAssertTrue(SpeechVoiceResolver.requiresPinnedMandarinVoice(for: "zh-CN"))
        XCTAssertTrue(SpeechVoiceResolver.requiresPinnedMandarinVoice(for: "zh-HK"))
        XCTAssertFalse(SpeechVoiceResolver.requiresPinnedMandarinVoice(for: "en"))
        XCTAssertEqual(SpeechVoiceResolver.mandarinVoiceName, "Tingting")
        XCTAssertEqual(SpeechVoiceResolver.sayExecutableURL.path, "/usr/bin/say")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: SpeechVoiceResolver.sayExecutableURL.path))
    }

    func testLoadingToFailure() async {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)

        await viewModel.execute(request: request, sourceLabel: "English", targetLabel: "Chinese") {
            throw TranslationWorkflowError.unsupportedLanguagePair
        }

        XCTAssertEqual(viewModel.state, .failure(message: TranslationWorkflowError.unsupportedLanguagePair.userMessage))
    }

    func testNewRequestCancelsOldRequest() async {
        let viewModel = TranslationViewModel()
        let first = TranslationRequest(text: "First")
        let second = TranslationRequest(text: "Second")
        viewModel.showLoading(for: first)

        let firstTask = Task { @MainActor in
            await viewModel.execute(request: first, sourceLabel: "English", targetLabel: "Chinese") {
                try await Task.sleep(for: .seconds(2))
                return Self.result("旧结果")
            }
        }
        await Task.yield()
        viewModel.showLoading(for: second)
        await viewModel.execute(request: second, sourceLabel: "English", targetLabel: "Chinese") {
            Self.result("新结果")
        }
        await firstTask.value

        guard case .success(_, let translated, _, _, _) = viewModel.state else {
            return XCTFail("Expected latest request to succeed")
        }
        XCTAssertEqual(translated, "新结果")
    }

    func testOldResultCannotOverwriteNewResultEvenWhenOperationIgnoresCancellation() async {
        let viewModel = TranslationViewModel()
        let first = TranslationRequest(text: "First")
        let second = TranslationRequest(text: "Second")
        viewModel.showLoading(for: first)

        let firstTask = Task { @MainActor in
            await viewModel.execute(request: first, sourceLabel: "English", targetLabel: "Chinese") {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { }
                return Self.result("过期结果")
            }
        }
        await Task.yield()
        viewModel.showLoading(for: second)
        await viewModel.execute(request: second, sourceLabel: "English", targetLabel: "Chinese") {
            Self.result("最新结果")
        }
        await firstTask.value

        guard case .success(_, let translated, _, _, _) = viewModel.state else {
            return XCTFail("Expected latest request to remain visible")
        }
        XCTAssertEqual(translated, "最新结果")
    }

    func testCopiesOriginalAndTranslationSeparately() {
        let pasteboard = NSPasteboard(name: .init("TranslateDotTests.\(UUID().uuidString)"))
        let viewModel = TranslationViewModel(pasteboard: pasteboard)
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        viewModel.showSuccess(
            Self.result("你好"),
            for: request,
            sourceLabel: "English",
            targetLabel: "Chinese"
        )

        viewModel.copyOriginal()
        XCTAssertEqual(pasteboard.string(forType: .string), "Hello")
        guard case .success(_, _, _, _, let copiedOriginal) = viewModel.state else {
            return XCTFail("Expected success state")
        }
        XCTAssertEqual(copiedOriginal, .original)

        viewModel.copyTranslation()
        XCTAssertEqual(pasteboard.string(forType: .string), "你好")
        guard case .success(_, _, _, _, let copiedTranslation) = viewModel.state else {
            return XCTFail("Expected success state")
        }
        XCTAssertEqual(copiedTranslation, .translation)
    }

    func testEditedOriginalCanBeRetranslatedAndCopied() {
        let pasteboard = NSPasteboard(name: .init("TranslateDotTests.\(UUID().uuidString)"))
        let viewModel = TranslationViewModel(pasteboard: pasteboard)
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        viewModel.showSuccess(
            Self.result("你好"),
            for: request,
            sourceLabel: "English",
            targetLabel: "Chinese"
        )

        var submittedText: String?
        viewModel.onRetranslate = { submittedText = $0 }
        viewModel.updateDraftOriginal("  Hello, world  ")

        XCTAssertTrue(viewModel.canRetranslate)
        viewModel.copyOriginal()
        XCTAssertEqual(pasteboard.string(forType: .string), "  Hello, world  ")
        viewModel.retranslateDraft()
        XCTAssertEqual(submittedText, "Hello, world")
    }

    func testUnchangedOrOversizedOriginalCannotBeRetranslated() {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        viewModel.showSuccess(
            Self.result("你好"),
            for: request,
            sourceLabel: "English",
            targetLabel: "Chinese"
        )
        XCTAssertFalse(viewModel.canRetranslate)

        viewModel.updateDraftOriginal(String(
            repeating: "a",
            count: TranslationViewModel.maximumEditableCharacterCount + 1
        ))
        XCTAssertTrue(viewModel.isDraftTooLong)
        XCTAssertFalse(viewModel.canRetranslate)
    }

    func testRetranslationKeepsCurrentResultVisibleUntilReplacementArrives() {
        let viewModel = TranslationViewModel()
        let firstRequest = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: firstRequest)
        viewModel.showSuccess(
            Self.result("你好"),
            for: firstRequest,
            sourceLabel: "English",
            targetLabel: "Chinese"
        )
        let visibleState = viewModel.state

        let editedRequest = TranslationRequest(text: "Hello, world")
        viewModel.beginRetranslation(for: editedRequest)
        XCTAssertTrue(viewModel.isRetranslating)
        XCTAssertEqual(viewModel.state, visibleState)
        XCTAssertFalse(viewModel.canRetranslate)

        viewModel.showPreparing(for: editedRequest)
        XCTAssertEqual(viewModel.state, visibleState)

        viewModel.showSuccess(
            Self.result("你好，世界"),
            for: editedRequest,
            sourceLabel: "English",
            targetLabel: "Chinese"
        )
        XCTAssertFalse(viewModel.isRetranslating)
        guard case .success(let original, let translated, _, _, _) = viewModel.state else {
            return XCTFail("Expected replacement result")
        }
        XCTAssertEqual(original, "Hello, world")
        XCTAssertEqual(translated, "你好，世界")
    }

    func testSelectionErrorFallsBackToManualInput() {
        let viewModel = TranslationViewModel()
        viewModel.showLoading(for: TranslationRequest(text: "Hello"))
        viewModel.showSelectionError(.noSelection)

        XCTAssertEqual(
            viewModel.state,
            .manualInput(hint: SelectedTextError.noSelection.userMessage)
        )
        XCTAssertEqual(viewModel.manualInputText, "")
    }

    func testManualInputSubmitsTrimmedTextAndRejectsOversizedInput() {
        let viewModel = TranslationViewModel()
        viewModel.showSelectionError(.noSelection)
        XCTAssertFalse(viewModel.canSubmitManualInput)

        var submittedText: String?
        viewModel.onManualTranslate = { submittedText = $0 }
        viewModel.updateManualInput("  Bonjour le monde  ")
        XCTAssertTrue(viewModel.canSubmitManualInput)
        XCTAssertFalse(viewModel.isManualInputTooLong)
        viewModel.submitManualInput()
        XCTAssertEqual(submittedText, "Bonjour le monde")

        viewModel.updateManualInput(String(
            repeating: "a",
            count: TranslationViewModel.maximumEditableCharacterCount + 1
        ))
        XCTAssertTrue(viewModel.isManualInputTooLong)
        XCTAssertFalse(viewModel.canSubmitManualInput)
        viewModel.submitManualInput()
        XCTAssertEqual(submittedText, "Bonjour le monde")
    }

    func testFailureKeepsOriginalEditableAndAllowsUnchangedRetry() {
        let pasteboard = NSPasteboard(name: .init("TranslateDotTests.\(UUID().uuidString)"))
        let viewModel = TranslationViewModel(pasteboard: pasteboard)
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        viewModel.showFailure("Failed", requestID: request.id)
        var submitted: String?
        viewModel.onRetranslate = { submitted = $0 }

        XCTAssertTrue(viewModel.canRetryCurrentRequest)
        XCTAssertEqual(viewModel.activeOriginalText, "Hello")
        XCTAssertTrue(viewModel.canTranslateFromEditor)
        viewModel.translateFromEditor()
        XCTAssertEqual(submitted, "Hello")
        viewModel.copyOriginal()
        XCTAssertEqual(pasteboard.string(forType: .string), "Hello")

        viewModel.updateActiveOriginalText("  Hello world  ")
        viewModel.translateFromEditor()
        XCTAssertEqual(submitted, "Hello world")
        viewModel.updateActiveOriginalText("")
        XCTAssertFalse(viewModel.canTranslateFromEditor)
        viewModel.updateActiveOriginalText(String(repeating: "a", count: TranslationViewModel.maximumEditableCharacterCount + 1))
        XCTAssertFalse(viewModel.canTranslateFromEditor)
    }

    func testSelectionFailureDoesNotOfferRetryOfAnEarlierRequest() {
        let viewModel = TranslationViewModel()
        viewModel.showLoading(for: TranslationRequest(text: "Old text"))
        viewModel.showSelectionError(.selectedTextUnsupported)
        XCTAssertFalse(viewModel.canRetryCurrentRequest)
        XCTAssertFalse(viewModel.canTranslateFromEditor)
    }

    func testQuickTranslationUsesCurrentEditedTextAndRequestedDirection() {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "Original")
        viewModel.showLoading(for: request)
        viewModel.updateDraftOriginal("  Edited text  ")
        var submitted: String?
        var direction: QuickTranslationDirection?
        viewModel.onQuickTranslate = { submitted = $0; direction = $1 }
        viewModel.quickTranslate(.englishToChinese)
        XCTAssertEqual(submitted, "Edited text")
        XCTAssertEqual(direction, .englishToChinese)
        viewModel.quickTranslate(.chineseToEnglish)
        XCTAssertEqual(direction, .chineseToEnglish)
    }

    func testQuickTranslationWorksFromManualInputAndFailure() {
        let viewModel = TranslationViewModel()
        viewModel.showManualInput(hint: "")
        viewModel.updateManualInput("  你好  ")
        var submitted: String?
        viewModel.onQuickTranslate = { text, _ in submitted = text }
        XCTAssertTrue(viewModel.canQuickTranslate)
        viewModel.quickTranslate(.chineseToEnglish)
        XCTAssertEqual(submitted, "你好")
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        viewModel.showUnsupported("Unsupported", requestID: request.id)
        viewModel.quickTranslate(.englishToChinese)
        XCTAssertEqual(submitted, "Hello")
    }

    func testQuickTranslationRejectsEmptyOversizedAndStaleText() {
        let viewModel = TranslationViewModel()
        viewModel.onQuickTranslate = { _, _ in XCTFail("Must not submit invalid input") }
        viewModel.showManualInput(hint: "")
        XCTAssertFalse(viewModel.canQuickTranslate)
        viewModel.quickTranslate(.englishToChinese)
        viewModel.updateManualInput(String(repeating: "a", count: TranslationViewModel.maximumEditableCharacterCount + 1))
        XCTAssertFalse(viewModel.canQuickTranslate)
        viewModel.quickTranslate(.englishToChinese)
        viewModel.showLoading(for: TranslationRequest(text: "Old text"))
        viewModel.showRecognizingScreenshot()
        XCTAssertFalse(viewModel.canQuickTranslate)
        viewModel.quickTranslate(.chineseToEnglish)
    }

    func testManualLanguageChangeAndNewRequestClearQuickDirection() {
        let viewModel = TranslationViewModel()
        viewModel.showLoading(for: TranslationRequest(text: "Hello"))
        viewModel.setQuickTranslationDirection(.englishToChinese)
        var directionAtRetry: QuickTranslationDirection?
        viewModel.onRetranslate = { _ in directionAtRetry = viewModel.quickTranslationDirection }
        viewModel.retranslateWithCurrentLanguages()
        XCTAssertNil(viewModel.quickTranslationDirection)
        XCTAssertNil(directionAtRetry)
        viewModel.setQuickTranslationDirection(.chineseToEnglish)
        viewModel.showLoading(for: TranslationRequest(text: "New selection"))
        XCTAssertNil(viewModel.quickTranslationDirection)
    }

    private static func result(_ text: String) -> TranslationResult {
        TranslationResult(
            translatedText: text,
            sourceLanguage: Locale.Language(identifier: "en"),
            targetLanguage: Locale.Language(identifier: "zh-Hans")
        )
    }
}

@MainActor
final class TranslationCoordinatorRecoveryTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var settings: AppSettings!

    override func setUp() async throws {
        suite = "TranslateDotTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        settings = AppSettings(defaults: defaults)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testQuickDirectionsOverrideRoutingWithoutChangingSavedPreferences() async {
        settings.sourceLanguageIdentifier = "de"
        settings.targetLanguageIdentifier = "fr"
        let saved = settings.routingPreferences
        for direction in QuickTranslationDirection.allCases {
            let viewModel = TranslationViewModel()
            // Fixed-direction actions do not reverse even for a mismatching input.
            let request = TranslationRequest(text: "Hello")
            viewModel.showLoading(for: request)
            let coordinator = TranslationCoordinator(viewModel: viewModel, settings: settings, checkAvailability: { _, _, _ in .installed })
            await coordinator.submit(request, preferences: direction.preferences).value
            XCTAssertEqual(coordinator.currentWork()?.route.source?.languageCode?.identifier,
                           Locale.Language(identifier: direction.sourceIdentifier).languageCode?.identifier)
            XCTAssertEqual(coordinator.currentWork()?.route.target.languageCode?.identifier,
                           Locale.Language(identifier: direction.targetIdentifier).languageCode?.identifier)
            XCTAssertEqual(settings.routingPreferences, saved)
        }
    }

    func testUnsupportedDetectionFallsBackToInstalledEnglish() async {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "bonjour")
        viewModel.showLoading(for: request)
        var checked: [String?] = []
        let coordinator = TranslationCoordinator(viewModel: viewModel, settings: settings, checkAvailability: { source, _, _ in
            checked.append(source?.languageCode?.identifier)
            return source?.languageCode?.identifier == "en" ? .installed : .unsupported
        })
        await coordinator.submit(request).value
        XCTAssertEqual(checked.first, "fr")
        XCTAssertEqual(coordinator.currentWork()?.route.source?.languageCode?.identifier, "en")
        XCTAssertNotNil(coordinator.configuration)
        XCTAssertEqual(viewModel.state, .loading(original: "bonjour"))
    }

    func testFixedUnsupportedSourceDoesNotFallBack() async {
        settings.sourceLanguageIdentifier = "cy"
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        var checks = 0
        let coordinator = TranslationCoordinator(viewModel: viewModel, settings: settings, checkAvailability: { _, _, _ in
            checks += 1
            return .unsupported
        })
        await coordinator.submit(request).value
        XCTAssertEqual(checks, 1)
        XCTAssertNil(coordinator.currentWork())
        XCTAssertEqual(viewModel.state, .unsupported(message: TranslationWorkflowError.unsupportedLanguagePair.userMessage))
    }

    func testSupportedFallbackStillRequiresExplicitDownload() async {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "bonjour")
        viewModel.showLoading(for: request)
        let coordinator = TranslationCoordinator(viewModel: viewModel, settings: settings, checkAvailability: { source, _, _ in
            source?.languageCode?.identifier == "en" ? .supported : .unsupported
        })
        await coordinator.submit(request).value
        guard case .modelDownloadRequired = viewModel.state else { return XCTFail("Expected download action") }
        XCTAssertNil(coordinator.configuration)
        XCTAssertTrue(coordinator.currentWork()?.needsPreparation == true)
        coordinator.downloadModelForCurrentRequest()
        XCTAssertNotNil(coordinator.configuration)
    }

    func testSameLanguageFamilyIsRejectedBeforeFrameworkCheck() async {
        settings.sourceLanguageIdentifier = "en-GB"
        settings.targetLanguageIdentifier = "en-US"
        settings.automaticallyReverseLanguages = false
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: request)
        let coordinator = TranslationCoordinator(viewModel: viewModel, settings: settings, checkAvailability: { _, _, _ in
            XCTFail("Same-language pair should not reach framework")
            return .installed
        })
        await coordinator.submit(request).value
        XCTAssertEqual(viewModel.state, .failure(message: TranslationWorkflowError.sameLanguage.userMessage))
    }

    func testAllUnsupportedCandidatesStopWithAnEditableFailure() async {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "bonjour")
        viewModel.showLoading(for: request)
        var checks = 0
        let coordinator = TranslationCoordinator(viewModel: viewModel, settings: settings, checkAvailability: { _, _, _ in
            checks += 1
            return .unsupported
        })
        await coordinator.submit(request).value
        XCTAssertGreaterThan(checks, 1)
        XCTAssertLessThanOrEqual(checks, 4)
        XCTAssertNil(coordinator.currentWork())
        XCTAssertNil(coordinator.configuration)
        XCTAssertTrue(viewModel.canTranslateFromEditor)
    }

    func testFrameworkFailureDoesNotTryOtherLanguages() async {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "bonjour")
        viewModel.showLoading(for: request)
        let coordinator = TranslationCoordinator(viewModel: viewModel, settings: settings, checkAvailability: { _, _, _ in .installed })
        await coordinator.submit(request).value
        guard let work = coordinator.currentWork() else { return XCTFail("Expected work") }
        coordinator.translationDidFail(work, failure: .framework)
        XCTAssertNil(coordinator.currentWork())
        XCTAssertNil(coordinator.configuration)
        XCTAssertEqual(viewModel.state, .failure(message: TranslationWorkflowError.frameworkFailure.userMessage))
    }

    func testCancelledDownloadDoesNotTryOtherLanguages() async {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "bonjour")
        viewModel.showLoading(for: request)
        let coordinator = TranslationCoordinator(viewModel: viewModel, settings: settings, checkAvailability: { _, _, _ in .supported })
        await coordinator.submit(request).value
        coordinator.downloadModelForCurrentRequest()
        guard let work = coordinator.currentWork() else { return XCTFail("Expected work") }
        coordinator.translationWasCancelled(work)
        XCTAssertNil(coordinator.currentWork())
        XCTAssertNil(coordinator.configuration)
        XCTAssertTrue(viewModel.canTranslateFromEditor)
    }

    func testOldPreflightCannotReplaceNewRequest() async {
        let viewModel = TranslationViewModel()
        let first = TranslationRequest(text: "bonjour")
        let second = TranslationRequest(text: "Hello")
        viewModel.showLoading(for: first)
        let checkingFirst = expectation(description: "First preflight started")
        var firstCheck: CheckedContinuation<LanguageAvailability.Status, Never>?
        let coordinator = TranslationCoordinator(viewModel: viewModel, settings: settings, checkAvailability: { _, _, text in
            if text == first.text {
                return await withCheckedContinuation { continuation in
                    firstCheck = continuation
                    checkingFirst.fulfill()
                }
            }
            return .installed
        })
        let firstTask = coordinator.submit(first)
        await fulfillment(of: [checkingFirst], timeout: 2)
        viewModel.showLoading(for: second)
        await coordinator.submit(second).value
        firstCheck?.resume(returning: .unsupported)
        await firstTask.value
        XCTAssertEqual(coordinator.currentWork()?.request.id, second.id)
        XCTAssertNotNil(coordinator.configuration)
        XCTAssertEqual(viewModel.state, .loading(original: "Hello"))
    }

    func testRuntimeRecoveryIgnoresCancellationFromReplacedAttempt() async {
        let viewModel = TranslationViewModel()
        let request = TranslationRequest(text: "bonjour")
        viewModel.showLoading(for: request)
        let recovered = expectation(description: "Fallback preflight completed")
        var checks = 0
        let coordinator = TranslationCoordinator(viewModel: viewModel, settings: settings, checkAvailability: { _, _, _ in
            checks += 1
            if checks == 2 { recovered.fulfill() }
            return .installed
        })
        await coordinator.submit(request).value
        guard let first = coordinator.currentWork() else { return XCTFail("Expected first attempt") }
        coordinator.translationDidFail(first, failure: .unsupportedLanguage)
        await fulfillment(of: [recovered], timeout: 2)
        guard let replacement = coordinator.currentWork() else { return XCTFail("Expected recovery attempt") }
        XCTAssertNotEqual(first.id, replacement.id)
        coordinator.translationWasCancelled(first)
        coordinator.translationDidFail(first, failure: .framework)
        XCTAssertEqual(coordinator.currentWork(), replacement)
        XCTAssertNotNil(coordinator.configuration)
    }
}

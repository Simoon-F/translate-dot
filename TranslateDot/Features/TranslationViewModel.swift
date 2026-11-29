import AppKit
import Combine
import Foundation
import os

enum TranslationCopyTarget: Equatable {
    case original
    case translation
}

enum TranslationViewState: Equatable {
    case idle
    case readiness
    case recognizingScreenshot
    case loading(original: String)
    case preparing(original: String)
    case success(original: String, translated: String, source: String, target: String, copied: TranslationCopyTarget?)
    case permissionRequired
    case screenCapturePermissionRequired
    case noSelection(message: String)
    case manualInput(hint: String)
    case unsupported(message: String)
    case failure(message: String)
    case modelDownloadRequired(original: String, sourceLabel: String, targetLabel: String)
}

@MainActor
final class TranslationViewModel: ObservableObject {
    @Published private(set) var state: TranslationViewState = .idle {
        didSet { onPanelLayoutChanged?() }
    }
    @Published var isPinned = false
    @Published var compactReadingMode = false { didSet { onPanelLayoutChanged?() } }
    @Published private(set) var history = SessionHistory()
    @Published private(set) var metrics = SessionMetrics()
    @Published private(set) var engineName = "Apple Translation"
    @Published private(set) var canReplaceSelection = false
    @Published private(set) var canUndoReplacement = false
    @Published private(set) var actionMessage: String?
    @Published private(set) var hasCaptureRegion = false
    private var activeRequest: TranslationRequest?
    @Published private(set) var draftOriginal = ""
    @Published private(set) var manualInputText = ""
    @Published private(set) var isRetranslating = false
    @Published private(set) var quickTranslationDirection: QuickTranslationDirection?
    private(set) var sourceLanguageIdentifier: String?
    private(set) var targetLanguageIdentifier: String?

    static let maximumEditableCharacterCount = AXSelectedTextProvider.maximumCharacterCount

    var onOpenAccessibilitySettings: (() -> Void)?
    var onRetryAccessibility: (() -> Void)?
    var onOpenScreenCaptureSettings: (() -> Void)?
    var onRetryScreenCapture: (() -> Void)?
    var onRetranslate: ((String) -> Void)?
    var onQuickTranslate: ((String, QuickTranslationDirection) -> Void)?
    var onManualTranslate: ((String) -> Void)?
    var onDownloadModel: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onPanelLayoutChanged: (() -> Void)?
    var onShowInput: (() -> Void)?
    var onPasteInput: (() -> Void)?
    var onScreenshot: (() -> Void)?
    var onReadiness: (() -> Void)?
    var onBackupTranslate: (() -> Void)?
    var onBackupSettings: (() -> Void)?
    var onReplaceSelection: (() -> Void)?
    var onUndoReplacement: (() -> Void)?
    var onSelectHistory: ((SessionHistoryEntry) -> Void)?
    var onRepeatCapture: (() -> Void)?

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.simon.translatedot", category: "ViewModel")
    private let pasteboard: NSPasteboard
    private var currentRequestID: UUID?
    private var activeTask: Task<Void, Never>?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    func showLoading(for request: TranslationRequest) {
        activeTask?.cancel()
        if let activeRequest { metrics.cancel(activeRequest) }
        currentRequestID = request.id
        activeRequest = request
        metrics.start(request)
        actionMessage = nil
        canReplaceSelection = false
        engineName = "Apple Translation"
        draftOriginal = request.text
        isRetranslating = false
        quickTranslationDirection = nil
        sourceLanguageIdentifier = nil
        targetLanguageIdentifier = nil
        state = .loading(original: request.text)
        logger.debug("State changed to loading")
    }

    func beginRetranslation(for request: TranslationRequest) {
        guard case .success = state else {
            showLoading(for: request)
            return
        }
        activeTask?.cancel()
        if let activeRequest { metrics.cancel(activeRequest) }
        currentRequestID = request.id
        activeRequest = request
        metrics.start(request)
        actionMessage = nil
        draftOriginal = request.text
        isRetranslating = true
        logger.debug("Retranslation started without replacing the current result")
    }

    func showRecognizingScreenshot() {
        cancelAndResetRequest()
        isRetranslating = false
        state = .recognizingScreenshot
        logger.debug("State changed to screenshot recognition")
    }

    func showPreparing(for request: TranslationRequest) {
        guard currentRequestID == request.id else { return }
        guard !isRetranslating else { return }
        metrics.excludePreparationLatency(request)
        state = .preparing(original: request.text)
        logger.debug("State changed to preparing")
    }

    func execute(
        request: TranslationRequest,
        sourceLabel: String,
        targetLabel: String,
        operation: @escaping @MainActor () async throws -> TranslationResult
    ) async {
        activeTask?.cancel()
        currentRequestID = request.id

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await operation()
                try Task.checkCancellation()
                guard self.currentRequestID == request.id else { return }
                self.showSuccess(result, for: request, sourceLabel: sourceLabel, targetLabel: targetLabel)
            } catch is CancellationError {
                self.logger.debug("Translation request cancelled")
            } catch let error as TranslationWorkflowError {
                guard self.currentRequestID == request.id else { return }
                self.isRetranslating = false
                self.logger.error("Translation workflow error: \(String(describing: error), privacy: .public)")
                self.state = .failure(message: error.userMessage)
            } catch {
                guard self.currentRequestID == request.id else { return }
                self.isRetranslating = false
                self.logger.error("Translation error type: \(String(describing: type(of: error)), privacy: .public)")
                self.state = .failure(message: TranslationWorkflowError.frameworkFailure.userMessage)
            }
        }
        activeTask = task
        await task.value
    }

    func cancelActiveTranslation() {
        activeTask?.cancel()
        activeTask = nil
    }

    func showSuccess(
        _ result: TranslationResult,
        for request: TranslationRequest,
        sourceLabel: String,
        targetLabel: String,
        engine: String = "Apple Translation"
    ) {
        guard currentRequestID == request.id else { return }
        metrics.finish(request, succeeded: true)
        history.append(original: request.text, result: result, direction: quickTranslationDirection, engine: engine)
        engineName = engine
        draftOriginal = request.text
        isRetranslating = false
        let elapsed = request.createdAt.duration(to: .now)
        logger.info("Translation request completed in \(String(describing: elapsed), privacy: .public)")
        sourceLanguageIdentifier = Self.speechIdentifier(for: result.sourceLanguage)
        targetLanguageIdentifier = Self.speechIdentifier(for: result.targetLanguage)
        state = .success(
            original: request.text,
            translated: result.translatedText,
            source: Self.displayName(result.sourceLanguage, fallback: sourceLabel),
            target: Self.displayName(result.targetLanguage, fallback: targetLabel),
            copied: nil
        )
    }

    func showPermissionRequired() {
        cancelAndResetRequest()
        isRetranslating = false
        state = .permissionRequired
    }

    func showScreenCapturePermissionRequired() {
        cancelAndResetRequest()
        isRetranslating = false
        state = .screenCapturePermissionRequired
    }

    func showSelectionError(_ error: SelectedTextError) {
        cancelAndResetRequest()
        isRetranslating = false
        switch error {
        case .permissionRequired:
            state = .permissionRequired
        case .selectedTextUnsupported:
            state = .unsupported(message: error.userMessage)
        default:
            showManualInput(hint: error.userMessage)
        }
    }

    func showNoSelection(message: String) {
        cancelAndResetRequest()
        isRetranslating = false
        state = .noSelection(message: message)
    }

    func showManualInput(hint: String, text: String = "") {
        cancelAndResetRequest()
        isRetranslating = false
        manualInputText = text
        state = .manualInput(hint: hint)
        logger.debug("State changed to manual input")
    }

    func showFailure(_ message: String, requestID: UUID? = nil) {
        if let requestID, currentRequestID != requestID { return }
        if requestID == nil { cancelAndResetRequest() }
        else if let activeRequest { metrics.finish(activeRequest, succeeded: false) }
        isRetranslating = false
        state = .failure(message: message)
    }

    func showUnsupported(_ message: String, requestID: UUID? = nil) {
        if let requestID, currentRequestID != requestID { return }
        if requestID == nil { cancelAndResetRequest() }
        else if let activeRequest { metrics.finish(activeRequest, succeeded: false) }
        isRetranslating = false
        state = .unsupported(message: message)
    }

    /// Shown instead of auto-presenting the system download dialog: the user
    /// explicitly decides whether to download the model or switch languages.
    func showModelDownloadRequired(
        for request: TranslationRequest,
        sourceLabel: String,
        targetLabel: String
    ) {
        guard currentRequestID == request.id else { return }
        metrics.excludePreparationLatency(request)
        draftOriginal = request.text
        isRetranslating = false
        state = .modelDownloadRequired(
            original: request.text,
            sourceLabel: sourceLabel,
            targetLabel: targetLabel
        )
        logger.debug("State changed to model download required")
    }

    func downloadModel() {
        onDownloadModel?()
    }

    func copyOriginal() {
        if isManualEditMode {
            copyManualOriginal()
        } else {
            copy(.original)
        }
    }

    func copyTranslation() {
        copy(.translation)
    }

    var canRetranslate: Bool {
        guard !isRetranslating else { return false }
        let trimmedDraft = draftOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDraft.isEmpty,
              trimmedDraft.count <= Self.maximumEditableCharacterCount else { return false }
        if canRetryCurrentRequest { return true }
        guard case .success(let original, _, _, _, _) = state else { return false }
        let trimmedOriginal = original.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedDraft != trimmedOriginal
    }

    var canRetryCurrentRequest: Bool {
        guard currentRequestID != nil else { return false }
        switch state {
        case .failure, .unsupported: return true
        default: return false
        }
    }

    var isDraftTooLong: Bool {
        draftOriginal.count > Self.maximumEditableCharacterCount
    }

    func updateDraftOriginal(_ text: String) {
        draftOriginal = text
        if case .success(let original, let translated, let source, let target, let copied) = state,
           copied != nil {
            state = .success(
                original: original,
                translated: translated,
                source: source,
                target: target,
                copied: nil
            )
        }
    }

    func retranslateDraft() {
        guard canRetranslate else { return }
        onRetranslate?(draftOriginal.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Retranslates the visible content with the current language settings,
    /// used after the user changes languages directly in the panel.
    func retranslateWithCurrentLanguages() {
        quickTranslationDirection = nil
        if isManualEditMode {
            submitManualInput()
            return
        }
        let text = draftOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        onRetranslate?(text)
    }

    var canQuickTranslate: Bool {
        let text = activeOriginalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= Self.maximumEditableCharacterCount else { return false }
        switch state {
        case .manualInput, .loading, .preparing, .success, .modelDownloadRequired:
            return true
        case .failure, .unsupported:
            return canRetryCurrentRequest
        default:
            return false
        }
    }

    func quickTranslate(_ direction: QuickTranslationDirection) {
        guard canQuickTranslate else { return }
        onQuickTranslate?(activeOriginalText.trimmingCharacters(in: .whitespacesAndNewlines), direction)
    }

    func setQuickTranslationDirection(_ direction: QuickTranslationDirection) {
        quickTranslationDirection = direction
    }

    func updateManualInput(_ text: String) {
        manualInputText = text
    }

    var isManualInputTooLong: Bool {
        manualInputText.count > Self.maximumEditableCharacterCount
    }

    var canSubmitManualInput: Bool {
        !trimmedManualInput.isEmpty && !isManualInputTooLong
    }

    func submitManualInput() {
        guard canSubmitManualInput else { return }
        onManualTranslate?(trimmedManualInput)
    }

    private var trimmedManualInput: String {
        manualInputText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isManualEditMode: Bool {
        if case .manualInput = state { return true }
        return false
    }

    var activeOriginalText: String {
        isManualEditMode ? manualInputText : draftOriginal
    }

    func updateActiveOriginalText(_ text: String) {
        if isManualEditMode {
            updateManualInput(text)
        } else {
            updateDraftOriginal(text)
        }
    }

    var isEditorTextTooLong: Bool {
        isManualEditMode ? isManualInputTooLong : isDraftTooLong
    }

    var editorCharacterCount: Int {
        activeOriginalText.count
    }

    var canTranslateFromEditor: Bool {
        isManualEditMode ? canSubmitManualInput : canRetranslate
    }

    func translateFromEditor() {
        if isManualEditMode {
            submitManualInput()
        } else {
            retranslateDraft()
        }
    }

    var translateButtonTitle: String {
        if case .manualInput = state {
            return L10n.string("panel.translate", defaultValue: "Translate")
        }
        return L10n.string("panel.retranslate", defaultValue: "Translate Again")
    }

    private func copy(_ target: TranslationCopyTarget) {
        if target == .original, canRetryCurrentRequest {
            guard !draftOriginal.isEmpty else { return }
            pasteboard.clearContents()
            pasteboard.setString(draftOriginal, forType: .string)
            return
        }
        guard case .success(let original, let translated, let source, let targetLanguage, _) = state else { return }
        pasteboard.clearContents()
        pasteboard.setString(target == .original ? draftOriginal : translated, forType: .string)
        state = .success(
            original: original,
            translated: translated,
            source: source,
            target: targetLanguage,
            copied: target
        )
    }

    private func copyManualOriginal() {
        guard !manualInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(manualInputText, forType: .string)
    }

    func openAccessibilitySettings() {
        onOpenAccessibilitySettings?()
    }

    func retryAccessibility() {
        onRetryAccessibility?()
    }

    func openScreenCaptureSettings() {
        onOpenScreenCaptureSettings?()
    }

    func retryScreenCapture() {
        onRetryScreenCapture?()
    }

    func dismiss() {
        onDismiss?()
    }

    var hasRecoveryActions: Bool {
        switch state {
        case .failure, .unsupported, .permissionRequired, .screenCapturePermissionRequired, .noSelection, .manualInput, .modelDownloadRequired:
            return true
        default: return false
        }
    }

    var minimumPanelSize: CGSize {
        if showsCompactResult { return CGSize(width: 420, height: 260) }
        return CGSize(width: 520, height: hasRecoveryActions ? 500 : 440)
    }

    var showsCompactResult: Bool {
        if case .success = state { return compactReadingMode }
        return false
    }

    var translationText: String? {
        guard case .success(_, let translated, _, _, _) = state else { return nil }
        return translated
    }

    var canReplaceCurrentTranslation: Bool {
        guard canReplaceSelection, !isRetranslating,
              case .success(let original, _, _, _, _) = state else { return false }
        return draftOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
            == original.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func setReplacementAvailable(_ available: Bool) { canReplaceSelection = available }
    func setUndoAvailable(_ available: Bool) { canUndoReplacement = available }
    func setCaptureRegionAvailable(_ available: Bool) { hasCaptureRegion = available }
    func setActionMessage(_ message: String?) { actionMessage = message }
    func setEngineName(_ name: String) { engineName = name }

    func showReadiness() {
        cancelAndResetRequest()
        isRetranslating = false
        state = .readiness
    }

    func showRecognizedText(_ text: String) {
        showManualInput(hint: L10n.text("ocr.copied", "Text copied. Edit it or translate when needed.", "文字已复制，可编辑后继续翻译。"), text: text)
        copyManualOriginal()
        actionMessage = L10n.text("ocr.copied_short", "Recognized text copied", "识别文字已复制")
    }

    func restoreHistory(_ entry: SessionHistoryEntry) {
        cancelAndResetRequest()
        let request = TranslationRequest(text: entry.original)
        currentRequestID = request.id
        activeRequest = request
        draftOriginal = entry.original
        quickTranslationDirection = entry.direction
        engineName = entry.engine
        sourceLanguageIdentifier = Self.speechIdentifier(for: entry.result.sourceLanguage)
        targetLanguageIdentifier = Self.speechIdentifier(for: entry.result.targetLanguage)
        isRetranslating = false
        state = .success(original: entry.original, translated: entry.result.translatedText,
                         source: Self.displayName(entry.result.sourceLanguage, fallback: ""),
                         target: Self.displayName(entry.result.targetLanguage, fallback: ""), copied: nil)
    }

    func clearHistory() { history.clear() }

    private func cancelAndResetRequest() {
        cancelActiveTranslation()
        if let activeRequest { metrics.cancel(activeRequest) }
        currentRequestID = nil
        activeRequest = nil
        canReplaceSelection = false
        actionMessage = nil
        quickTranslationDirection = nil
        sourceLanguageIdentifier = nil
        targetLanguageIdentifier = nil
    }

    private static func displayName(_ language: Locale.Language, fallback: String) -> String {
        Locale.current.localizedString(forIdentifier: language.minimalIdentifier) ?? fallback
    }

    static func speechIdentifier(for language: Locale.Language) -> String {
        guard LanguageRouter.isChinese(language) else {
            return language.minimalIdentifier
        }
        return "zh-CN"
    }

}

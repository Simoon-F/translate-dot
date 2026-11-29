import Combine
import Foundation
import os
@preconcurrency import Translation

@MainActor
final class TranslationCoordinator: ObservableObject {
    @Published private(set) var configuration: TranslationSession.Configuration?

    struct Work: Sendable, Equatable {
        let id = UUID()
        let request: TranslationRequest
        let route: LanguageRoute
        let needsPreparation: Bool
    }

    enum HostFailure: Sendable, Equatable {
        case unsupportedLanguage
        case modelNotInstalled
        case unableToIdentifyLanguage
        case nothingToTranslate
        case framework
        case unknown
    }

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.simon.translatedot", category: "Translation")
    private let viewModel: TranslationViewModel
    private let settings: AppSettings
    private let router: LanguageRouter
    private let checkAvailability: @MainActor (Locale.Language?, Locale.Language, String) async throws -> LanguageAvailability.Status
    private var remainingRoutes: [LanguageRoute] = []
    private var preflightTask: Task<Void, Never>?
    private var pending: Work?
    private var currentRequestID: UUID?

    init(
        viewModel: TranslationViewModel,
        settings: AppSettings = .shared,
        router: LanguageRouter = LanguageRouter(),
        availability: LanguageAvailability = LanguageAvailability(),
        checkAvailability: (@MainActor (Locale.Language?, Locale.Language, String) async throws -> LanguageAvailability.Status)? = nil
    ) {
        self.viewModel = viewModel
        self.settings = settings
        self.router = router
        self.checkAvailability = checkAvailability ?? { source, target, text in
            if let source { return await availability.status(from: source, to: target) }
            return try await availability.status(for: text, to: target)
        }
    }

    @discardableResult
    func submit(
        _ request: TranslationRequest,
        preferences: LanguageRoutingPreferences? = nil
    ) -> Task<Void, Never> {
        preflightTask?.cancel()
        currentRequestID = request.id
        pending = nil
        remainingRoutes = router.routes(text: request.text, preferences: preferences ?? settings.routingPreferences)
        viewModel.cancelActiveTranslation()

        let task = Task<Void, Never> { @MainActor [weak self] in
            await self?.prepare(request)
        }
        preflightTask = task
        return task
    }

    func cancel() {
        preflightTask?.cancel()
        preflightTask = nil
        pending = nil
        currentRequestID = nil
        remainingRoutes = []
        configuration = nil
        viewModel.cancelActiveTranslation()
    }

    @discardableResult
    func submitBackup(_ request: TranslationRequest, preferences: LanguageRoutingPreferences? = nil,
                      service: BackupTranslationService = BackupTranslationService(), apiKey: String? = nil) -> Task<Void, Never> {
        cancel()
        currentRequestID = request.id
        let route = router.route(text: request.text, preferences: preferences ?? settings.routingPreferences)
        let configuration = settings.backupEngine
        let key = apiKey ?? BackupAPIKeyStore.read()
        viewModel.setEngineName(configuration.isLocal
            ? L10n.text("backup.local_name", "Local backup engine", "本地备用引擎")
            : L10n.text("backup.remote_name", "Remote backup engine", "远程备用引擎"))
        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            do {
                if let source = route.source, LanguageRouter.sameLanguageFamily(source, route.target) {
                    throw TranslationWorkflowError.sameLanguage
                }
                let result = try await service.translate(text: request.text, route: route, configuration: configuration, apiKey: key)
                try Task.checkCancellation()
                guard currentRequestID == request.id else { return }
                viewModel.showSuccess(result, for: request,
                                      sourceLabel: route.source.map(Self.displayName(for:)) ?? "Auto",
                                      targetLabel: Self.displayName(for: route.target), engine: viewModel.engineName)
            } catch {
                guard !Task.isCancelled, currentRequestID == request.id else { return }
                let message = (error as? TranslationWorkflowError)?.userMessage ?? error.localizedDescription
                viewModel.showFailure(message, requestID: request.id)
            }
        }
        preflightTask = task
        return task
    }

    private func prepare(_ request: TranslationRequest) async {
        do {
            while !remainingRoutes.isEmpty {
                try Task.checkCancellation()
                guard currentRequestID == request.id else { return }
                let route = remainingRoutes.removeFirst()
                logger.info(
                    "Translation route source=\(route.source?.minimalIdentifier ?? "auto", privacy: .public) target=\(route.target.minimalIdentifier, privacy: .public)"
                )
                if let source = route.source, LanguageRouter.sameLanguageFamily(source, route.target) {
                    // Changing the source must not silently change an explicit
                    // same-language request into a different translation.
                    throw TranslationWorkflowError.sameLanguage
                }
                let status: LanguageAvailability.Status
                do {
                    status = try await checkAvailability(route.source, route.target, request.text)
                } catch let error as TranslationError where
                    TranslationError.unableToIdentifyLanguage ~= error
                    || TranslationError.unsupportedSourceLanguage ~= error
                    || TranslationError.unsupportedLanguagePairing ~= error {
                    continue
                }
                try Task.checkCancellation()
                guard currentRequestID == request.id else { return }
                guard status != .unsupported else { continue }

                pending = Work(
                    request: request,
                    route: route,
                    needsPreparation: status == .supported
                )
                if status == .supported {
                    // Do not auto-present the system download dialog: ask first and
                    // let the user switch languages or download explicitly.
                    viewModel.showModelDownloadRequired(
                        for: request,
                        sourceLabel: route.source.map(Self.displayName(for:)) ?? L10n.string(
                            "language.auto_detect",
                            defaultValue: "Auto-detect"
                        ),
                        targetLabel: Self.displayName(for: route.target)
                    )
                } else {
                    triggerTranslation(for: route)
                }
                return
            }
            throw TranslationWorkflowError.unsupportedLanguagePair
        } catch is CancellationError {
            logger.debug("Translation preflight cancelled")
        } catch let error as TranslationWorkflowError {
            guard currentRequestID == request.id else { return }
            logger.error("Translation preflight error: \(String(describing: error), privacy: .public)")
            if error == .unsupportedLanguagePair {
                viewModel.showUnsupported(error.userMessage, requestID: request.id)
            } else {
                viewModel.showFailure(error.userMessage, requestID: request.id)
            }
        } catch {
            guard currentRequestID == request.id else { return }
            logger.error("Translation preflight error type: \(String(describing: type(of: error)), privacy: .public)")
            viewModel.showFailure(TranslationWorkflowError.frameworkFailure.userMessage, requestID: request.id)
        }
    }

    private func triggerTranslation(for route: LanguageRoute) {
        if var existing = configuration,
           existing.source == route.source,
           existing.target == route.target {
            existing.invalidate()
            configuration = existing
        } else {
            configuration = TranslationSession.Configuration(source: route.source, target: route.target)
        }
    }

    func currentWork() -> Work? {
        guard let pending, pending.request.id == currentRequestID else { return nil }
        return pending
    }

    /// Presents the system download dialog on explicit user request
    /// (the "Download Language Model" button in the panel).
    func downloadModelForCurrentRequest() {
        guard let pending, pending.request.id == currentRequestID else { return }
        logger.info("User requested model download source=\(pending.route.source?.minimalIdentifier ?? "auto", privacy: .public) target=\(pending.route.target.minimalIdentifier, privacy: .public)")
        triggerTranslation(for: pending.route)
    }

    func translationWillPrepare(_ work: Work) {
        guard work.request.id == currentRequestID, pending == work else { return }
        viewModel.showPreparing(for: work.request)
    }

    func translationDidComplete(_ work: Work, response: TranslationSession.Response) {
        guard work.request.id == currentRequestID, pending == work else { return }
        pending = nil
        let translated = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !translated.isEmpty else {
            viewModel.showFailure(TranslationWorkflowError.emptyResult.userMessage, requestID: work.request.id)
            return
        }
        viewModel.showSuccess(
            TranslationResult(
                translatedText: response.targetText,
                sourceLanguage: response.sourceLanguage,
                targetLanguage: response.targetLanguage
            ),
            for: work.request,
            sourceLabel: work.route.source.map(Self.displayName(for:)) ?? L10n.string(
                "language.auto_detect",
                defaultValue: "Auto-detect"
            ),
            targetLabel: Self.displayName(for: work.route.target)
        )
    }

    func translationDidFail(_ work: Work, failure: HostFailure) {
        guard work.request.id == currentRequestID, pending == work else { return }
        if (failure == .unsupportedLanguage || failure == .unableToIdentifyLanguage),
           !remainingRoutes.isEmpty {
            // A new attempt has its own Work identity. Cancellation or completion
            // from the replaced session cannot clear the replacement request.
            configuration = nil
            pending = nil
            preflightTask = Task { @MainActor [weak self] in
                await self?.prepare(work.request)
            }
            return
        }
        // Any terminal failure ends the translation task; without clearing the
        // configuration SwiftUI re-runs it and may re-present the download sheet.
        configuration = nil
        // The framework re-runs the translation task after invalidation; with no
        // pending work the re-run is a no-op instead of re-prompting a download.
        pending = nil
        switch failure {
        case .modelNotInstalled:
            logger.error("Translation framework error type: modelNotInstalled")
            viewModel.showFailure(
                L10n.string(
                    "error.model_not_installed",
                    defaultValue: "The language model for this pair isn't downloaded yet. Pick another language above, or try again to download it."
                ),
                requestID: work.request.id
            )
            return
        case .unsupportedLanguage:
            logger.error("Translation framework error type: unsupportedLanguage")
            viewModel.showUnsupported(TranslationWorkflowError.unsupportedLanguagePair.userMessage, requestID: work.request.id)
            return
        case .unableToIdentifyLanguage:
            logger.error("Translation framework error type: unableToIdentifyLanguage")
            viewModel.showFailure(
                L10n.string(
                    "error.unable_identify_language",
                    defaultValue: "Couldn't reliably identify the source language. Select a longer passage and try again."
                ),
                requestID: work.request.id
            )
            return
        case .nothingToTranslate:
            logger.error("Translation framework error type: nothingToTranslate")
            viewModel.showFailure(
                L10n.string("error.nothing_to_translate", defaultValue: "The selected text contains nothing to translate."),
                requestID: work.request.id
            )
            return
        case .framework:
            logger.error("Translation framework error type: frameworkFailure")
        case .unknown:
            logger.error("Translation failed with an unknown error type")
        }
        viewModel.showFailure(TranslationWorkflowError.frameworkFailure.userMessage, requestID: work.request.id)
    }

    func translationWasCancelled(_ work: Work) {
        guard work.request.id == currentRequestID, pending == work else { return }
        logger.debug("Translation host task cancelled")
        // Clearing the configuration stops SwiftUI's translation task so the
        // system model-download sheet is not presented again after the user
        // dismisses it (e.g. with Esc). The failure view keeps the language
        // bar visible so another installed language can be chosen instead.
        configuration = nil
        // Same as translationDidFail: without this, the framework-triggered
        // task re-run after the sheet is dismissed would present it again.
        pending = nil
        viewModel.showFailure(
            L10n.string(
                "error.model_download_cancelled",
                defaultValue: "The language model download was cancelled. Pick another language above, or translate again to download the model."
            ),
            requestID: work.request.id
        )
    }

    private static func displayName(for language: Locale.Language) -> String {
        let identifier = language.minimalIdentifier
        return Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}

import SwiftUI
@preconcurrency import Translation

/// A long-lived host view owns every TranslationSession through `translationTask`.
/// The non-Sendable session never leaves the framework-provided task closure.
struct AppleTranslationHost<Content: View>: View {
    @ObservedObject var coordinator: TranslationCoordinator
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .translationTask(coordinator.configuration) { session in
                guard let work = coordinator.currentWork() else { return }
                // SwiftUI may still be winding down the previous configuration
                // while the coordinator has already queued another route.
                guard session.sourceLanguage == work.route.source,
                      session.targetLanguage == work.route.target else { return }

                if work.needsPreparation {
                    coordinator.translationWillPrepare(work)
                }

                do {
                    try Task.checkCancellation()
                    if work.needsPreparation {
                        try await session.prepareTranslation()
                    }
                    try Task.checkCancellation()
                    let response = try await session.translate(work.request.text)
                    try Task.checkCancellation()
                    coordinator.translationDidComplete(work, response: response)
                } catch is CancellationError {
                    coordinator.translationWasCancelled(work)
                } catch let error as TranslationError {
                    if #available(macOS 26.0, *) {
                        if TranslationError.alreadyCancelled ~= error {
                            // The user dismissed the system model-download sheet.
                            coordinator.translationWasCancelled(work)
                            return
                        }
                    }

                    let failure: TranslationCoordinator.HostFailure
                    if TranslationError.unsupportedSourceLanguage ~= error
                        || TranslationError.unsupportedTargetLanguage ~= error
                        || TranslationError.unsupportedLanguagePairing ~= error {
                        failure = .unsupportedLanguage
                    } else if TranslationError.unableToIdentifyLanguage ~= error {
                        failure = .unableToIdentifyLanguage
                    } else if TranslationError.nothingToTranslate ~= error {
                        failure = .nothingToTranslate
                    } else if #available(macOS 26.0, *),
                              TranslationError.notInstalled ~= error {
                        failure = .modelNotInstalled
                    } else {
                        failure = .framework
                    }
                    coordinator.translationDidFail(work, failure: failure)
                } catch {
                    coordinator.translationDidFail(work, failure: .unknown)
                }
            }
    }
}

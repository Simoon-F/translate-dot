import AVFoundation
import os
import SwiftUI

struct TranslationPanelContent: View {
    @ObservedObject var viewModel: TranslationViewModel
    var source: String?
    var target: String?
    var translated: String?
    var statusMessage: String?
    var hint: String?
    var errorTitle: String?
    var errorMessage: String?
    @StateObject private var speechController = TextSpeechController()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LanguageRouteBar(
                viewModel: viewModel,
                source: source ?? (AppSettings.shared.sourceLanguageIdentifier.isEmpty
                    ? L10n.string("language.auto_detect", defaultValue: "Auto-detect")
                    : AppSettings.shared.languageDisplayName(for: AppSettings.shared.sourceLanguageIdentifier)),
                target: target ?? AppSettings.shared.languageDisplayName(
                    for: AppSettings.shared.targetLanguageIdentifier
                ),
                settings: AppSettings.shared,
                onLanguageChanged: { viewModel.retranslateWithCurrentLanguages() }
            )
            Divider().opacity(0.45)
            if !viewModel.showsCompactResult {
                OriginalEditorCard(
                    viewModel: viewModel,
                    hint: hint,
                    speechController: speechController
                )
                Divider().opacity(0.45)
            }
            TranslationResultCard(
                viewModel: viewModel,
                translated: translated,
                statusMessage: statusMessage,
                errorTitle: errorTitle,
                errorMessage: errorMessage,
                speechController: speechController
            )
            .frame(minHeight: 120, maxHeight: .infinity)
        }
        .onDisappear {
            speechController.stop()
        }
    }
}

struct LanguageRouteBar: View {
    @ObservedObject var viewModel: TranslationViewModel
    let source: String
    let target: String
    @ObservedObject var settings: AppSettings
    let onLanguageChanged: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "globe.asia.australia.fill")
                .foregroundStyle(.tint)
            LanguagePickerMenu(
                selection: Binding(
                    get: { viewModel.quickTranslationDirection?.sourceIdentifier ?? settings.sourceLanguageIdentifier },
                    set: { identifier in
                        let current = viewModel.quickTranslationDirection?.sourceIdentifier ?? settings.sourceLanguageIdentifier
                        guard identifier != current else { return }
                        if let direction = viewModel.quickTranslationDirection {
                            settings.targetLanguageIdentifier = direction.targetIdentifier
                        }
                        settings.sourceLanguageIdentifier = identifier
                        onLanguageChanged()
                    }
                ),
                label: viewModel.quickTranslationDirection.map {
                    settings.languageDisplayName(for: $0.sourceIdentifier)
                } ?? source,
                options: settings.supportedLanguageIdentifiers,
                displayName: { settings.languageDisplayName(for: $0) },
                includesAutoDetect: true,
                helpText: L10n.string("panel.choose_source_language", defaultValue: "Choose Source Language")
            )
            Image(systemName: "arrow.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
            LanguagePickerMenu(
                selection: Binding(
                    get: { viewModel.quickTranslationDirection?.targetIdentifier ?? settings.targetLanguageIdentifier },
                    set: { identifier in
                        let current = viewModel.quickTranslationDirection?.targetIdentifier ?? settings.targetLanguageIdentifier
                        guard identifier != current else { return }
                        if let direction = viewModel.quickTranslationDirection {
                            settings.sourceLanguageIdentifier = direction.sourceIdentifier
                        }
                        settings.targetLanguageIdentifier = identifier
                        onLanguageChanged()
                    }
                ),
                label: viewModel.quickTranslationDirection.map {
                    settings.languageDisplayName(for: $0.targetIdentifier)
                } ?? target,
                options: settings.supportedLanguageIdentifiers,
                displayName: { settings.languageDisplayName(for: $0) },
                includesAutoDetect: false,
                helpText: L10n.string("panel.choose_target_language", defaultValue: "Choose Target Language")
            )
            Spacer()
            ForEach(QuickTranslationDirection.allCases, id: \.self) { direction in
                Button(direction.title) {
                    viewModel.quickTranslate(direction)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(viewModel.quickTranslationDirection == direction ? Color.accentColor : Color.secondary)
                .keyboardShortcut(KeyEquivalent(direction.shortcut), modifiers: .command)
                .help("\(direction.title) (⌘\(String(direction.shortcut)))")
                .disabled(!viewModel.canQuickTranslate)
                .fixedSize()
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 20)
        .frame(height: 44)
        .background(Color.primary.opacity(0.018))
    }
}

/// A compact language selector shown in the panel header. Choosing a language
/// updates the persisted settings so the same pair is used next time.
private struct LanguagePickerMenu: View {
    @Binding var selection: String
    let label: String
    let options: [String]
    let displayName: (String) -> String
    var includesAutoDetect: Bool = false
    let helpText: String

    var body: some View {
        Menu {
            Picker(selection: $selection) {
                if includesAutoDetect {
                    Text(L10n.string("language.auto_detect", defaultValue: "Auto-detect"))
                        .tag("")
                }
                ForEach(options, id: \.self) { identifier in
                    Text(displayName(identifier))
                        .tag(identifier)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 3) {
                Text(label)
                    .lineLimit(1)
                    .fontWeight(.medium)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .help(helpText)
        .accessibilityLabel(label)
    }
}

private struct OriginalEditorCard: View {
    @ObservedObject var viewModel: TranslationViewModel
    let hint: String?
    @ObservedObject var speechController: TextSpeechController
    @FocusState private var isEditorFocused: Bool

    private var originalIsEmpty: Bool {
        viewModel.activeOriginalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            editor
            footer
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .onAppear {
            guard viewModel.isManualEditMode else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isEditorFocused = true
            }
        }
    }

    private var header: some View {
        HStack {
            Label(L10n.string("panel.original", defaultValue: "Original"), systemImage: "pencil.line")
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            SpeechActionButton(
                title: speechController.activeTarget == .original
                    ? L10n.string("panel.stop_reading", defaultValue: "Stop Reading")
                    : L10n.string("panel.read_original", defaultValue: "Read Original"),
                isSpeaking: speechController.activeTarget == .original,
                isDisabled: originalIsEmpty,
                action: {
                    speechController.toggle(
                        target: .original,
                        text: viewModel.activeOriginalText,
                        languageIdentifier: viewModel.sourceLanguageIdentifier
                    )
                }
            )
            PanelActionButton(
                title: isOriginalCopied
                    ? L10n.string("panel.copied", defaultValue: "Copied")
                    : L10n.string("panel.copy_original", defaultValue: "Copy Original"),
                systemImage: isOriginalCopied ? "checkmark" : "doc.on.doc",
                isConfirmed: isOriginalCopied,
                isDisabled: originalIsEmpty,
                action: { viewModel.copyOriginal() }
            )
        }
    }

    private var editor: some View {
        TextField(
            L10n.string(
                "panel.manual_input_placeholder",
                defaultValue: "Enter or paste the text to translate…"
            ),
            text: Binding(
                get: { viewModel.activeOriginalText },
                set: { value in viewModel.updateActiveOriginalText(value) }
            ),
            axis: .vertical
        )
        .font(.system(size: 13))
        .lineSpacing(2)
        .lineLimit(4...6)
        .textFieldStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.028), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(editorBorderColor, lineWidth: 1)
        }
        .frame(height: 98)
        .focused($isEditorFocused)
        .disabled(viewModel.isRetranslating)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(hint ?? L10n.string(
                "panel.edit_hint",
                defaultValue: "Edit the original, then translate again."
            ))
            .font(.system(size: 12))
            .lineLimit(1)
            .foregroundStyle(viewModel.isEditorTextTooLong ? Color.red : Color.secondary)
            Spacer()
            Text("\(viewModel.editorCharacterCount) / \(TranslationViewModel.maximumEditableCharacterCount)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(viewModel.isEditorTextTooLong ? Color.red : Color.secondary.opacity(0.75))
            Button {
                viewModel.translateFromEditor()
            } label: {
                if viewModel.isRetranslating {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 16, height: 16)
                } else {
                    Label(
                        viewModel.translateButtonTitle,
                        systemImage: viewModel.isManualEditMode ? "arrow.right.circle.fill" : "arrow.clockwise"
                    )
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .font(.system(size: 12, weight: .medium))
            .disabled(!viewModel.canTranslateFromEditor)
            .keyboardShortcut(.return, modifiers: [.command])
        }
    }

    private var editorBorderColor: Color {
        if viewModel.isEditorTextTooLong { return Color.red.opacity(0.8) }
        return isEditorFocused ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.10)
    }

    private var isOriginalCopied: Bool {
        if case .success(_, _, _, _, let copied) = viewModel.state, copied == .original { return true }
        return false
    }
}

private struct TranslationResultCard: View {
    @ObservedObject var viewModel: TranslationViewModel
    let translated: String?
    let statusMessage: String?
    let errorTitle: String?
    let errorMessage: String?
    @ObservedObject var speechController: TextSpeechController

    private var isTranslationCopied: Bool {
        if case .success(_, _, _, _, let copied) = viewModel.state, copied == .translation { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    L10n.string("panel.translation", defaultValue: "Translation"),
                    systemImage: "character.bubble"
                )
                .font(.system(size: 12, weight: .semibold))
                Spacer()
                SpeechActionButton(
                    title: speechController.activeTarget == .translation
                        ? L10n.string("panel.stop_reading", defaultValue: "Stop Reading")
                        : L10n.string("panel.read_translation", defaultValue: "Read Translation"),
                    isSpeaking: speechController.activeTarget == .translation,
                    isDisabled: translated?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true,
                    action: {
                        guard let translated else { return }
                        speechController.toggle(
                            target: .translation,
                            text: translated,
                            languageIdentifier: viewModel.targetLanguageIdentifier
                        )
                    }
                )
                PanelActionButton(
                    title: isTranslationCopied
                        ? L10n.string("panel.copied", defaultValue: "Copied")
                        : L10n.string("panel.copy_translation", defaultValue: "Copy Translation"),
                    systemImage: isTranslationCopied ? "checkmark" : "doc.on.doc",
                    isConfirmed: isTranslationCopied,
                    isDisabled: translated == nil,
                    action: { viewModel.copyTranslation() }
                )
                .keyboardShortcut("c", modifiers: [.command, .shift])
            }
            if viewModel.isRetranslating {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.text("panel.retranslating", "Updating translation…", "正在更新译文…")).foregroundStyle(.secondary)
                }
            }
            if let errorMessage {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(errorTitle ?? L10n.string("panel.failure_title", defaultValue: "Translation Incomplete"),
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 13, weight: .semibold))
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let translated {
                ScrollView {
                    Text(translated)
                        .font(.system(size: 14))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 8)
                }
            } else if let statusMessage {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(statusMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.top, 4)
            } else {
                Text(L10n.string(
                    "panel.translation_placeholder",
                    defaultValue: "The translation will appear here."
                ))
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
            }
            if translated != nil {
                HStack(spacing: 8) {
                    Text(viewModel.engineName).font(.system(size: 10)).foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                    if viewModel.canReplaceSelection {
                        Button(L10n.text("replace.action", "Replace original", "替换原文")) { viewModel.onReplaceSelection?() }
                            .disabled(!viewModel.canReplaceCurrentTranslation)
                            .keyboardShortcut(.return, modifiers: [.command, .shift])
                    }
                    if viewModel.canUndoReplacement {
                        Button(L10n.text("replace.undo", "Undo replacement", "撤销回填")) { viewModel.onUndoReplacement?() }
                            .keyboardShortcut("z", modifiers: [.command, .option])
                    }
                    if AppSettings.shared.backupEngine.isReady {
                        BackupTranslateButton(viewModel: viewModel)
                    }
                }
                .font(.system(size: 11)).buttonStyle(.bordered)
                .padding(.trailing, 14)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color.accentColor.opacity(0.028))
    }
}

struct PanelCard<Content: View>: View {
    let tinted: Bool
    private let content: Content

    init(tinted: Bool = false, @ViewBuilder content: () -> Content) {
        self.tinted = tinted
        self.content = content()
    }

    var body: some View {
        content.panelCard(tinted: tinted)
    }
}

private struct PanelCardModifier: ViewModifier {
    let tinted: Bool

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(16)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            }
    }

    private var backgroundColor: Color {
        tinted ? Color.accentColor.opacity(0.045) : Color.primary.opacity(0.025)
    }

    private var borderColor: Color {
        tinted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.07)
    }
}

private extension View {
    func panelCard(tinted: Bool = false) -> some View {
        modifier(PanelCardModifier(tinted: tinted))
    }
}

private struct PanelActionButton: View {
    let title: String
    let systemImage: String
    var isConfirmed: Bool
    var isDisabled: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            isConfirmed
                                ? Color.green.opacity(0.12)
                                : Color.primary.opacity(isHovering ? 0.075 : 0)
                        )
                }
                .foregroundStyle(isConfirmed ? Color.green : Color.primary)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
    }
}

private enum SpeechTarget: Equatable {
    case original
    case translation
}

@MainActor
private final class TextSpeechController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var activeTarget: SpeechTarget?

    private let synthesizer = AVSpeechSynthesizer()
    private var mandarinProcess: Process?
    private var mandarinProcessIdentifier: UUID?
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.simon.translatedot",
        category: "Speech"
    )
    private var activeUtteranceIdentifier: ObjectIdentifier?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggle(target: SpeechTarget, text: String, languageIdentifier: String?) {
        if activeTarget == target {
            stop()
            return
        }

        stop()

        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }

        if SpeechVoiceResolver.requiresPinnedMandarinVoice(for: languageIdentifier),
           startMandarinSpeech(trimmedText) {
            activeTarget = target
            activeUtteranceIdentifier = nil
            logger.info(
                "Speech engine=say selectedLanguage=zh-CN selectedName=\(SpeechVoiceResolver.mandarinVoiceName, privacy: .public)"
            )
            return
        }

        let utterance = AVSpeechUtterance(string: trimmedText)
        if let voice = SpeechVoiceResolver.voice(for: languageIdentifier) {
            utterance.voice = voice
            logger.info(
                "Speech voice requested=\(languageIdentifier ?? "system", privacy: .public) selectedLanguage=\(voice.language, privacy: .public) selectedName=\(voice.name, privacy: .public) selectedIdentifier=\(voice.identifier, privacy: .public)"
            )
        } else {
            logger.error("No speech voice found for \(languageIdentifier ?? "system", privacy: .public)")
        }
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate

        activeTarget = target
        activeUtteranceIdentifier = ObjectIdentifier(utterance)
        synthesizer.speak(utterance)
    }

    func stop() {
        activeTarget = nil
        activeUtteranceIdentifier = nil
        mandarinProcessIdentifier = nil
        if mandarinProcess?.isRunning == true {
            mandarinProcess?.terminate()
        }
        mandarinProcess = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func startMandarinSpeech(_ text: String) -> Bool {
        let process = Process()
        let inputPipe = Pipe()
        let processIdentifier = UUID()
        process.executableURL = SpeechVoiceResolver.sayExecutableURL
        process.arguments = ["-v", SpeechVoiceResolver.mandarinVoiceName]
        process.standardInput = inputPipe
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard self?.mandarinProcessIdentifier == processIdentifier else { return }
                self?.mandarinProcess = nil
                self?.mandarinProcessIdentifier = nil
                self?.activeTarget = nil
            }
        }

        do {
            try process.run()
            mandarinProcess = process
            mandarinProcessIdentifier = processIdentifier
            inputPipe.fileHandleForWriting.write(Data(text.utf8))
            try inputPipe.fileHandleForWriting.close()
            return true
        } catch {
            logger.error("Unable to launch pinned Mandarin voice: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        finishIfActive(utterance)
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        finishIfActive(utterance)
    }

    nonisolated private func finishIfActive(_ utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard self?.activeUtteranceIdentifier == identifier else { return }
            self?.activeTarget = nil
            self?.activeUtteranceIdentifier = nil
        }
    }

}

enum SpeechVoiceResolver {
    static let mandarinVoiceIdentifier = "com.apple.voice.compact.zh-CN.Tingting"
    static let mandarinVoiceName = "Tingting"
    static let sayExecutableURL = URL(fileURLWithPath: "/usr/bin/say")

    private static let mandarinFallbackIdentifiers = [
        mandarinVoiceIdentifier,
        "com.apple.ttsbundle.siri_yushu_zh-CN_compact",
        "com.apple.ttsbundle.siri_limu_zh-CN_compact"
    ]

    static func voice(for languageIdentifier: String?) -> AVSpeechSynthesisVoice? {
        guard let languageIdentifier else { return nil }

        if LanguageRouter.isChinese(Locale.Language(identifier: languageIdentifier)) {
            for identifier in mandarinFallbackIdentifiers {
                if let voice = AVSpeechSynthesisVoice(identifier: identifier) {
                    return voice
                }
            }
            if let installedMandarinVoice = AVSpeechSynthesisVoice.speechVoices().first(where: {
                $0.language.caseInsensitiveCompare("zh-CN") == .orderedSame
            }) {
                return installedMandarinVoice
            }
            return AVSpeechSynthesisVoice(language: "zh-CN")
        }

        if let exactVoice = AVSpeechSynthesisVoice(language: languageIdentifier) {
            return exactVoice
        }
        guard let languageCode = Locale.Language(identifier: languageIdentifier).languageCode?.identifier else {
            return nil
        }
        return AVSpeechSynthesisVoice(language: languageCode)
    }

    static func requiresPinnedMandarinVoice(for languageIdentifier: String?) -> Bool {
        guard let languageIdentifier else { return false }
        return LanguageRouter.isChinese(Locale.Language(identifier: languageIdentifier))
    }
}

private struct SpeechActionButton: View {
    let title: String
    let isSpeaking: Bool
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isSpeaking ? "stop.fill" : "speaker.wave.2.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSpeaking ? Color.accentColor : Color.primary)
                .frame(width: 28, height: 28)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            isSpeaking
                                ? Color.accentColor.opacity(0.13)
                                : Color.primary.opacity(isHovering ? 0.075 : 0)
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
        .help(title)
        .accessibilityLabel(title)
    }
}

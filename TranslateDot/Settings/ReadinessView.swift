import AppKit
import SwiftUI
@preconcurrency import Translation

struct ReadinessView: View {
    var metrics: SessionMetrics = SessionMetrics()
    var onContinue: (() -> Void)?
    @State private var accessibility = false
    @State private var screenCapture = false
    @State private var statuses: [String: LanguageAvailability.Status] = [:]
    @State private var checking = false
    @State private var configuration: TranslationSession.Configuration?
    @State private var downloading: String?
    @State private var message: String?
    private let permissions = AccessibilityPermissionManager()
    private let capturePermissions = ScreenCapturePermissionManager()
    private let pairs = [("en", "zh-Hans"), ("zh-Hans", "en")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.text("readiness.title", "Ready to translate", "翻译就绪检查"))
                    .font(.title2.weight(.semibold))
                Text(L10n.text("readiness.hint", "Typed translation needs no capture permission. Enable only the features you use.", "手动输入无需取词或录屏权限，请按需启用。"))
                    .foregroundStyle(.secondary)
                GroupBox {
                    VStack(spacing: 12) {
                        permissionRow(L10n.text("readiness.selection", "Selection translation", "划词翻译"), ready: accessibility) {
                            _ = permissions.requestAccessIfNeeded()
                            permissions.openSystemSettings()
                        }
                        Divider()
                        permissionRow(L10n.text("readiness.capture", "Screenshots and OCR", "截图翻译与提字"), ready: screenCapture) {
                            _ = capturePermissions.requestAccessIfNeeded()
                            capturePermissions.openSystemSettings()
                        }
                    }.padding(8)
                }
                GroupBox(L10n.text("readiness.models", "English / Chinese models", "中英翻译模型")) {
                    VStack(spacing: 12) {
                        ForEach(pairs.indices, id: \.self) { index in
                            let pair = pairs[index]
                            let key = pair.0 + ":" + pair.1
                            HStack {
                                Text(index == 0 ? QuickTranslationDirection.englishToChinese.title : QuickTranslationDirection.chineseToEnglish.title)
                                Spacer()
                                if downloading == key { ProgressView().controlSize(.small) }
                                else {
                                    switch statuses[key] {
                                    case .installed: Label(L10n.text("readiness.installed", "Installed", "已就绪"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                                    case .supported:
                                        Button(L10n.text("readiness.download", "Download", "下载模型")) {
                                            downloading = key
                                            configuration = TranslationSession.Configuration(source: Locale.Language(identifier: pair.0), target: Locale.Language(identifier: pair.1))
                                        }.disabled(downloading != nil)
                                    case .unsupported: Text(L10n.text("readiness.unsupported", "Unavailable on this system", "当前系统不支持")).foregroundStyle(.secondary)
                                    default: ProgressView().controlSize(.small)
                                    }
                                }
                            }
                        }
                    }.padding(8)
                }
                if let message { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
                HStack {
                    Button(L10n.text("readiness.refresh", "Check again", "重新检查")) { Task { await refresh() } }.disabled(checking)
                    Spacer()
                    if let onContinue {
                        Button(L10n.text("readiness.continue", "Start with typed text", "开始输入翻译"), action: onContinue)
                            .buttonStyle(.borderedProminent)
                    }
                }
                if metrics.requests > 0 {
                    Divider()
                    Text(L10n.text("readiness.session", "This session · no text is recorded", "本次运行统计 · 不记录原文"))
                        .font(.headline)
                    Text(L10n.formatted("readiness.counts", defaultValue: "Requests: %lld · Success: %lld · Failed: %lld · Cancelled: %lld",
                                        Int64(metrics.requests), Int64(metrics.successes), Int64(metrics.failures), Int64(metrics.cancellations)))
                    if let median = metrics.medianSeconds {
                        Text(L10n.formatted("readiness.latency", defaultValue: "Median time to result (downloads excluded): %.2f s", median))
                    }
                }
            }.padding(20)
        }
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibility = permissions.isTrusted
            screenCapture = capturePermissions.isAuthorized
        }
        .translationTask(configuration) { session in
            guard let key = downloading else { return }
            let identifiers = key.split(separator: ":").map(String.init)
            guard identifiers.count == 2,
                  session.sourceLanguage == Locale.Language(identifier: identifiers[0]),
                  session.targetLanguage == Locale.Language(identifier: identifiers[1]) else { return }
            do { try await session.prepareTranslation() }
            catch { message = L10n.text("readiness.download_retry", "Download did not finish. You can retry or use typed translation.", "模型下载未完成，可重试或先使用手动输入。") }
            guard downloading == key else { return }
            downloading = nil
            configuration = nil
            await refresh()
        }
    }

    private func permissionRow(_ title: String, ready: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Label(title, systemImage: ready ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(ready ? Color.green : Color.primary)
            Spacer()
            Button(ready ? L10n.text("readiness.manage", "Manage", "管理") : L10n.text("readiness.enable", "Enable", "启用"), action: action)
        }
    }
    @MainActor private func refresh() async {
        checking = true
        defer { checking = false }
        accessibility = permissions.isTrusted
        screenCapture = capturePermissions.isAuthorized
        let availability = LanguageAvailability()
        for pair in pairs {
            let status = await availability.status(from: Locale.Language(identifier: pair.0), to: Locale.Language(identifier: pair.1))
            guard !Task.isCancelled else { return }
            statuses[pair.0 + ":" + pair.1] = status
        }
    }
}

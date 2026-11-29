import SwiftUI

struct BackupEngineSettingsView: View {
    @ObservedObject var settings: AppSettings
    @State private var apiKey = ""
    @State private var message: String?
    @State private var testing = false
    @State private var testTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                Toggle(L10n.text("backup.enable", "Enable a backup engine", "启用备用翻译引擎"), isOn: $settings.backupEngine.enabled)
                Text(L10n.text("backup.manual", "Apple Translation remains the default. Text is sent to this endpoint only when you click “Use backup engine”.", "默认仍使用 Apple 本地翻译。仅点击“使用备用引擎”时，才向下方地址发送当前原文。"))
                    .font(.callout).foregroundStyle(.secondary)
                TextField(L10n.text("backup.endpoint", "Chat completions URL", "Chat Completions 接口地址"), text: $settings.backupEngine.endpoint)
                TextField(L10n.text("backup.model", "Model name", "模型名称"), text: $settings.backupEngine.model)
                SecureField(L10n.text("backup.key", "API key (optional for local services)", "API Key（本地服务可留空）"), text: $apiKey)
                HStack {
                    Button(L10n.text("backup.save_key", "Save key to Keychain", "保存密钥到钥匙串")) {
                        message = BackupAPIKeyStore.save(apiKey)
                            ? L10n.text("backup.key_saved", "Key saved in macOS Keychain.", "密钥已保存到 macOS 钥匙串。")
                            : L10n.text("backup.key_failed", "Couldn't save the key. Check Keychain access.", "密钥保存失败，请检查钥匙串访问权限。")
                    }
                    Button(L10n.text("backup.test", "Test with “hello”", "使用 hello 测试")) { test() }
                        .disabled(!settings.backupEngine.isReady || testing)
                    if testing { ProgressView().controlSize(.small) }
                }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
            } header: { Text(L10n.text("backup.title", "Backup engine", "备用引擎")) }
            Section {
                Text(L10n.text("backup.local_hint", "For an installed Ollama service, use http://localhost:11434/v1/chat/completions and the name of a model you have downloaded. No model is downloaded automatically.", "已安装 Ollama 时，可使用 http://localhost:11434/v1/chat/completions，并填写已下载的模型名称。本应用不会自动下载模型。"))
                Text(settings.backupEngine.isLocal
                     ? L10n.text("backup.local", "Destination: this Mac. A local model may still need to be installed or started.", "发送目标：本机。请确认本地服务已启动且模型已安装。")
                     : L10n.text("backup.remote", "A remote endpoint receives the text you choose to translate. Remote endpoints require HTTPS.", "远程服务会收到你主动选择翻译的原文，远程接口必须使用 HTTPS。"))
            }.font(.callout)
        }
        .formStyle(.grouped)
        .task { apiKey = BackupAPIKeyStore.read() }
        .onChange(of: settings.backupEngine) { _, _ in testTask?.cancel(); testing = false; message = nil }
        .onDisappear { testTask?.cancel() }
    }
    private func test() {
        testTask?.cancel()
        let configuration = settings.backupEngine
        let key = apiKey
        testing = true
        testTask = Task { @MainActor in
            defer { if !Task.isCancelled { testing = false } }
            do {
                let route = LanguageRouter().route(detectedLanguage: Locale.Language(identifier: "en"), preferences: QuickTranslationDirection.englishToChinese.preferences)
                _ = try await BackupTranslationService().translate(text: "hello", route: route, configuration: configuration, apiKey: key)
                try Task.checkCancellation()
                message = L10n.text("backup.test_ok", "Connection succeeded.", "连接测试成功。")
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
        }
    }
}

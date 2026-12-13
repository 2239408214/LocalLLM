import SwiftUI

/// 设置页面：生成参数，校验范围，保存到 UserDefaults（SettingsStore）。
struct SettingsView: View {
    @Environment(AppDependencies.self) private var deps
    private var settings: SettingsStore { deps.settings }

    var body: some View {
        Form {
            Section("生成参数") {
                Stepper("上下文长度：\(settings.contextLength)",
                        value: Binding(get: { settings.contextLength }, set: { settings.contextLength = $0 }),
                        in: 512...8192, step: 256)
                Stepper("最大生成 Token：\(settings.maxTokens)",
                        value: Binding(get: { settings.maxTokens }, set: { settings.maxTokens = $0 }),
                        in: 1...2048, step: 64)
                VStack(alignment: .leading) {
                    Text(String(format: "温度：%.2f", settings.temperature))
                    Slider(value: Binding(get: { settings.temperature }, set: { settings.temperature = $0 }),
                           in: 0...2, step: 0.05)
                }
                VStack(alignment: .leading) {
                    Text(String(format: "Top-P：%.2f", settings.topP))
                    Slider(value: Binding(get: { settings.topP }, set: { settings.topP = $0 }),
                           in: 0...1, step: 0.05)
                }
                Stepper("GPU 层数：\(settings.gpuLayers)",
                        value: Binding(get: { settings.gpuLayers }, set: { settings.gpuLayers = $0 }),
                        in: 0...100, step: 1)
            }
            Section("说明") {
                Text("参数自动保存到本机，每次生成时读取。范围：contextLength 512–8192，maxTokens 1–2048，temperature 0–2，topP 0–1，gpuLayers 0–100。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

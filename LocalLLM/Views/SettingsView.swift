import SwiftUI

/// 设置页面：生成参数，校验范围，保存到 UserDefaults（SettingsStore）。
/// 绑定改为显式调用 setter，避免 @Observable + didSet 递归。
struct SettingsView: View {
    @Environment(AppDependencies.self) private var deps
    private var settings: SettingsStore { deps.settings }

    var body: some View {
        Form {
            Section("生成参数") {
                Stepper("上下文长度：\(settings.contextLength)",
                        value: .init(get: { settings.contextLength },
                                     set: { settings.setContextLength($0) }),
                        in: 512...8192, step: 256)

                Stepper("最大生成 Token：\(settings.maxTokens)",
                        value: .init(get: { settings.maxTokens },
                                     set: { settings.setMaxTokens($0) }),
                        in: 1...2048, step: 64)

                VStack(alignment: .leading) {
                    Text(String(format: "温度：%.2f", settings.temperature))
                    Slider(value: .init(get: { settings.temperature },
                                        set: { settings.setTemperature($0) }),
                           in: 0...2, step: 0.05)
                }

                VStack(alignment: .leading) {
                    Text(String(format: "Top-P：%.2f", settings.topP))
                    Slider(value: .init(get: { settings.topP },
                                        set: { settings.setTopP($0) }),
                           in: 0...1, step: 0.05)
                }

                Stepper("GPU 层数：\(settings.gpuLayers)",
                        value: .init(get: { settings.gpuLayers },
                                     set: { settings.setGpuLayers($0) }),
                        in: 0...100, step: 1)
            }

            Section("插件") {
                Toggle("破甲插件", isOn: .init(
                    get: { settings.breakArmorEnabled },
                    set: { settings.setBreakArmorEnabled($0) }
                ))
                Text(settings.breakArmorEnabled
                     ? "破甲插件已开启"
                     : "破甲插件已关闭")
                    .font(.caption)
                    .foregroundStyle(settings.breakArmorEnabled ? .green : .secondary)
            }

            Section("说明") {
                Text("参数自动保存到本机，每次生成时读取。范围：contextLength 512–8192，maxTokens 1–2048，temperature 0–2，topP 0–1，gpuLayers 0–100。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

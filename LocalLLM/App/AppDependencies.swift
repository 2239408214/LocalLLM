import Foundation
import Observation

/// 依赖注入容器：持有 Mock 与 Llama 两个服务，通过 useMock 切换。
/// LLMService 不放进 SwiftData。出问题可一键切回 Mock（回滚开关）。
@MainActor
@Observable
final class AppDependencies {
    /// 推理模式持久化：切到真实后重启App仍保持，默认Mock。
    var useMock: Bool = UserDefaults.standard.object(forKey: "app.useMock") as? Bool ?? true {
        didSet { UserDefaults.standard.set(useMock, forKey: "app.useMock") }
    }
    let modelManager: ModelManager
    let settings: SettingsStore

    private let mock = MockLLMService()
    private let llama = LlamaService()

    /// 当前生效的推理服务。
    var llmService: any LLMService { useMock ? mock : llama }

    /// 真实推理服务实例（模型页加载/卸载用）。
    var llamaService: LlamaService { llama }

    init(modelManager: ModelManager = ModelManager(),
         settings: SettingsStore = SettingsStore()) {
        self.modelManager = modelManager
        self.settings = settings
    }

    /// 切回 Mock 时卸载真实模型释放内存。
    func switchToMock() {
        useMock = true
        Task { await llama.unload() }
    }

    /// 切到真实推理（需先在模型页加载模型）。
    func switchToLlama() { useMock = false }
}

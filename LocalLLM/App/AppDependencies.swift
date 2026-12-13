import Foundation
import Observation

/// 依赖注入容器：LLMService / ModelManager / SettingsStore 由 App 统一持有并向下注入。
/// 不把 LLMService 放进 SwiftData。切到真实推理时只替换 llmService 的实现。
@MainActor
@Observable
final class AppDependencies {
    var llmService: any LLMService
    let modelManager: ModelManager
    let settings: SettingsStore

    init(
        llmService: any LLMService = MockLLMService(),
        modelManager: ModelManager = ModelManager(),
        settings: SettingsStore = SettingsStore()
    ) {
        self.llmService = llmService
        self.modelManager = modelManager
        self.settings = settings
    }
}

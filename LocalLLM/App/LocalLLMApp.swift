import SwiftUI
import SwiftData

@main
struct LocalLLMApp: App {
    // 统一持有依赖，注入到环境。
    @State private var dependencies = AppDependencies()

    init() {
        // 第四阶段最小推理测试：启动即跑一次，结果写入 Documents/minimal_test.log。
        // 与 UI / 会话 / 旧推理代码完全隔离，只用于定位推理链路问题。
        LocalLLMRunner.autoRunIfModelExists()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(dependencies)
        }
        .modelContainer(for: [
            Conversation.self,
            ChatMessage.self,
            ModelInfo.self
        ])
    }
}

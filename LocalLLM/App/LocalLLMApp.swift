import SwiftUI
import SwiftData

@main
struct LocalLLMApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        // 阶段 1 的 SwiftData 初始化：注册三个模型，数据持久化到 App 沙盒。
        // 阶段 5 导入模型后，ModelInfo 会承载 GGUF 元信息。
        .modelContainer(for: [
            Conversation.self,
            ChatMessage.self,
            ModelInfo.self
        ])
    }
}

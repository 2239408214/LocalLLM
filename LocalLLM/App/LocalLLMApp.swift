import SwiftUI
import SwiftData

@main
struct LocalLLMApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        // ModelContainer 配置：注册三个模型，数据持久化到 App 沙盒。
        .modelContainer(for: [
            Conversation.self,
            ChatMessage.self,
            ModelInfo.self
        ])
    }
}

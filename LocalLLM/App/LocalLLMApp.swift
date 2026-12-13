import SwiftUI
import SwiftData

@main
struct LocalLLMApp: App {
    // 统一持有依赖，注入到环境。
    @State private var dependencies = AppDependencies()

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

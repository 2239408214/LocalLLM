import SwiftUI

struct ContentView: View {
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            ConversationListView(path: $path)
                .navigationTitle("本地大模型")
        }
    }
}

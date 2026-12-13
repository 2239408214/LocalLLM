import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            ConversationListView()
                .navigationTitle("本地大模型")
        }
    }
}

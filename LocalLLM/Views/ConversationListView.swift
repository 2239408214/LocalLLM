import SwiftUI
import SwiftData

struct ConversationListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Conversation.updatedAt, order: .reverse)
    private var conversations: [Conversation]

    var body: some View {
        List {
            ForEach(conversations) { conversation in
                NavigationLink(value: conversation.id) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(conversation.title)
                            .font(.headline)
                        HStack(spacing: 8) {
                            Text("\(conversation.messages.count) 条消息")
                            Text("·")
                            Text(conversation.updatedAt, format: .dateTime.month().day().hour().minute())
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            .onDelete(perform: deleteConversations)
        }
        .overlay {
            if conversations.isEmpty {
                ContentUnavailableView(
                    "暂无会话",
                    systemImage: "bubble.left.and.bubble.right",
                    description: Text("点右上角 ＋ 新建会话")
                )
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    createConversation()
                } label: {
                    Label("新建会话", systemImage: "plus")
                }
            }
        }
        .navigationDestination(for: UUID.self) { id in
            if let conversation = conversations.first(where: { $0.id == id }) {
                ChatView(conversation: conversation)
            }
        }
    }

    private func createConversation() {
        let conversation = Conversation()
        modelContext.insert(conversation)
        try? modelContext.save()
    }

    private func deleteConversations(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(conversations[index])
        }
        try? modelContext.save()
    }
}

import SwiftUI
import SwiftData

struct ConversationListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Conversation.updatedAt, order: .reverse)
    private var conversations: [Conversation]

    /// 由 ContentView 持有，用于「新建后立即进入聊天页」。
    @Binding var path: NavigationPath

    @State private var viewModel: ConversationListViewModel?

    var body: some View {
        List {
            ForEach(conversations) { conversation in
                Button {
                    path.append(conversation.id)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(conversation.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(ConversationListViewModel.formattedUpdatedAt(conversation.updatedAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
            }
            .onDelete { offsets in
                guard let viewModel else { return }
                for index in offsets {
                    viewModel.deleteConversation(conversations[index])
                }
            }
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
                    if let created = viewModel?.createConversation() {
                        path.append(created.id)
                    }
                } label: {
                    Label("新建会话", systemImage: "plus")
                }
            }
        }
        .safeAreaInset(edge: .top) {
            if let error = viewModel?.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.red)
                    .clipShape(Capsule())
                    .padding(.top, 4)
            }
        }
        .navigationDestination(for: UUID.self) { id in
            if let conversation = conversations.first(where: { $0.id == id }) {
                ChatView(conversation: conversation)
            }
        }
        .onAppear {
            if viewModel == nil {
                viewModel = ConversationListViewModel(modelContext: modelContext)
            }
        }
    }
}

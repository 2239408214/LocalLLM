import SwiftUI
import SwiftData

/// 聊天页面：标题、消息列表、气泡、多行输入、发送按钮、自动滚动、加载状态。
struct ChatView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ChatMessage.createdAt) private var allMessages: [ChatMessage]

    let conversation: Conversation

    @State private var viewModel: ChatViewModel?

    private var messages: [ChatMessage] {
        allMessages.filter { $0.conversation?.id == conversation.id }
    }

    var body: some View {
        Group {
            if let viewModel {
                content(with: viewModel)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(conversation.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if viewModel == nil {
                viewModel = ChatViewModel(modelContext: modelContext, conversation: conversation)
            }
        }
    }

    @ViewBuilder
    private func content(with viewModel: ChatViewModel) -> some View {
        messageList
            .safeAreaInset(edge: .bottom) {
                composer(with: viewModel)
            }
            .safeAreaInset(edge: .top) {
                if let error = viewModel.errorMessage {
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
    }

    @ViewBuilder
    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(messages) { message in
                        MessageBubble(message: message)
                            .id(message.id)
                    }
                    if viewModel?.isReplying == true {
                        HStack {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在回复…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal)
                        .id("replying")
                    }
                }
                .padding()
            }
            .onAppear { scrollToBottom(proxy, animated: false) }
            .onChange(of: messages.count) { _, _ in
                scrollToBottom(proxy, animated: true)
            }
            .onChange(of: viewModel?.isReplying) { _, _ in
                if viewModel?.isReplying == true {
                    withAnimation { proxy.scrollTo("replying", anchor: .bottom) }
                }
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let last = messages.last else { return }
        if animated {
            withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
        } else {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    @ViewBuilder
    private func composer(with viewModel: ChatViewModel) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("输入消息…", text: Binding(
                get: { viewModel.inputText },
                set: { viewModel.inputText = $0 }
            ), axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .lineLimit(1...5)
            .disabled(viewModel.isReplying)

            Button {
                Task { await viewModel.sendMessage() }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title)
            }
            .disabled(!viewModel.canSend)
            .accessibilityLabel("发送")
        }
        .padding()
        .background(.bar)
    }
}

import SwiftUI
import SwiftData

/// 完整聊天页面：消息列表、输入框、发送/停止、加载状态、自动滚动、流式显示。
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
                chatContent(viewModel)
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
    private func chatContent(_ vm: ChatViewModel) -> some View {
        VStack(spacing: 0) {
            messageList(vm)
            Divider()
            composer(vm)
        }
        .safeAreaInset(edge: .top) {
            if let error = vm.errorMessage {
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
    private func messageList(_ vm: ChatViewModel) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(Array(messages.enumerated()), id: \.element.id) { _, message in
                        MessageBubbleView(message: message)
                    }
                    if vm.isGenerating || !vm.streamingText.isEmpty {
                        MessageBubbleView(role: "assistant", content: vm.streamingText, isStreaming: true)
                            .id("streaming")
                    }
                }
                .padding()
            }
            .onAppear { scrollToBottom(proxy, animated: false) }
            .onChange(of: messages.count) { _, _ in scrollToBottom(proxy, animated: true) }
            .onChange(of: vm.streamingText) { _, _ in
                withAnimation(.linear(duration: 0.1)) {
                    proxy.scrollTo("streaming", anchor: .bottom)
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
    private func composer(_ vm: ChatViewModel) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("输入消息…", text: Binding(get: { vm.inputText }, set: { vm.inputText = $0 }), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...5)
                .disabled(vm.isGenerating)

            if vm.isGenerating {
                Button {
                    vm.stopGenerating()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.title)
                        .foregroundStyle(.red)
                }
                .accessibilityLabel("停止生成")
            } else {
                Button {
                    vm.sendMessage()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title)
                }
                .disabled(vm.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("发送")
            }
        }
        .padding()
    }
}

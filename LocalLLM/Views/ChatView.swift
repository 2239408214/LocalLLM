import SwiftUI
import SwiftData

struct ChatView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppDependencies.self) private var deps
    @Query(sort: \ChatMessage.createdAt) private var allMessages: [ChatMessage]

    let conversation: Conversation
    @State private var viewModel: ChatViewModel?

    private var messages: [ChatMessage] {
        allMessages.filter { $0.conversation?.id == conversation.id }
    }

    var body: some View {
        Group {
            if let viewModel { content(with: viewModel) }
            else { ProgressView() }
        }
        .navigationTitle(conversation.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if viewModel == nil {
                viewModel = ChatViewModel(modelContext: modelContext, conversation: conversation, deps: deps)
            }
        }
    }

    @ViewBuilder
    private func content(with vm: ChatViewModel) -> some View {
        VStack(spacing: 0) {
            // 模型状态条：明确标注 Mock/真实、当前模型名。
            HStack(spacing: 6) {
                Image(systemName: vm.isMockMode ? "hammer" : "cpu")
                Text(vm.isMockMode ? "Mock 模式 · " : "")
                    + Text(vm.modelDisplayName)
                Spacer()
                Button("使用当前") { vm.selectCurrentModel() }
                    .font(.caption)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal).padding(.vertical, 6)
            .background(Color(uiColor: .systemGray6))

            messageList(with: vm)
            Divider()
            composer(with: vm)
        }
        .safeAreaInset(edge: .top) {
            if let error = vm.errorMessage {
                Text(error).font(.caption).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.red).clipShape(Capsule()).padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private func messageList(with vm: ChatViewModel) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(messages) { message in
                        MessageBubble(message: message).id(message.id)
                    }
                    if vm.isGenerating || !vm.streamingText.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Text(vm.streamingText.isEmpty ? "生成中…" : vm.streamingText)
                                .font(.body)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Color(uiColor: .systemGray5))
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                            if vm.isGenerating { ProgressView().controlSize(.small) }
                            Spacer(minLength: 40)
                        }
                        .id("streaming")
                    }
                    if let result = vm.lastResult {
                        Text(String(format: "%.1f tokens/s · %.2fs", result.tokensPerSecond, result.elapsed))
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .padding()
            }
            .onAppear { scrollToBottom(proxy) }
            .onChange(of: messages.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: vm.streamingText) { _, _ in
                proxy.scrollTo("streaming", anchor: .bottom)
            }
        }
    }

    @ViewBuilder
    private func composer(with vm: ChatViewModel) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("输入消息…", text: Binding(get: { vm.inputText }, set: { vm.inputText = $0 }), axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...5).disabled(vm.isGenerating)
            if vm.isGenerating {
                Button { vm.stopGenerating() } label: {
                    Image(systemName: "stop.circle.fill").font(.title).foregroundStyle(.red)
                }.accessibilityLabel("停止生成")
            } else {
                Button { Task { await vm.sendMessage() } } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title)
                }.disabled(!vm.canSend).accessibilityLabel("发送")
            }
        }
        .padding().background(.bar)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        guard let last = messages.last else { return }
        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
    }

}

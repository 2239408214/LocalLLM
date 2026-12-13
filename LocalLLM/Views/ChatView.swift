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
            // 模型状态条：一键切换 Mock/真实，显示当前模型与加载状态。
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: deps.useMock ? "hammer" : "cpu")
                    Text(deps.useMock ? "Mock 模式（模拟回复）" : "真实 llama.cpp")
                        .fontWeight(.medium)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { deps.useMock },
                        set: { newValue in
                            if newValue { deps.switchToMock() } else { deps.switchToLlama() }
                        }
                    )) {
                        Text("Mock").tag(true)
                        Text("真实").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                }
                HStack(spacing: 6) {
                    Text("模型：\(vm.modelDisplayName)")
                    Spacer()
                    if !deps.useMock {
                        Text(deps.llmService.isLoaded ? "● 已加载" : "○ 未加载")
                            .foregroundStyle(deps.llmService.isLoaded ? .green : .orange)
                    }
                }
                if !deps.useMock && !deps.llmService.isLoaded {
                    Text("请先到「模型」页下载/选择并加载模型，否则无法发送")
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal).padding(.vertical, 6)
            .background(Color(uiColor: .systemGray6))
            .onChange(of: deps.useMock) { _, _ in
                if !deps.useMock, let model = deps.modelManager.selectedModel {
                    conversation.modelPath = model.url.path
                    try? modelContext.save()
                }
            }

            if let diag = vm.diagnosticsText, !diag.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("推理诊断日志（请截屏发我）").font(.caption.bold())
                        Text(diag).font(.system(size: 10, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .frame(maxHeight: 160)
                .background(Color(uiColor: .systemGray6))
            }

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

import Foundation
import Observation
import SwiftData

/// 阶段 2 的聊天状态机：负责发送消息、流式显示、停止生成、错误展示。
/// 全部隔离在 MainActor：ModelContext 与 @Model 均非 Sendable，保持主线程访问。
/// 阶段 3 定义 LLMService 协议、阶段 4 接入 llama.cpp 后，
/// 只需把 performGeneration() 换成真实推理流，UI 与状态机无需改动。
@MainActor
@Observable
final class ChatViewModel {
    var inputText: String = ""
    var isGenerating: Bool = false
    var streamingText: String = ""
    var errorMessage: String?

    private let modelContext: ModelContext
    private let conversation: Conversation
    private var generateTask: Task<Void, Never>?
    private var generationStartDate: Date?

    init(modelContext: ModelContext, conversation: Conversation) {
        self.modelContext = modelContext
        self.conversation = conversation
    }

    /// 发送用户消息并启动"生成"。空文本或生成中忽略。
    func sendMessage() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else { return }

        let userMessage = ChatMessage(role: "user", content: text)
        userMessage.conversation = conversation
        modelContext.insert(userMessage)
        try? modelContext.save()

        inputText = ""
        beginGeneration()
    }

    /// 停止生成：取消任务并把已输出的流式文本落库为助手消息。
    func stopGenerating() {
        generateTask?.cancel()
        finalizeStreaming()
    }

    private func beginGeneration() {
        isGenerating = true
        streamingText = ""
        errorMessage = nil
        generationStartDate = Date()
        // Task 在 MainActor 上下文创建，继承隔离，属性访问安全。
        generateTask = Task { [weak self] in
            await self?.performGeneration()
        }
    }

    /// 阶段 2 的模拟流式输出。阶段 4 替换为 LLMService.generate(messages:parameters:onToken:)。
    private func performGeneration() async {
        let reply = "（阶段 2 演示）这是模拟的流式回复，用于验证气泡、流式显示与停止按钮。" +
                    "阶段 4 接入 llama.cpp 后，这里会替换为真实模型的逐 token 输出，并支持对话模板与上下文裁剪。"
        for character in Array(reply) {
            if Task.isCancelled { break }
            streamingText.append(character)
            try? await Task.sleep(for: .milliseconds(25))
        }
        finalizeStreaming()
    }

    /// 收尾：结束生成状态，把流式文本保存为 ChatMessage（停止时保留已生成部分）。
    private func finalizeStreaming() {
        generateTask?.cancel()
        generateTask = nil
        isGenerating = false

        let text = streamingText
        streamingText = ""
        guard !text.isEmpty else { return }

        let elapsed = generationStartDate.map { Date().timeIntervalSince($0) } ?? 0
        let message = ChatMessage(
            role: "assistant",
            content: text,
            tokenCount: text.count,          // 阶段 4 用真实 tokenizer 替换
            elapsed: elapsed                 // 阶段 7 用于性能显示
        )
        message.conversation = conversation
        modelContext.insert(message)
        try? modelContext.save()
        generationStartDate = nil
    }
}

import Foundation
import Observation
import SwiftData

/// 聊天状态机：接入 LLMService，处理流式回调、取消、错误、落库。
/// 数据库操作集中在 ViewModel；LLMService 等依赖由外部注入，不放进 SwiftData。
@MainActor
@Observable
final class ChatViewModel {
    var inputText: String = ""
    var isGenerating: Bool = false
    var streamingText: String = ""
    var errorMessage: String?
    var lastResult: GenerationResult?
    /// 真实推理的诊断日志（失败时显示，供排查）。
    var diagnosticsText: String?

    private let modelContext: ModelContext
    private let conversation: Conversation
    private let deps: AppDependencies
    private var generateTask: Task<Void, Never>?

    init(modelContext: ModelContext, conversation: Conversation, deps: AppDependencies) {
        self.modelContext = modelContext
        self.conversation = conversation
        self.deps = deps
    }

    var canSend: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isGenerating
    }

    /// 是否处于 Mock 模式（未加载真实模型也允许测试，但 UI 要明确标注）。
    var isMockMode: Bool { deps.llmService is MockLLMService }

    /// 聊天页顶部显示：优先模型文件名，否则「尚未选择模型」。
    var modelDisplayName: String {
        if let path = conversation.modelPath, !path.isEmpty {
            return (path as NSString).lastPathComponent
        }
        return "尚未选择模型"
    }

    func selectCurrentModel() {
        if let model = deps.modelManager.selectedModel {
            conversation.modelPath = model.url.path
            conversation.updatedAt = Date()
            try? modelContext.save()
        }
    }

    /// 发送流程见模板 1~8 步。推理在异步任务中执行，不阻塞主线程。
    func sendMessage() async {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else { return }
        inputText = ""

        let isFirstUserMessage = !conversation.messages.contains { $0.role == "user" }
        let userMessage = ChatMessage(role: "user", content: text)
        userMessage.conversation = conversation
        modelContext.insert(userMessage)
        if isFirstUserMessage { conversation.title = Self.makeTitle(from: text) }
        conversation.updatedAt = Date()
        do { try modelContext.save(); errorMessage = nil }
        catch { errorMessage = "保存消息失败：\(error.localizedDescription)"; return }

        // 检查是否选择模型：Mock 模式允许未加载；真实模式必须先加载。
        if !isMockMode && !(deps.llmService.isLoaded) {
            errorMessage = "请先到「模型」页选择并加载模型"
            return
        }

        isGenerating = true
        streamingText = ""
        lastResult = nil
        diagnosticsText = nil
        let messages = conversation.messages
        let params = deps.settings.parameters
        let service = deps.llmService

        generateTask = Task { [weak self] in
            do {
                // onToken 是 @Sendable，需显式切回主线程更新流式文本。
                let result = try await service.generate(messages: messages, parameters: params) { token in
                    Task { @MainActor [weak self] in
                        self?.streamingText += token
                    }
                }
                await MainActor.run {
                    guard let self else { return }
                    self.finishGeneration(result: result, error: nil)
                }
            } catch let error as LLMError {
                await MainActor.run {
                    guard let self else { return }
                    // 真实推理失败时读取桥接诊断日志，显示在页面。
                    if let llama = deps.llamaService as? LlamaService, !llama.lastDiagnostics.isEmpty {
                        self.diagnosticsText = llama.lastDiagnostics
                    }
                    // 取消时保留已生成内容。
                    self.finishGeneration(result: nil, error: error)
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.finishGeneration(result: nil, error: .generationFailed(error.localizedDescription))
                }
            }
        }
    }

    /// 停止生成：取消 Swift 任务，并通知 LlamaService 在下一个 token 边界中止；
    /// Mock 模式仅取消 Task 即可。保留已流式输出的内容。
    func stopGenerating() {
        generateTask?.cancel()
        generateTask = nil
        if let llama = deps.llamaService as? LlamaService {
            llama.stopGenerate()
        }
        isGenerating = false
        persistStreamingIfNeeded(result: nil)
    }

    /// 生成收尾：保存助手消息与统计，或展示错误。
    private func finishGeneration(result: GenerationResult?, error: LLMError?) {
        generateTask = nil
        isGenerating = false
        if let error {
            // 已取消时保留流式内容，不显示错误。
            if case .cancelled = error {
                persistStreamingIfNeeded(result: nil)
                return
            }
            errorMessage = error.localizedDescription
        }
        lastResult = result
        persistStreamingIfNeeded(result: result)
    }

    /// 把流式文本落库为助手消息；elapsed/tokenCount 用真实结果，取消则为 0/估算。
    private func persistStreamingIfNeeded(result: GenerationResult?) {
        let text = streamingText
        guard !text.isEmpty else { return }
        let message = ChatMessage(
            role: "assistant",
            content: text,
            tokenCount: result?.tokenCount ?? text.count,
            elapsed: result?.elapsed ?? 0
        )
        message.conversation = conversation
        modelContext.insert(message)
        conversation.updatedAt = Date()
        do { try modelContext.save(); streamingText = "" }
        catch { errorMessage = "保存回复失败：\(error.localizedDescription)" }
    }

    private static func makeTitle(from text: String) -> String {
        let cleaned = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        let prefix = String(Array(cleaned).prefix(16)).trimmingCharacters(in: .whitespaces)
        return prefix.isEmpty ? "新对话" : prefix
    }
}

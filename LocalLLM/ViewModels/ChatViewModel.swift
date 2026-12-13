import Foundation
import Observation
import SwiftData

/// 聊天页状态机：发送消息、本地保存、0.5 秒模拟回复、首条消息命名、错误显示。
/// 不接入任何模型；数据库操作集中在此，不散落在 View 中。
@MainActor
@Observable
final class ChatViewModel {
    var inputText: String = ""
    var isReplying: Bool = false
    var errorMessage: String?

    private let modelContext: ModelContext
    private let conversation: Conversation

    init(modelContext: ModelContext, conversation: Conversation) {
        self.modelContext = modelContext
        self.conversation = conversation
    }

    /// 空内容或正在回复时不可发送。
    var canSend: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isReplying
    }

    /// 发送流程：创建用户消息 → 首条则命名 → 更新 updatedAt → 保存 → 延迟模拟回复 → 保存助手消息。
    func sendMessage() async {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isReplying else { return }
        inputText = ""

        // 判断是否为第一条用户消息（需在插入前判断）。
        let isFirstUserMessage = !conversation.messages.contains { $0.role == "user" }

        let userMessage = ChatMessage(role: "user", content: text)
        userMessage.conversation = conversation
        modelContext.insert(userMessage)

        if isFirstUserMessage {
            conversation.title = Self.makeTitle(from: text)
        }
        conversation.updatedAt = Date()

        do {
            try modelContext.save()
            errorMessage = nil
        } catch {
            errorMessage = "保存消息失败：\(error.localizedDescription)"
            return
        }

        // 模拟回复：延迟 0.5 秒，用于验证保存、UI 更新、自动滚动、加载状态。
        isReplying = true
        defer { isReplying = false }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }

        let reply = ChatMessage(
            role: "assistant",
            content: "这是本地模拟回复，尚未接入模型。",
            tokenCount: 0,
            elapsed: 0
        )
        reply.conversation = conversation
        modelContext.insert(reply)
        conversation.updatedAt = Date()

        do {
            try modelContext.save()
            errorMessage = nil
        } catch {
            errorMessage = "保存回复失败：\(error.localizedDescription)"
        }
    }

    /// 用第一条用户消息的前 12～20 个字符作为标题，去除换行。
    private static func makeTitle(from text: String) -> String {
        let cleaned = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        let prefix = String(Array(cleaned).prefix(16))
            .trimmingCharacters(in: .whitespaces)
        return prefix.isEmpty ? "新对话" : prefix
    }
}

import Foundation
import Observation
import SwiftData

/// 会话列表的数据操作集中在此 ViewModel，View 不直接写数据库。
/// 全部隔离在 MainActor：ModelContext 与 @Model 均非 Sendable。
@MainActor
@Observable
final class ConversationListViewModel {
    var errorMessage: String?

    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// 创建会话：生成 UUID、设置时间、保存；失败时记录错误并返回 nil。
    @discardableResult
    func createConversation() -> Conversation? {
        let now = Date()
        let conversation = Conversation(
            id: UUID(),
            title: "新对话",
            createdAt: now,
            updatedAt: now
        )
        modelContext.insert(conversation)
        do {
            try modelContext.save()
            errorMessage = nil
            return conversation
        } catch {
            errorMessage = "创建会话失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// 删除会话：SwiftData 依据 .cascade 一并删除其消息。
    func deleteConversation(_ conversation: Conversation) {
        modelContext.delete(conversation)
        do {
            try modelContext.save()
            errorMessage = nil
        } catch {
            errorMessage = "删除会话失败：\(error.localizedDescription)"
        }
    }

    /// 中文更新时间，例如「12月13日 15:47」。
    private static let chineseDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    static func formattedUpdatedAt(_ date: Date) -> String {
        chineseDateFormatter.string(from: date)
    }
}

import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class ConversationListViewModel {
    var errorMessage: String?
    private let modelContext: ModelContext

    init(modelContext: ModelContext) { self.modelContext = modelContext }

    /// 新建会话：modelPath 为 nil。
    @discardableResult
    func createConversation() -> Conversation? {
        let now = Date()
        let conversation = Conversation(id: UUID(), title: "新对话", createdAt: now, updatedAt: now, modelPath: nil)
        modelContext.insert(conversation)
        do { try modelContext.save(); errorMessage = nil; return conversation }
        catch { errorMessage = "创建会话失败：\(error.localizedDescription)"; return nil }
    }

    func deleteConversation(_ conversation: Conversation) {
        modelContext.delete(conversation)
        do { try modelContext.save(); errorMessage = nil }
        catch { errorMessage = "删除会话失败：\(error.localizedDescription)" }
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M月d日 HH:mm"; return f
    }()
    static func formattedUpdatedAt(_ date: Date) -> String { formatter.string(from: date) }
}

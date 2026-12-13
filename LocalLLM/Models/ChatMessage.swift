import Foundation
import SwiftData

@Model
final class ChatMessage {
    var id: UUID
    var role: String          // "user" / "assistant"
    var content: String
    var createdAt: Date
    var tokenCount: Int
    var elapsed: Double

    // 由 Conversation.messages 的 inverse 指定，建立关系以支持级联删除。
    var conversation: Conversation?

    init(
        id: UUID = UUID(),
        role: String = "user",
        content: String = "",
        createdAt: Date = Date(),
        tokenCount: Int = 0,
        elapsed: Double = 0
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.tokenCount = tokenCount
        self.elapsed = elapsed
    }
}

import Foundation
import SwiftData

@Model
final class Conversation {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var modelPath: String?

    // 删除会话时级联删除其下所有消息。
    @Relationship(deleteRule: .cascade, inverse: \ChatMessage.conversation)
    var messages: [ChatMessage]

    /// 当前模型显示名：从 modelPath 提取文件名；未选择时为 nil。
    var modelName: String? {
        guard let path = modelPath, !path.isEmpty else { return nil }
        return (path as NSString).lastPathComponent
    }

    init(
        id: UUID = UUID(),
        title: String = "新对话",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        modelPath: String? = nil,
        messages: [ChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.modelPath = modelPath
        self.messages = messages
    }
}

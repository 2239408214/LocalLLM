import SwiftUI

/// 单条消息气泡。用户消息靠右高亮，助手/系统消息靠左灰底。
/// isStreaming 时显示"生成中"占位与进度指示器。
struct MessageBubbleView: View {
    let role: String
    let content: String
    var isStreaming: Bool = false

    init(message: ChatMessage) {
        self.role = message.role
        self.content = message.content
        self.isStreaming = false
    }

    init(role: String, content: String, isStreaming: Bool = false) {
        self.role = role
        self.content = content
        self.isStreaming = isStreaming
    }

    private var isUser: Bool { role == "user" }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if isUser { Spacer(minLength: 40) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                Text(role)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(content.isEmpty && isStreaming ? "生成中…" : content)
                    .font(.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(isUser ? Color.accentColor : Color.gray.opacity(0.18))
                    .foregroundStyle(isUser ? Color.white : Color.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                if isStreaming {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            if !isUser { Spacer(minLength: 40) }
        }
    }
}

import SwiftUI

/// 单条消息气泡：用户靠右高亮，助手靠左灰底；使用系统动态颜色适配深浅模式。
struct MessageBubble: View {
    let message: ChatMessage

    private var isUser: Bool { message.role == "user" }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if isUser { Spacer(minLength: 40) }

            Text(message.content)
                .font(.body)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(isUser ? Color.accentColor : Color(uiColor: .systemGray5))
                .foregroundStyle(isUser ? Color.white : Color.primary)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .textSelection(.enabled)

            if !isUser { Spacer(minLength: 40) }
        }
    }
}

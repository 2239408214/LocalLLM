import SwiftUI

struct MessageBubble: View {
    let message: ChatMessage
    private var isUser: Bool { message.role == "user" }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if isUser { Spacer(minLength: 40) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 2) {
                Text(message.content)
                    .font(.body)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(isUser ? Color.accentColor : Color(uiColor: .systemGray5))
                    .foregroundStyle(isUser ? Color.white : Color.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .textSelection(.enabled)
                if !isUser && (message.tokenCount > 0 || message.elapsed > 0) {
                    Text("\(message.tokenCount) tokens · \(String(format: "%.2f", message.elapsed))s")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            if !isUser { Spacer(minLength: 40) }
        }
    }
}

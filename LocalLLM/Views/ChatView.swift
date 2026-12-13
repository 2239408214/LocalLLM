import SwiftUI

// 阶段 1 占位页：只证明导航与数据贯通。
// 完整聊天 UI（消息气泡/输入框/流式/停止）在阶段 2 实现。
struct ChatView: View {
    let conversation: Conversation

    var body: some View {
        VStack(spacing: 12) {
            Text(conversation.title)
                .font(.title2.bold())
            Text("消息数：\(conversation.messages.count)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text("阶段 2 将实现完整聊天界面")
                .font(.footnote)
                .foregroundStyle(.tertiary)
        }
        .padding()
        .navigationTitle("对话")
        .navigationBarTitleDisplayMode(.inline)
    }
}

import Foundation

/// 本地模型元信息。不放入 SwiftData：文件记录用 bookmark 存 UserDefaults。
struct LocalModel: Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var url: URL
    var size: Int64
    var fileExtension: String
    var importedAt: Date
}

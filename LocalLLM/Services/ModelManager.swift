import Foundation
import Observation

/// 管理导入的本地模型：安全作用域、bookmark 持久化、选择状态。
/// 不复制模型文件到 App 沙盒；只保存 URL 的 bookmark。
/// iOS 说明：.withSecurityScope 仅 macOS 可用，故 bookmark 用空 options；
/// .fileImporter 返回的安全作用域 URL 通过 startAccessingSecurityScopedResource() 获取访问权，
/// 使用完毕 stopAccessingSecurityScopedResource() 释放；跨启动用 bookmark 重新解析路径。
@MainActor
@Observable
final class ModelManager {
    private(set) var models: [LocalModel] = []
    var selectedModelID: UUID?
    var errorMessage: String?

    private let defaults: UserDefaults
    private static let bookmarksKey = "models.bookmarks.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        restoreBookmarks()
    }

    var selectedModel: LocalModel? {
        guard let id = selectedModelID else { return nil }
        return models.first { $0.id == id }
    }

    /// 从 .fileImporter 获得 URL：开启安全作用域 → 校验 → 读取大小 → 去重 → 保存 bookmark。
    func importModel(from url: URL) {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }

        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "文件不存在，可能已被删除"
            return
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            errorMessage = "文件不可读"
            return
        }
        guard url.pathExtension.lowercased() == "gguf" else {
            errorMessage = "文件格式不支持，请选择 .gguf"
            return
        }
        // 重复导入：按路径去重。
        if let existing = models.first(where: { $0.url.path == url.path }) {
            selectedModelID = existing.id
            errorMessage = nil
            return
        }

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let model = LocalModel(
            id: UUID(),
            name: url.lastPathComponent,
            url: url,
            size: size,
            fileExtension: url.pathExtension,
            importedAt: Date()
        )

        do {
            let data = try url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            var bookmarks = loadBookmarkDict()
            bookmarks[model.id.uuidString] = data
            try saveBookmarkDict(bookmarks)
            models.append(model)
            selectedModelID = model.id
            errorMessage = nil
        } catch {
            errorMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    /// 删除模型记录（不删除磁盘文件）。
    func removeModel(_ model: LocalModel) {
        models.removeAll { $0.id == model.id }
        if selectedModelID == model.id { selectedModelID = nil }
        var bookmarks = loadBookmarkDict()
        bookmarks.removeValue(forKey: model.id.uuidString)
        try? saveBookmarkDict(bookmarks)
    }

    /// 加载前调用：解析 bookmark 并重新开启安全作用域；返回需要配对 stop 的 URL。
    func resolvedURL(for model: LocalModel) -> URL? {
        guard let data = loadBookmarkDict()[model.id.uuidString] else {
            errorMessage = "无法访问模型：缺少安全作用域记录，请重新导入"
            return nil
        }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else {
            errorMessage = "模型路径无法恢复，请重新导入"
            return nil
        }
        guard url.startAccessingSecurityScopedResource() else {
            errorMessage = "无法访问模型文件，请重新导入"
            return nil
        }
        errorMessage = nil
        return url
    }

    /// 释放安全作用域。
    func releaseAccess(for url: URL) {
        url.stopAccessingSecurityScopedResource()
    }

    private func loadBookmarkDict() -> [String: Data] {
        guard let data = defaults.data(forKey: Self.bookmarksKey),
              let dict = try? JSONDecoder().decode([String: Data].self, from: data) else { return [:] }
        return dict
    }

    private func saveBookmarkDict(_ dict: [String: Data]) throws {
        let data = try JSONEncoder().encode(dict)
        defaults.set(data, forKey: Self.bookmarksKey)
    }

    /// App 启动时用 bookmark 恢复模型列表；安全作用域需在使用时重新 resolve + startAccessing。
    private func restoreBookmarks() {
        let dict = loadBookmarkDict()
        for (idString, data) in dict {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [],
                                     relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            let model = LocalModel(
                id: UUID(uuidString: idString) ?? UUID(),
                name: url.lastPathComponent,
                url: url,
                size: size,
                fileExtension: url.pathExtension,
                importedAt: Date()
            )
            models.append(model)
        }
        models.sort { $0.importedAt < $1.importedAt }
    }
}

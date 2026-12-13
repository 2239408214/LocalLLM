import Foundation
import Observation
import os

/// 管理导入的本地模型。
/// 策略：从 .fileImporter 拿到安全作用域 URL → 复制文件到 App 沙盒 Documents/models →
/// 只保存沙盒内路径（不再依赖外部安全作用域 / bookmark）。
/// 这样重启后文件一直在，也不受"文件"App 或 iCloud 位置影响。
@MainActor
@Observable
final class ModelManager {
    private(set) var models: [LocalModel] = []
    var selectedModelID: UUID?
    var errorMessage: String?
    var statusMessage: String?

    private let defaults: UserDefaults
    private static let catalogKey = "models.catalog.v2"

    /// 内置微型测试模型下载地址。
    static let builtinModelURL = "https://modelscope.cn/models/second-state/Qwen2.5-0.5B-Instruct-GGUF/resolve/master/Qwen2.5-0.5B-Instruct-Q4_K_M.gguf"
    static let builtinModelName = "Qwen2.5-0.5B-Instruct-Q4_K_M.gguf"

    /// 下载状态（供 UI 显示进度）。
    var isDownloading: Bool = false
    var downloadProgress: Double = 0
    var downloadStatus: String?

    private var downloadTask: URLSessionDownloadTask?
    private let logger = Logger(subsystem: "com.local.llm", category: "ModelManager")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 启动即创建 Documents/models 目录（供用户在"文件"App 手动放模型）
        _ = Self.modelsDirectory()
        restoreCatalog()
        // 扫描目录里已有的 .gguf（含用户手动放入的）
        scanModelsDirectory()
    }

    /// 扫描 Documents/models 里的所有 .gguf，同步到 models 列表。
    /// 用户在"文件"App 手动放入模型后，重启 App 或调用本方法即可识别。
    func scanModelsDirectory() {
        let dir = Self.modelsDirectory()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]))
            ?? []
        var found: [LocalModel] = []
        for url in files where url.pathExtension.lowercased() == "gguf" {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            // 用路径做稳定 id，保证重启后 id 不变
            let stableID = Self.stableID(forPath: url.path)
            found.append(LocalModel(id: stableID, name: url.lastPathComponent, url: url,
                                     size: size, fileExtension: "gguf",
                                     importedAt: FileManager.default.fileExists(atPath: url.path)
                                        ? (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                                        : Date()))
        }
        found.sort { $0.name < $1.name }
        models = found
        if let sel = selectedModelID, !models.contains(where: { $0.id == sel }) {
            selectedModelID = models.first?.id
        }
        if selectedModelID == nil { selectedModelID = models.first?.id }
        saveCatalog()
        logger.info("扫描 models 目录，发现 \(found.count) 个 gguf")
        if !found.isEmpty {
            statusMessage = "发现 \(found.count) 个模型，选择后即可加载"
        }
    }

    /// 用路径生成稳定 UUID（同一路径始终同一 id）。
    private static func stableID(forPath path: String) -> UUID {
        let key = "models.stableid.\(path)"
        if let saved = UserDefaults.standard.string(forKey: key), let uuid = UUID(uuidString: saved) {
            return uuid
        }
        let uuid = UUID()
        UserDefaults.standard.set(uuid.uuidString, forKey: key)
        return uuid
    }

    /// 供 UI「刷新」按钮调用。
    func refresh() {
        scanModelsDirectory()
        statusMessage = "已刷新，发现 \(models.count) 个模型"
    }

    // MARK: - 内置模型下载

    /// 下载内置的 Qwen2.5-0.5B Q4_K_M 到 Documents/models。
    /// URLSessionDownloadTask 直接写入临时文件，完成后移动到 models 目录。
    func downloadBuiltinModel() {
        guard !isDownloading else { return }
        guard let url = URL(string: Self.builtinModelURL) else {
            errorMessage = "内置下载地址无效"
            return
        }
        // 已下载过则直接提示
        let dest = Self.modelsDirectory().appendingPathComponent(Self.builtinModelName)
        if FileManager.default.fileExists(atPath: dest.path) {
            statusMessage = "模型已存在，无需重复下载"
            scanModelsDirectory()
            return
        }

        isDownloading = true
        downloadProgress = 0
        downloadStatus = "开始下载 Qwen2.5-0.5B（约 379MB）…"
        errorMessage = nil
        logger.info("开始下载内置模型: \(Self.builtinModelURL, privacy: .public)")

        let session = URLSession(configuration: .default, delegate: DownloadDelegate(self), delegateQueue: nil)
        downloadTask = session.downloadTask(with: url) { [weak self] tempURL, response, error in
            guard let self else { return }
            Task { @MainActor in
                self.isDownloading = false
                if let error {
                    self.errorMessage = "下载失败：\(error.localizedDescription)"
                    self.downloadStatus = nil
                    self.logger.error("下载失败: \(error.localizedDescription, privacy: .public)")
                    return
                }
                guard let tempURL else {
                    self.errorMessage = "下载失败：无临时文件"
                    self.downloadStatus = nil
                    return
                }
                // 校验 HTTP 状态
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    self.errorMessage = "下载失败：HTTP \(http.statusCode)"
                    self.downloadStatus = nil
                    return
                }
                // 移动到 models 目录
                do {
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.moveItem(at: tempURL, to: dest)
                    let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                    self.logger.info("下载完成，大小=\(size)")
                    self.statusMessage = "下载完成：\(Self.builtinModelName)（\(Self.formatSize(size))）"
                    self.downloadStatus = nil
                    self.downloadProgress = 1
                    self.scanModelsDirectory()
                } catch {
                    self.errorMessage = "保存失败：\(error.localizedDescription)"
                    self.downloadStatus = nil
                }
            }
        }
        downloadTask?.resume()
    }

    /// 取消下载。
    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        isDownloading = false
        downloadStatus = "下载已取消"
    }
}

/// URLSession 下载进度回调（@unchecked Sendable 因为回调在 URLSession 队列）。
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var manager: ModelManager?
    init(_ manager: ModelManager) { self.manager = manager }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let progress = totalBytesExpectedToWrite > 0
            ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        let written = Double(totalBytesWritten) / 1024 / 1024
        let total = totalBytesExpectedToWrite > 0 ? Double(totalBytesExpectedToWrite) / 1024 / 1024 : 0
        Task { @MainActor [weak self] in
            self?.manager?.downloadProgress = progress
            self?.manager?.downloadStatus = String(format: "下载中 %.1f / %.1f MB（%.0f%%）", written, total, progress * 100)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // 实际移动在 completion handler 里做
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {}
}

extension ModelManager {

    var selectedModel: LocalModel? {
        guard let id = selectedModelID else { return nil }
        return models.first { $0.id == id }
    }

    /// Documents/models 目录。
    private static func modelsDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("models", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    // MARK: - 文件导入

    /// 处理 .fileImporter 返回的 URL：开启安全作用域 → 校验 → 复制进沙盒 → 保存路径。
    /// 全程有日志；成功/失败都写 statusMessage / errorMessage 供 UI 显示。
    func handleSelectedFile(_ url: URL) {
        logger.info("handleSelectedFile 开始: \(url.absoluteString, privacy: .public)")
        statusMessage = "正在处理：\(url.lastPathComponent)"

        let didAccess = url.startAccessingSecurityScopedResource()
        logger.info("startAccessingSecurityScopedResource = \(didAccess, privacy: .public)")
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
            logger.info("handleSelectedFile 结束，已释放安全作用域")
        }

        // 1. 文件是否存在 / 可读
        guard FileManager.default.fileExists(atPath: url.path) else {
            let msg = "文件不存在：\(url.path)"
            logger.error("\(msg, privacy: .public)")
            errorMessage = msg; statusMessage = nil; return
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            let msg = "文件不可读：\(url.path)"
            logger.error("\(msg, privacy: .public)")
            errorMessage = msg; statusMessage = nil; return
        }

        // 2. 后缀校验（宽松：记录但不拦截，先看用户选的到底是不是 gguf）
        let ext = url.pathExtension.lowercased()
        logger.info("文件名=\(url.lastPathComponent, privacy: .public) 后缀=\(ext, privacy: .public)")
        guard ext == "gguf" else {
            let msg = "后缀不是 .gguf（实际是 .\(ext)），已取消导入"
            logger.error("\(msg, privacy: .public)")
            errorMessage = msg; statusMessage = nil; return
        }

        // 3. 读取源文件大小
        let sourceSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        logger.info("源文件大小=\(sourceSize) 字节")

        // 4. 复制到 Documents/models（同名去重：已存在则复用）
        let destDir = Self.modelsDirectory()
        let destURL = destDir.appendingPathComponent(url.lastPathComponent)
        logger.info("目标路径=\(destURL.path, privacy: .public)")

        if FileManager.default.fileExists(atPath: destURL.path) {
            let existingSize = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            logger.info("目标已存在，大小=\(existingSize)")
            if existingSize == sourceSize && existingSize > 0 {
                // 文件已完整复制过，复用
                self.finishImport(name: url.lastPathComponent, url: destURL, size: existingSize)
                return
            } else {
                // 大小不一致：删掉重拷
                try? FileManager.default.removeItem(at: destURL)
            }
        }

        // 5. 执行复制
        do {
            try FileManager.default.copyItem(at: url, to: destURL)
            logger.info("复制完成")
        } catch {
            let msg = "复制失败：\(error.localizedDescription)"
            logger.error("\(msg, privacy: .public)")
            errorMessage = msg; statusMessage = nil; return
        }

        // 6. 校验复制后完整性（大小一致）
        let copiedSize = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        logger.info("复制后大小=\(copiedSize) 字节，源文件=\(sourceSize)")
        guard copiedSize == sourceSize && copiedSize > 0 else {
            let msg = "复制不完整：源 \(sourceSize) 字节，目标 \(copiedSize) 字节"
            logger.error("\(msg, privacy: .public)")
            errorMessage = msg; statusMessage = nil
            try? FileManager.default.removeItem(at: destURL)
            return
        }

        finishImport(name: url.lastPathComponent, url: destURL, size: copiedSize)
    }

    /// 完成导入：写入模型列表 + 目录索引，选中它，清空状态。
    private func finishImport(name: String, url: URL, size: Int64) {
        let model = LocalModel(
            id: UUID(),
            name: name,
            url: url,
            size: size,
            fileExtension: url.pathExtension,
            importedAt: Date()
        )
        if let idx = models.firstIndex(where: { $0.url.path == url.path }) {
            models[idx] = model
            selectedModelID = models[idx].id
        } else {
            models.append(model)
            selectedModelID = model.id
        }
        saveCatalog()
        errorMessage = nil
        statusMessage = "导入成功：\(name)（\(Self.formatSize(size))）"
        logger.info("导入成功: \(name, privacy: .public) size=\(size)")
    }

    /// 兼容旧调用（loadModel 里没用，保留）。
    func importModel(from url: URL) { handleSelectedFile(url) }

    // MARK: - 删除 / 加载

    /// 删除模型：同时删除沙盒里的文件。
    func removeModel(_ model: LocalModel) {
        models.removeAll { $0.id == model.id }
        if selectedModelID == model.id { selectedModelID = nil }
        try? FileManager.default.removeItem(at: model.url)
        saveCatalog()
        logger.info("已删除模型: \(model.name, privacy: .public)")
    }

    /// 复制进沙盒后，直接用本地文件路径访问（无需安全作用域）。
    func resolvedURL(for model: LocalModel) -> URL? {
        guard FileManager.default.fileExists(atPath: model.url.path) else {
            errorMessage = "模型文件丢失：\(model.url.lastPathComponent)，请重新导入"
            logger.error("模型文件丢失: \(model.url.path, privacy: .public)")
            return nil
        }
        errorMessage = nil
        return model.url
    }

    func releaseAccess(for url: URL) { /* 沙盒文件无需释放安全作用域 */ }

    // MARK: - 持久化目录索引

    /// 保存模型目录到 UserDefaults（只存路径/大小/名称，文件本身在 Documents/models）。
    private func saveCatalog() {
        let items = models.map { CatalogItem(id: $0.id, name: $0.name,
                                              path: $0.url.path, size: $0.size,
                                              ext: $0.fileExtension, importedAt: $0.importedAt) }
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: Self.catalogKey)
        }
    }

    /// App 启动恢复：读目录，校验文件仍在、大小一致。
    private func restoreCatalog() {
        guard let data = defaults.data(forKey: Self.catalogKey),
              let items = try? JSONDecoder().decode([CatalogItem].self, from: data) else { return }
        for item in items {
            let url = URL(fileURLWithPath: item.path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                logger.warning("启动时模型文件不存在: \(item.path, privacy: .public)")
                continue
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            let model = LocalModel(id: item.id, name: item.name, url: url, size: size,
                                   fileExtension: item.ext, importedAt: item.importedAt)
            models.append(model)
        }
        models.sort { $0.importedAt < $1.importedAt }
        logger.info("启动恢复模型数=\(self.models.count)")
    }

    private struct CatalogItem: Codable {
        let id: UUID
        let name: String
        let path: String
        let size: Int64
        let ext: String
        let importedAt: Date
    }

    static func formatSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

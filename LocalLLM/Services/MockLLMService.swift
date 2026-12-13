import Foundation

/// 阶段 3 的推理替身：验证协议、流式回调、取消、统计。
/// 不读取 GGUF、不调用任何推理库。异步 sleep 不阻塞主线程。
/// 内部状态仅由 load/unload/generate 改写；标记为 @unchecked Sendable 以跨 await 持有。
final class MockLLMService: LLMService, @unchecked Sendable {
    private(set) var isLoaded: Bool = false
    private(set) var currentModelURL: URL?

    private let mockText = "当前使用 MockLLMService。模型接口已经接通，但还没有接入 llama.cpp。"

    func load(model url: URL, parameters: GenerationParameters) async throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw LLMError.modelNotFound
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw LLMError.fileUnreadable
        }
        currentModelURL = url
        isLoaded = true
    }

    func unload() async {
        isLoaded = false
        currentModelURL = nil
    }

    func generate(
        messages: [ChatMessage],
        parameters: GenerationParameters,
        onToken: @escaping @Sendable (String) -> Void
    ) async throws -> GenerationResult {
        guard isLoaded else { throw LLMError.modelNotFound }

        let start = Date()
        // 按字符切片模拟 token；每片延迟 20~40ms。
        let chunks = Array(mockText).map { String($0) }
        var produced = ""

        for chunk in chunks {
            if Task.isCancelled { throw LLMError.cancelled }
            try await Task.sleep(for: .milliseconds(Int.random(in: 20...40)))
            if Task.isCancelled { throw LLMError.cancelled }
            produced += chunk
            onToken(chunk)
        }

        let elapsed = max(Date().timeIntervalSince(start), 0.001)
        return GenerationResult(
            text: produced,
            tokenCount: produced.count,
            elapsed: elapsed,
            tokensPerSecond: Double(produced.count) / elapsed
        )
    }
}

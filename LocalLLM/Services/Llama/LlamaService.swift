import Foundation

/// 真实推理服务：把 ObjC++ 的 LlamaBridge 适配到 LLMService 协议。
/// 所有 llama.cpp 调用在串行后台队列执行，不阻塞主线程、避免并发访问 C 状态。
/// ObjC 的 error:(NSError**) 参数被 Swift 导入为 throws，用 try/catch 处理。
final class LlamaService: LLMService, @unchecked Sendable {
    private let bridge = LlamaBridge()
    private let queue = DispatchQueue(label: "com.local.llm.llamaservice", qos: .userInitiated)

    private(set) var isLoaded: Bool = false
    private(set) var currentModelURL: URL?

    private let lock = NSLock()
    private var _generating = false
    private var generating: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _generating }
        set { lock.lock(); _generating = newValue; lock.unlock() }
    }

    func load(model url: URL, parameters: GenerationParameters) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.bridge.loadModelAtPath(
                        url.path,
                        contextLength: Int32(parameters.contextLength),
                        gpuLayers: 0 // 第一版纯 CPU
                    )
                    self.isLoaded = true
                    self.currentModelURL = url
                    c.resume()
                } catch {
                    c.resume(throwing: LLMError.modelLoadFailed(error.localizedDescription))
                }
            }
        }
    }

    func unload() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async {
                self.bridge.unload()
                self.isLoaded = false
                self.currentModelURL = nil
                c.resume()
            }
        }
    }

    func chatTemplate() async -> String? {
        await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            queue.async { c.resume(returning: self.bridge.chatTemplate()) }
        }
    }

    func modelDescription() async -> String? {
        await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            queue.async { c.resume(returning: self.bridge.modelDescription()) }
        }
    }

    /// bridge 的 generate 通过 NSError** 抛错，Swift 侧 try/catch。
    func generate(
        messages: [ChatMessage],
        parameters: GenerationParameters,
        onToken: @escaping @Sendable (String) -> Void
    ) async throws -> GenerationResult {
        guard isLoaded else { throw LLMError.modelNotFound }
        guard let prompt = messages.last(where: { $0.role == "user" })?.content, !prompt.isEmpty else {
            throw LLMError.generationFailed("没有可生成的用户消息")
        }

        let start = Date()
        generating = true

        let text: String? = await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            queue.async {
                let result = try? self.bridge.generateWithPrompt(
                    prompt,
                    maxTokens: Int32(parameters.maxTokens),
                    temperature: Float(parameters.temperature),
                    topP: Float(parameters.topP),
                    onToken: { token in onToken(token) },
                    cancelCheck: { !self.generating }
                )
                c.resume(returning: result)
            }
        }
        generating = false

        guard let text, !text.isEmpty else {
            throw LLMError.generationFailed("模型未产生输出（可能模板不兼容或已取消）")
        }
        let elapsed = max(Date().timeIntervalSince(start), 0.001)
        return GenerationResult(
            text: text,
            tokenCount: text.count,
            elapsed: elapsed,
            tokensPerSecond: Double(text.count) / elapsed
        )
    }

    func stopGenerate() { generating = false }
}

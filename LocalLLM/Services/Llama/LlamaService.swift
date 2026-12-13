import Foundation

/// 真实推理服务：把 ObjC++ 的 LlamaBridge 适配到 LLMService 协议。
/// 所有 llama.cpp 调用都在串行后台队列执行，不阻塞主线程、避免并发访问 C 状态。
/// 第一版用纯 CPU 后端（编译期 GGML_METAL=OFF，传 gpuLayers=0），先跑通真实输出。
final class LlamaService: LLMService, @unchecked Sendable {
    private let bridge = LlamaBridge()
    private let queue = DispatchQueue(label: "com.local.llm.llamaservice", qos: .userInitiated)

    private(set) var isLoaded: Bool = false
    private(set) var currentModelURL: URL?

    // isGenerating 被主线程(stopGenerate)与 llama 队列(cancelCheck)同时访问，用锁保护。
    private let lock = NSLock()
    private var _generating = false
    private var generating: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _generating }
        set { lock.lock(); _generating = newValue; lock.unlock() }
    }

    func load(model url: URL, parameters: GenerationParameters) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                var error: NSError?
                let ok = self.bridge.loadModelAtPath(
                    url.path,
                    contextLength: Int32(parameters.contextLength),
                    gpuLayers: 0, // 第一版纯 CPU；Metal 后端留到后续阶段
                    error: &error
                )
                if ok {
                    self.isLoaded = true
                    self.currentModelURL = url
                    continuation.resume()
                } else {
                    continuation.resume(throwing: LLMError.modelLoadFailed(
                        error?.localizedDescription ?? "未知错误"))
                }
            }
        }
    }

    func unload() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.bridge.unload()
                self.isLoaded = false
                self.currentModelURL = nil
                continuation.resume()
            }
        }
    }

    func chatTemplate() async -> String? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.bridge.chatTemplate()) }
        }
    }

    func modelDescription() async -> String? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.bridge.modelDescription()) }
        }
    }

    /// 生成：bridge 在后台队列逐 token 回调；onToken 由调用方切回主线程更新 UI。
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

        let text: String? = await withCheckedContinuation { continuation in
            queue.async {
                var error: NSError?
                let result = self.bridge.generateWithPrompt(
                    prompt,
                    maxTokens: Int32(parameters.maxTokens),
                    temperature: Float(parameters.temperature),
                    topP: Float(parameters.topP),
                    onToken: { token in onToken(token) },
                    cancelCheck: { !self.generating },
                    error: &error
                )
                continuation.resume(returning: result)
            }
        }
        generating = false

        guard let text, !text.isEmpty else { throw LLMError.generationFailed("模型未产生输出（可能模板不兼容或已取消）") }
        let elapsed = max(Date().timeIntervalSince(start), 0.001)
        return GenerationResult(
            text: text,
            tokenCount: text.count,
            elapsed: elapsed,
            tokensPerSecond: Double(text.count) / elapsed
        )
    }

    /// 停止生成：清标志，llama 队列在下一个 token 边界检查并中止，保留已输出内容。
    func stopGenerate() { generating = false }
}

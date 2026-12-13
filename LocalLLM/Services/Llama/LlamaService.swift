import Foundation

/// 旧推理实现（改名保留备份）：把 ObjC++ 的 LegacyLlamaBridge 适配到 LLMService 协议。
/// 新第四阶段最小测试见 Services/Runner/LocalLLMRunner.swift，与本文件无关。
/// ObjC 的 error:(NSError**) 参数被 Swift 导入为 throws，用 try/catch 保留具体错误。
final class LlamaService: LLMService, @unchecked Sendable {
    private let bridge = LegacyLlamaBridge()
    private let queue = DispatchQueue(label: "com.local.llm.llamaservice", qos: .userInitiated)

    private(set) var isLoaded: Bool = false
    private(set) var currentModelURL: URL?

    /// 最近一次生成的诊断日志（UI 显示）。
    private(set) var lastDiagnostics: String = ""

    private let lock = NSLock()
    private var _generating = false
    private var generating: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _generating }
        set { lock.lock(); _generating = newValue; lock.unlock() }
    }

    /// 调试固定参数：CPU、ctx=1024、gpuLayers=0。
    private let debugContextLength: Int32 = 1024
    private let debugRepetitionPenalty: Float = 1.1

    func load(model url: URL, parameters: GenerationParameters) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    // 调试版：强制 CPU + ctx=1024
                    try self.bridge.loadModel(atPath: url.path,
                        contextLength: self.debugContextLength, gpuLayers: 0)
                    self.isLoaded = true
                    self.currentModelURL = url
                    c.resume()
                } catch {
                    self.lastDiagnostics = self.bridge.lastDiagnostics ?? ""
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

    /// 生成结果含具体错误分类与诊断日志。
    struct GenerateOutcome {
        let text: String?
        let error: String?
        let diagnostics: String
        init(text: String?, error: String?, diagnostics: String) {
            self.text = text
            self.error = error
            self.diagnostics = diagnostics
        }
    }

    func generateDetailed(
        messages: [ChatMessage],
        parameters: GenerationParameters,
        onToken: @escaping @Sendable (String) -> Void
    ) async -> GenerateOutcome {
        guard isLoaded else {
            return GenerateOutcome(text: nil, error: "模型未加载", diagnostics: "模型未加载")
        }
        guard let prompt = messages.last(where: { $0.role == "user" })?.content, !prompt.isEmpty else {
            return GenerateOutcome(text: nil, error: "没有可生成的用户消息", diagnostics: "无用户消息")
        }

        generating = true
        let outcome: GenerateOutcome = await withCheckedContinuation { (c: CheckedContinuation<GenerateOutcome, Never>) in
            queue.async {
                var resultText: String?
                var errMsg: String?
                do {
                    // 调试固定参数：maxTokens=64, temp=0.1, topP=1.0, repPen=1.1
                    resultText = try self.bridge.generate(withPrompt: prompt,
                        maxTokens: 64,
                        temperature: 0.1,
                        topP: 1.0,
                        repetitionPenalty: self.debugRepetitionPenalty,
                        onToken: { token in onToken(token) },
                        cancelCheck: { !self.generating })
                } catch {
                    errMsg = error.localizedDescription
                }
                let diag = self.bridge.lastDiagnostics ?? ""
                c.resume(returning: GenerateOutcome(text: resultText, error: errMsg, diagnostics: diag))
            }
        }
        generating = false
        return outcome
    }

    /// LLMService 协议方法：用详细生成，错误类型化。
    func generate(
        messages: [ChatMessage],
        parameters: GenerationParameters,
        onToken: @escaping @Sendable (String) -> Void
    ) async throws -> GenerationResult {
        let start = Date()
        let outcome = await generateDetailed(messages: messages, parameters: parameters, onToken: onToken)
        self.lastDiagnostics = outcome.diagnostics
        if let err = outcome.error {
            throw LLMError.generationFailed(err)
        }
        guard let text = outcome.text, !text.isEmpty else {
            throw LLMError.generationFailed("生成失败：无输出")
        }
        let elapsed = max(Date().timeIntervalSince(start), 0.001)
        return GenerationResult(text: text, tokenCount: text.count,
                                elapsed: elapsed, tokensPerSecond: Double(text.count)/elapsed)
    }

    /// 调试：用硬编码 Qwen prompt 跑一次，返回结果与诊断（绕过 chat template）。
    func debugHardcoded() async -> GenerateOutcome {
        guard isLoaded else { return GenerateOutcome(text: nil, error: "模型未加载", diagnostics: "模型未加载") }
        generating = true
        let outcome: GenerateOutcome = await withCheckedContinuation { (c: CheckedContinuation<GenerateOutcome, Never>) in
            queue.async {
                var resultText: String?
                var errMsg: String?
                do {
                    resultText = try self.bridge.generateHardcodedPrompt(64,
                        temperature: 0.1, topP: 1.0,
                        repetitionPenalty: self.debugRepetitionPenalty,
                        onToken: { _ in },
                        cancelCheck: { !self.generating })
                } catch { errMsg = error.localizedDescription }
                c.resume(returning: GenerateOutcome(text: resultText, error: errMsg,
                                                    diagnostics: self.bridge.lastDiagnostics ?? ""))
            }
        }
        generating = false
        return outcome
    }

    func stopGenerate() { generating = false }
}

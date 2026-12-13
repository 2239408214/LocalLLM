import Foundation

/// 统一推理协议。阶段 3 只定义接口与 Mock 实现，不接入 llama.cpp。
/// AnyObject 便于生命周期管理；async 方法保证不在主线程阻塞。
protocol LLMService: AnyObject {
    var isLoaded: Bool { get }
    var currentModelURL: URL? { get }

    func load(model url: URL, parameters: GenerationParameters) async throws
    func unload() async
    func generate(
        messages: [ChatMessage],
        parameters: GenerationParameters,
        onToken: @escaping @Sendable (String) -> Void
    ) async throws -> GenerationResult
}

/// 生成参数，全部有默认值。
struct GenerationParameters: Sendable {
    var contextLength: Int = 2048
    var maxTokens: Int = 512
    var temperature: Double = 0.6
    var topP: Double = 0.9
    var gpuLayers: Int = 99
}

/// 生成结果，由推理层返回并落库。
struct GenerationResult: Sendable {
    var text: String
    var tokenCount: Int
    var elapsed: Double
    var tokensPerSecond: Double
}

/// 明确的推理错误类型，UI 负责展示。
enum LLMError: Error, LocalizedError, Sendable {
    case modelNotFound
    case fileUnreadable
    case unsupportedFormat
    case modelLoadFailed(String)
    case contextTooLong
    case generationFailed(String)
    case cancelled
    case outOfMemory

    var errorDescription: String? {
        switch self {
        case .modelNotFound: return "模型不存在"
        case .fileUnreadable: return "文件不可读"
        case .unsupportedFormat: return "文件格式不支持"
        case .modelLoadFailed(let detail): return "模型加载失败：\(detail)"
        case .contextTooLong: return "上下文过长，请缩小 contextLength 或清理会话"
        case .generationFailed(let detail): return "生成失败：\(detail)"
        case .cancelled: return "已取消"
        case .outOfMemory: return "内存不足，请卸载模型或降低上下文长度"
        }
    }
}

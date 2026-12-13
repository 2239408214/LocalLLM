import Foundation
import Observation

/// 生成参数存本地 UserDefaults，带范围校验；每次生成时读取。
@MainActor
@Observable
final class SettingsStore {
    var contextLength: Int {
        didSet { contextLength = Self.clamp(contextLength, 512...8192); persist() }
    }
    var maxTokens: Int {
        didSet { maxTokens = Self.clamp(maxTokens, 1...2048); persist() }
    }
    var temperature: Double {
        didSet { temperature = Self.clamp(temperature, 0...2); persist() }
    }
    var topP: Double {
        didSet { topP = Self.clamp(topP, 0...1); persist() }
    }
    var gpuLayers: Int {
        didSet { gpuLayers = Self.clamp(gpuLayers, 0...100); persist() }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        contextLength = Self.clamp(defaults.integer(forKey: Key.contextLength), 512...8192, fallback: 2048)
        maxTokens = Self.clamp(defaults.integer(forKey: Key.maxTokens), 1...2048, fallback: 512)
        temperature = Self.clamp(defaults.double(forKey: Key.temperature), 0...2, fallback: 0.6)
        topP = Self.clamp(defaults.double(forKey: Key.topP), 0...1, fallback: 0.9)
        gpuLayers = Self.clamp(defaults.integer(forKey: Key.gpuLayers), 0...100, fallback: 99)
    }

    var parameters: GenerationParameters {
        GenerationParameters(
            contextLength: contextLength,
            maxTokens: maxTokens,
            temperature: temperature,
            topP: topP,
            gpuLayers: gpuLayers
        )
    }

    /// 说明：UserDefaults 在首次未存值时 integer/double 返回 0，需用 fallback。
    private static func clamp(_ value: Int, _ range: ClosedRange<Int>, fallback: Int? = nil) -> Int {
        if let fallback, value == 0 { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, fallback: Double? = nil) -> Double {
        if let fallback, value == 0 { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private func persist() {
        defaults.set(contextLength, forKey: Key.contextLength)
        defaults.set(maxTokens, forKey: Key.maxTokens)
        defaults.set(temperature, forKey: Key.temperature)
        defaults.set(topP, forKey: Key.topP)
        defaults.set(gpuLayers, forKey: Key.gpuLayers)
    }

    private enum Key {
        static let contextLength = "settings.contextLength"
        static let maxTokens = "settings.maxTokens"
        static let temperature = "settings.temperature"
        static let topP = "settings.topP"
        static let gpuLayers = "settings.gpuLayers"
    }
}

import Foundation
import Observation

/// 生成参数存本地 UserDefaults，带范围校验；每次生成时读取。
/// 注意：不要用 didSet 自赋值来 clamp。@Observable 会把 didSet 展开进 setter，
/// didSet 里再给同一属性赋值会重新进入 setter，导致无限递归 → 栈溢出闪退。
/// 因此属性用 private(set)，校验与持久化放到显式 setter 方法中。
@MainActor
@Observable
final class SettingsStore {
    private(set) var contextLength: Int = 2048
    private(set) var maxTokens: Int = 512
    private(set) var temperature: Double = 0.6
    private(set) var topP: Double = 0.9
    private(set) var gpuLayers: Int = 99
    /// 破甲插件开关（持久化到 UserDefaults，默认关闭）。
    private(set) var breakArmorEnabled: Bool = false

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        contextLength = Self.clamp(defaults.integer(forKey: Key.contextLength), 512...8192, fallback: 2048)
        maxTokens = Self.clamp(defaults.integer(forKey: Key.maxTokens), 1...2048, fallback: 512)
        temperature = Self.clamp(defaults.double(forKey: Key.temperature), 0...2, fallback: 0.6)
        topP = Self.clamp(defaults.double(forKey: Key.topP), 0...1, fallback: 0.9)
        gpuLayers = Self.clamp(defaults.integer(forKey: Key.gpuLayers), 0...100, fallback: 99)
        // bool(forKey:) 未设置时返回 false，正好是默认值
        breakArmorEnabled = defaults.bool(forKey: Key.breakArmorEnabled)
    }

    // MARK: - 显式 setter：先 clamp 再持久化，不触发递归

    func setContextLength(_ value: Int) {
        let clamped = Self.clamp(value, 512...8192)
        guard clamped != contextLength else { return }
        contextLength = clamped
        persist()
    }

    func setMaxTokens(_ value: Int) {
        let clamped = Self.clamp(value, 1...2048)
        guard clamped != maxTokens else { return }
        maxTokens = clamped
        persist()
    }

    func setTemperature(_ value: Double) {
        let clamped = Self.clamp(value, 0...2)
        guard clamped != temperature else { return }
        temperature = clamped
        persist()
    }

    func setTopP(_ value: Double) {
        let clamped = Self.clamp(value, 0...1)
        guard clamped != topP else { return }
        topP = clamped
        persist()
    }

    func setGpuLayers(_ value: Int) {
        let clamped = Self.clamp(value, 0...100)
        guard clamped != gpuLayers else { return }
        gpuLayers = clamped
        persist()
    }

    /// 破甲插件开关：显式 setter，同步持久化，不触发递归。
    func setBreakArmorEnabled(_ value: Bool) {
        guard value != breakArmorEnabled else { return }
        breakArmorEnabled = value
        defaults.set(value, forKey: Key.breakArmorEnabled)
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

    /// UserDefaults 首次未存值时 integer/double 返回 0，用 fallback 兜底。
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
        static let breakArmorEnabled = "settings.breakArmorEnabled"
    }
}

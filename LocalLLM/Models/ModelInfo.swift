import Foundation
import SwiftData

// 阶段 1 只定义结构并注册进 schema，UI 与导入逻辑在阶段 5 实现。
// url 这里用 String 占位；阶段 5 会改成安全作用域 bookmark Data。
@Model
final class ModelInfo {
    var name: String
    var url: String
    var size: Int64
    var quantization: String
    var modifiedAt: Date

    init(
        name: String = "",
        url: String = "",
        size: Int64 = 0,
        quantization: String = "",
        modifiedAt: Date = Date()
    ) {
        self.name = name
        self.url = url
        self.size = size
        self.quantization = quantization
        self.modifiedAt = modifiedAt
    }
}

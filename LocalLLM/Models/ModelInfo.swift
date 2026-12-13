import Foundation
import SwiftData

// 阶段 1 定义，阶段 5 导入 GGUF 时使用。本阶段未使用。
@Model
final class ModelInfo {
    var name: String
    var url: String
    var size: Int64
    var quantization: String
    var modifiedAt: Date

    init(name: String = "", url: String = "", size: Int64 = 0,
         quantization: String = "", modifiedAt: Date = Date()) {
        self.name = name
        self.url = url
        self.size = size
        self.quantization = quantization
        self.modifiedAt = modifiedAt
    }
}

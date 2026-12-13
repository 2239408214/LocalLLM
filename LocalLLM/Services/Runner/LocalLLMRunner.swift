import Foundation

/// 第四阶段重写版：最小推理测试入口。与旧推理代码（LegacyLlamaBridge / LlamaService）完全隔离。
/// 第一版只做：加载 GGUF → tokenize → decode → 取输出 token → 打印 → 释放。
/// 不接 UI、不读会话历史、不读 chat template、无流式回调。
enum LocalLLMRunner {

    private static var didRun = false
    /// 日志文件路径（可通过「文件」App 查看并发回）。
    static let logFileName = "minimal_test.log"

    /// App 启动时自动跑一次（测试用）。找到 Documents/models 里第一个 .gguf 就跑，找不到就跳过。
    static func autoRunIfModelExists() {
        guard !didRun else { return }
        didRun = true

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("models", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let ggufs = files.filter { $0.pathExtension.lowercased() == "gguf" }.sorted { $0.lastPathComponent < $1.lastPathComponent }

        var header = "MINIMAL TEST @ \(Date())\nmodels dir = \(dir.path)\nfound gguf count = \(ggufs.count)\n"
        for g in ggufs { header += "  - \(g.lastPathComponent)\n" }

        guard let gguf = ggufs.first else {
            header += "\n没有 .gguf，最小测试跳过。\n"
            print(header)
            writeLog(header, docs: docs)
            return
        }

        header += "\n开始最小测试：\(gguf.lastPathComponent)\n"
        print(header)
        let log = runMinimalTest(modelPath: gguf.path)
        let full = header + "\n" + log
        print(full)
        writeLog(full, docs: docs)
    }

    /// 可直接调用的一次性测试入口。返回完整日志（含输出）。
    static func runMinimalTest(modelPath: String) -> String {
        let bridge = LlamaBridge()
        let log = bridge.runMinimalTest(withModelPath: modelPath)
        return (log as String) + "\n===== OUTPUT =====\n" + bridge.lastOutput
    }

    /// 把日志写到 Documents/minimal_test.log，方便从「文件」App 取出发回。
    private static func writeLog(_ text: String, docs: URL) {
        let url = docs.appendingPathComponent(logFileName)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        print("[MIN] 日志已写入: \(url.path)")
    }
}

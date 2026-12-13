import SwiftUI
import os

/// 模型页面：从 App 的 Documents/models 目录读取模型（用户手动放入），
/// 支持刷新扫描、选择、加载/卸载。目录路径显示在页面上，方便定位。
struct ModelPickerView: View {
    @Environment(AppDependencies.self) private var deps
    @State private var isBusy = false
    @State private var debugOutput: String = ""

    private static let logger = Logger(subsystem: "com.local.llm", category: "ModelPickerView")

    private var modelsDir: String {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("models", isDirectory: true).path
    }

    var body: some View {
        VStack(spacing: 0) {
            if let error = deps.modelManager.errorMessage {
                banner(text: error, color: .red)
            } else if let status = deps.modelManager.statusMessage {
                banner(text: status, color: .green)
            }

            List {
                Section("推理服务") {
                    Picker("模式", selection: Binding(
                        get: { deps.useMock },
                        set: { newValue in
                            if newValue { deps.switchToMock() } else { deps.switchToLlama() }
                        }
                    )) {
                        Text("Mock（无模型可测试）").tag(true)
                        Text("真实 llama.cpp").tag(false)
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        Text("加载状态"); Spacer()
                        Text(deps.llmService.isLoaded ? "已加载" : "未加载")
                            .foregroundStyle(deps.llmService.isLoaded ? .green : .secondary)
                    }
                }

                Section("调试：推理诊断（CPU / ctx=1024 / max=64 / temp=0.1 / topP=1.0 / rep=1.1）") {
                    Button("测试1：模板 prompt 生成") { runDebug(hardcoded: false) }
                    Button("测试2：硬编码 Qwen prompt（绕过模板）") { runDebug(hardcoded: true) }
                    if !debugOutput.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("诊断日志（请截屏发我）").font(.caption.bold())
                            Text(debugOutput).font(.system(size: 9, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                }

                Section("内置微型模型（一键下载）") {
                    if deps.modelManager.isDownloading {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(deps.modelManager.downloadStatus ?? "下载中…")
                                .font(.caption)
                            ProgressView(value: deps.modelManager.downloadProgress)
                            Button("取消下载", role: .destructive) {
                                deps.modelManager.cancelDownload()
                            }.font(.caption)
                        }
                    } else {
                        Button {
                            deps.modelManager.downloadBuiltinModel()
                        } label: {
                            Label("下载 Qwen2.5-0.5B Q4_K_M（约 379MB）", systemImage: "arrow.down.circle")
                        }
                    }
                    Text("内置 ModelScope 测试模型，下载到 App 的 models 目录，完成后自动识别。")
                        .font(.caption2).foregroundStyle(.tertiary)
                }

                Section("模型目录（也可手动放 .gguf）") {
                    Text(modelsDir)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button {
                        deps.modelManager.refresh()
                    } label: {
                        Label("刷新模型列表", systemImage: "arrow.clockwise")
                    }
                    Text("把 .gguf 放进上面的目录后，点刷新即可识别。")
                        .font(.caption2).foregroundStyle(.tertiary)
                }

                Section("已发现模型（\(deps.modelManager.models.count)）") {
                    if deps.modelManager.models.isEmpty {
                        Text("尚未发现模型，请把 .gguf 放进上面的目录后点刷新")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(deps.modelManager.models) { model in
                            modelRow(model)
                        }
                    }
                }
            }
        }
        .navigationTitle("模型")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isBusy {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    ProgressView("加载模型中…").padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    @ViewBuilder
    private func banner(text: String, color: Color) -> some View {
        HStack { Text(text).font(.caption).foregroundStyle(.white); Spacer() }
            .padding(.horizontal, 12).padding(.vertical, 8).background(color)
    }

    @ViewBuilder
    private func modelRow(_ model: LocalModel) -> some View {
        let selected = deps.modelManager.selectedModelID == model.id
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? .green : .secondary)
                Text(model.name).font(.headline).lineLimit(1)
            }
            Text(ModelManager.formatSize(model.size)).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("选择") { deps.modelManager.selectedModelID = model.id }
                Button("加载") { loadModel(model) }
                Button("卸载") { Task { await deps.llmService.unload() } }
                    .disabled(!deps.llmService.isLoaded)
            }.font(.caption)
        }.padding(.vertical, 4)
    }

    private func runDebug(hardcoded: Bool) {
        guard deps.llmService.isLoaded else {
            debugOutput = "请先加载模型"
            return
        }
        isBusy = true
        debugOutput = "生成中…"
        Task {
            let llama = deps.llamaService
            let outcome: LlamaService.GenerateOutcome
            if hardcoded {
                outcome = await llama.debugHardcoded()
            } else {
                outcome = await llama.generateDetailed(
                    messages: [ChatMessage(role: "user", content: "你好，请用一句话介绍自己。")],
                    parameters: deps.settings.parameters,
                    onToken: { _ in })
            }
            await MainActor.run {
                let header = hardcoded ? "=== 硬编码 prompt ===" : "=== 模板 prompt ==="
                debugOutput = header + "\n" +
                    (outcome.error.map { "错误：\($0)\n" } ?? "") +
                    "输出：\(outcome.text ?? "(nil)")\n\n" +
                    (outcome.diagnostics.isEmpty ? "(无诊断)" : outcome.diagnostics)
                isBusy = false
            }
        }
    }

    private func loadModel(_ model: LocalModel) {
        isBusy = true
        Task {
            await deps.llmService.unload()
            guard let url = deps.modelManager.resolvedURL(for: model) else { isBusy = false; return }
            do {
                if !deps.useMock {
                    let llama = deps.llamaService
                    try await llama.load(model: url, parameters: deps.settings.parameters)
                    if await llama.chatTemplate() == nil {
                        await llama.unload()
                        deps.modelManager.errorMessage = "模型没有 chat template，无法用于对话"
                        isBusy = false; return
                    }
                } else {
                    try await deps.llmService.load(model: url, parameters: deps.settings.parameters)
                }
                deps.modelManager.selectedModelID = model.id
            } catch { deps.modelManager.errorMessage = error.localizedDescription }
            isBusy = false
        }
    }
}

import SwiftUI
import UniformTypeIdentifiers
import os

/// 模型页面：导入 .gguf（复制到沙盒）、服务切换、选择、加载/卸载、状态与错误。
struct ModelPickerView: View {
    @Environment(AppDependencies.self) private var deps

    @State private var isImporterPresented = false
    @State private var isBusy = false

    private static let logger = Logger(subsystem: "com.local.llm", category: "ModelPickerView")
    private static let sizeFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter(); f.countStyle = .file; return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            // 顶部状态/错误提示条（成功和失败都显示，不静默）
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
                        Text("加载状态")
                        Spacer()
                        Text(deps.llmService.isLoaded ? "已加载" : "未加载")
                            .foregroundStyle(deps.llmService.isLoaded ? .green : .secondary)
                    }
                    HStack {
                        Text("当前服务")
                        Spacer()
                        Text(deps.useMock ? "MockLLMService" : "LlamaService")
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button {
                        Self.logger.info("点击导入按钮，设置 isImporterPresented=true")
                        isImporterPresented = true
                    } label: {
                        Label("导入模型（.gguf）", systemImage: "square.and.arrow.down")
                    }
                }

                Section("已导入模型（\(deps.modelManager.models.count)）") {
                    if deps.modelManager.models.isEmpty {
                        Text("尚未导入模型").foregroundStyle(.secondary)
                    } else {
                        ForEach(deps.modelManager.models) { model in
                            modelRow(model)
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                deps.modelManager.removeModel(deps.modelManager.models[index])
                            }
                        }
                    }
                }

                Section("说明") {
                    Text("导入后模型会复制到 App 内部 Documents/models，重启仍在。文件选择器如不显示 .gguf，请在「文件」App 里选择。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("模型")
        .navigationBarTitleDisplayMode(.inline)
        // fileImporter 挂在外层 VStack 上（不挂 List），用 [.item] 不过滤文件类型
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            handleImportResult(result)
        }
        .overlay {
            if isBusy {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    ProgressView("处理中…").padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    @ViewBuilder
    private func banner(text: String, color: Color) -> some View {
        HStack {
            Text(text).font(.caption).foregroundStyle(.white)
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(color)
    }

    /// 完整日志：结果、URL、文件名、大小、错误；然后交给 ModelManager 复制。
    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            Self.logger.info("fileImporter success, URL 数量=\(urls.count)")
            guard let url = urls.first else {
                deps.modelManager.errorMessage = "未选择任何文件"
                Self.logger.error("URL 列表为空")
                return
            }
            Self.logger.info("选中 URL=\(url.absoluteString, privacy: .public)")
            Self.logger.info("文件名=\(url.lastPathComponent, privacy: .public)")
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            Self.logger.info("选中文件大小=\(size) 字节")
            isBusy = true
            // 结果回调在主线程，直接调用；复制完成后清 busy（状态条由 ModelManager 更新）
            deps.modelManager.handleSelectedFile(url)
            isBusy = false
        case .failure(let error):
            Self.logger.error("fileImporter failure: \(error.localizedDescription, privacy: .public)")
            deps.modelManager.errorMessage = "选择文件失败：\(error.localizedDescription)"
            deps.modelManager.statusMessage = nil
            isBusy = false
        }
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
            Text(ModelManager.formatSize(model.size))
                .font(.caption).foregroundStyle(.secondary)
            Text(model.url.path).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            HStack(spacing: 12) {
                Button("选择") { deps.modelManager.selectedModelID = model.id }
                Button("加载") { loadModel(model) }
                Button("卸载") { Task { await deps.llmService.unload() } }
                    .disabled(!deps.llmService.isLoaded)
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
    }

    private func loadModel(_ model: LocalModel) {
        isBusy = true
        Task {
            await deps.llmService.unload()
            guard let url = deps.modelManager.resolvedURL(for: model) else {
                isBusy = false
                return
            }
            do {
                if !deps.useMock {
                    let llama = deps.llamaService
                    try await llama.load(model: url, parameters: deps.settings.parameters)
                    let template = await llama.chatTemplate()
                    if template == nil {
                        await llama.unload()
                        deps.modelManager.errorMessage = "模型没有 chat template，无法用于对话"
                        isBusy = false
                        return
                    }
                } else {
                    try await deps.llmService.load(model: url, parameters: deps.settings.parameters)
                }
                deps.modelManager.selectedModelID = model.id
            } catch {
                deps.modelManager.errorMessage = error.localizedDescription
            }
            isBusy = false
        }
    }
}

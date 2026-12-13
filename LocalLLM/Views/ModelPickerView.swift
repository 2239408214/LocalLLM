import SwiftUI
import UniformTypeIdentifiers

/// 模型页面：服务切换（Mock/真实）、导入 .gguf、列表、选择、加载/卸载、状态与错误。
struct ModelPickerView: View {
    @Environment(AppDependencies.self) private var deps

    @State private var isImporterPresented = false
    @State private var isBusy = false

    private static let sizeFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter(); f.countStyle = .file; return f
    }()

    var body: some View {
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
                Button { isImporterPresented = true } label: {
                    Label("导入模型（.gguf）", systemImage: "square.and.arrow.down")
                }
            }

            Section("已导入模型") {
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
                Text("真实模式需先导入 1.5B 级别小模型（如 Qwen 1.5B Q4_K_M），contextLength 2048、maxTokens 128。第一版用 CPU 后端，加载与生成需数秒。chat template 从模型读取，读不到会明确报错。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top) {
            if let error = deps.modelManager.errorMessage {
                Text(error).font(.caption).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.red).clipShape(Capsule()).padding(.top, 4)
            }
        }
        .overlay {
            if isBusy {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    ProgressView("加载模型中…").padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [UTType(filenameExtension: "gguf") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { deps.modelManager.importModel(from: url) }
            case .failure(let error):
                deps.modelManager.errorMessage = "选择文件失败：\(error.localizedDescription)"
            }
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
            Text(Self.sizeFormatter.string(fromByteCount: model.size))
                .font(.caption).foregroundStyle(.secondary)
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

    /// 切换模型：先卸载旧模型，解析安全作用域，按当前服务加载；真实模式检查 chat template。
    private func loadModel(_ model: LocalModel) {
        isBusy = true
        Task {
            await deps.llmService.unload()
            guard let url = deps.modelManager.resolvedURL(for: model) else {
                isBusy = false
                return
            }
            defer { deps.modelManager.releaseAccess(for: url) }
            do {
                if !deps.useMock {
                    // 真实模式：加载后读取 chat template，读不到则明确报错并卸载。
                    let llama = deps.llamaService
                    try await llama.load(model: url, parameters: deps.settings.parameters)
                    let template = await llama.chatTemplate()
                    if template == nil {
                        await llama.unload()
                        deps.modelManager.errorMessage = "模型没有 chat template，无法用于对话（本版本不默认 ChatML）"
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

import SwiftUI
import UniformTypeIdentifiers

/// 模型页面：导入 .gguf、列表、选择、加载/卸载、状态与错误提示。
struct ModelPickerView: View {
    @Environment(AppDependencies.self) private var deps

    @State private var isImporterPresented = false
    @State private var isBusy = false

    private static let sizeFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter(); f.countStyle = .file; return f
    }()

    var body: some View {
        List {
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

            Section("推理服务") {
                HStack {
                    Text("加载状态")
                    Spacer()
                    Text(deps.llmService.isLoaded ? "已加载" : "未加载")
                        .foregroundStyle(deps.llmService.isLoaded ? .green : .secondary)
                }
                HStack {
                    Text("服务类型")
                    Spacer()
                    Text(deps.llmService is MockLLMService ? "MockLLMService" : "未定义")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .safeAreaInset(edge: .top) {
            if let error = deps.modelManager.errorMessage {
                Text(error).font(.caption).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.red).clipShape(Capsule()).padding(.top, 4)
            }
        }
        .overlay {
            if isBusy { ProgressView().padding().background(.regularMaterial, in: Capsule()) }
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

    /// 切换模型：先卸载旧模型，解析新模型安全作用域，再加载；结束释放作用域。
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
                try await deps.llmService.load(model: url, parameters: deps.settings.parameters)
                deps.modelManager.selectedModelID = model.id
            } catch {
                deps.modelManager.errorMessage = error.localizedDescription
            }
            isBusy = false
        }
    }
}

import SwiftUI
import os

/// 模型页面：导入 .gguf（UIDocumentPicker → 复制沙盒）、服务切换、选择、加载/卸载。
/// 页面顶部有一段"调试日志"区，直接把每步状态显示在屏幕上，无需连 Xcode 也能排查。
struct ModelPickerView: View {
    @Environment(AppDependencies.self) private var deps

    @State private var showPicker = false
    @State private var isBusy = false
    @State private var tapCount = 0
    @State private var debugLog: [String] = []

    private static let logger = Logger(subsystem: "com.local.llm", category: "ModelPickerView")

    var body: some View {
        VStack(spacing: 0) {
            // 可见状态条：成功/失败/进度都显示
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
                    HStack { Text("加载状态"); Spacer()
                        Text(deps.llmService.isLoaded ? "已加载" : "未加载")
                            .foregroundStyle(deps.llmService.isLoaded ? .green : .secondary) }
                }

                Section {
                    Button {
                        tapCount += 1
                        log("点击导入 #\(tapCount)，准备弹出选择器")
                        showPicker = true
                    } label: {
                        HStack {
                            Label("导入模型（.gguf）", systemImage: "square.and.arrow.down")
                            Spacer()
                            Text("点击 \(tapCount) 次").font(.caption).foregroundStyle(.secondary)
                        }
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

                // 屏幕内调试日志：把每步显示出来，便于你直接告诉我卡在哪
                Section("调试日志（导入时请截屏这段）") {
                    if debugLog.isEmpty {
                        Text("（暂无日志）").foregroundStyle(.secondary).font(.caption2)
                    } else {
                        ForEach(debugLog, id: \.self) { line in
                            Text(line).font(.caption2).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    Button("清空日志") { debugLog.removeAll() }
                }
            }
        }
        .navigationTitle("模型")
        .navigationBarTitleDisplayMode(.inline)
        // 用 UIKit 文档选择器，不用 .fileImporter
        .sheet(isPresented: $showPicker) {
            DocumentPicker { urls in
                log("选择器返回 \(urls.count) 个 URL")
                handlePicked(urls)
            } onCancel: {
                log("选择器取消")
                showPicker = false
            }
        }
        .overlay {
            if isBusy {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    ProgressView("复制模型中…（大文件需几秒）").padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private func log(_ line: String) {
        debugLog.append(line)
        if debugLog.count > 30 { debugLog.removeFirst() }
        Self.logger.info("\(line, privacy: .public)")
    }

    @ViewBuilder
    private func banner(text: String, color: Color) -> some View {
        HStack { Text(text).font(.caption).foregroundStyle(.white); Spacer() }
            .padding(.horizontal, 12).padding(.vertical, 8).background(color)
    }

    /// 处理选中的 URL：直接调 ModelManager 复制（复制在主线程同步做，379MB 会卡几秒但有进度遮罩）。
    private func handlePicked(_ urls: [URL]) {
        showPicker = false
        guard let url = urls.first else { log("错误：URL 列表为空"); return }
        log("选中文件名=\(url.lastPathComponent)")
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        log("文件大小=\(size) 字节（约 \(size/1024/1024) MB）")
        isBusy = true
        deps.modelManager.handleSelectedFile(url)
        isBusy = false
        log("处理完成；模型数=\(deps.modelManager.models.count)")
        if let err = deps.modelManager.errorMessage { log("错误：\(err)") }
        if let st = deps.modelManager.statusMessage { log("状态：\(st)") }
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
            Text(model.url.path).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            HStack(spacing: 12) {
                Button("选择") { deps.modelManager.selectedModelID = model.id }
                Button("加载") { loadModel(model) }
                Button("卸载") { Task { await deps.llmService.unload() } }
                    .disabled(!deps.llmService.isLoaded)
            }.font(.caption)
        }.padding(.vertical, 4)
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

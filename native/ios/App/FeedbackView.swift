import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import KidSproutCore
import PhotosUI
#else
import AppKit
#endif

struct FeedbackButton: View {
    @State private var showingFeedback = false

    var body: some View {
        Button { showingFeedback = true } label: {
            HStack {
                Label("意见反馈", systemImage: "bubble.left.and.text.bubble.right")
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).accessibilityHidden(true)
            }.frame(minHeight: 44)
        }
        .buttonStyle(SproutCardButton())
        .foregroundStyle(Sprout.green)
        .accessibilityIdentifier("openFeedback")
        .sheet(isPresented: $showingFeedback) { FeedbackView() }
    }
}

private struct FeedbackView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var submission = FeedbackSubmission()
    @State private var draft = FeedbackDraft()
    @State private var operation: Task<Void, Never>?
    @State private var imageError: String?
    @State private var preview: FeedbackScreenshot?
    @State private var confirmClose = false
    @State private var copied = false
    #if os(iOS)
    @State private var picked = [PhotosPickerItem]()
    #else
    @State private var pickingFiles = false
    #endif

    private var busy: Bool { operation != nil }
    private var locked: Bool { busy || submission.awaitingReceipt || submission.conflicted }
    private var canSubmit: Bool {
        !busy && !submission.conflicted && (submission.awaitingReceipt || draft.validationError == nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let id = submission.receipt {
                        receipt(id)
                    } else {
                        form.disabled(locked)
                    }
                }
                .padding(20)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if submission.receipt == nil { actions }
            }
            .background(Sprout.background)
            .foregroundStyle(Sprout.ink)
            .navigationTitle("意见反馈")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(busy ? "停止" : "关闭") {
                        if busy { operation?.cancel() }
                        else if submission.awaitingReceipt && !submission.conflicted { confirmClose = true }
                        else { dismiss() }
                    }
                    .accessibilityIdentifier("closeFeedback")
                }
            }
            .confirmationDialog("提交结果尚未确认，关闭后将无法在这里重试获取回执。", isPresented: $confirmClose, titleVisibility: .visible) {
                Button("关闭反馈", role: .destructive) { dismiss() }
                Button("返回", role: .cancel) {}
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .tint(Sprout.green)
        .interactiveDismissDisabled(busy || submission.awaitingReceipt)
        .onDisappear { operation?.cancel() }
        .sheet(item: $preview) { screenshot in
            NavigationStack {
                FeedbackImage(screenshot: screenshot).padding()
                    .navigationTitle("截图预览")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { preview = nil } }
                    }
            }.frame(idealWidth: 560, idealHeight: 640)
        }
        #if os(macOS)
        .frame(minWidth: 430, idealWidth: 520, minHeight: 420, idealHeight: 680)
        #else
        .presentationDetents([.large]).presentationCompactAdaptation(.fullScreenCover)
        #endif
    }

    @ViewBuilder private var form: some View {
        Picker("反馈类型", selection: $draft.category) {
            Text("问题").tag(FeedbackDraft.Category.bug)
            Text("建议").tag(FeedbackDraft.Category.suggestion)
            Text("其他").tag(FeedbackDraft.Category.other)
        }.pickerStyle(.segmented)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("反馈内容").font(.headline)
                Spacer()
                Text(verbatim: "\(draft.characterCount) / 2000")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(draft.characterCount > 2000 ? Sprout.orange : Sprout.muted)
            }
            TextField("请描述遇到的问题或建议，也可以只发截图", text: $draft.content, axis: .vertical)
                .lineLimit(4...8).textFieldStyle(.plain)
                .padding(14).background(Sprout.panel, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Sprout.line))
                .accessibilityLabel("反馈内容").accessibilityIdentifier("feedbackContent")
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("截图").font(.headline)
                Text("\(draft.screenshots.count) / 3").font(.footnote).foregroundStyle(Sprout.muted)
                Spacer()
                if draft.screenshots.count < 3 { addScreenshot }
            }
            if !draft.screenshots.isEmpty {
                HStack(spacing: 10) {
                    ForEach(draft.screenshots) { screenshot in
                        VStack(spacing: 0) {
                            Button { preview = screenshot } label: {
                                FeedbackImage(screenshot: screenshot).frame(maxWidth: .infinity).frame(height: 76)
                            }.buttonStyle(.plain).accessibilityLabel("预览截图")
                            Button("移除") {
                                draft.screenshots.removeAll { $0.id == screenshot.id }
                                imageError = nil
                            }.buttonStyle(.plain).frame(minHeight: 44)
                        }
                    }
                }
            }
            if let imageError { Text(imageError).foregroundStyle(Sprout.orange).font(.footnote) }
            Text("请由家长提交，先遮住孩子的面孔、姓名等隐私信息。截图发布后，任何持有链接的人都能查看。")
                .font(.footnote).foregroundStyle(Sprout.muted).lineSpacing(3)
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("联系邮箱（选填）").font(.headline)
            TextField("方便我们就此反馈联系您", text: $draft.email)
                #if os(iOS)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled().textFieldStyle(.plain)
                .padding(14).background(Sprout.panel, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Sprout.line))
                .accessibilityLabel("联系邮箱（选填）").accessibilityIdentifier("feedbackEmail")
            Text("反馈及截图保留 90 天。正文、邮箱和原图仅供开发者处理反馈。")
                .font(.footnote).foregroundStyle(Sprout.muted).lineSpacing(3)
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            if let error = draft.validationError, !locked,
               !draft.content.isEmpty || !draft.email.isEmpty {
                Text(error).foregroundStyle(Sprout.orange).font(.footnote)
            } else if let failure = submission.failure, !busy {
                Text(failure).foregroundStyle(Sprout.orange).font(.footnote)
            }
            if busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(submission.progress ?? "正在处理截图…")
                }.frame(minHeight: 48)
            } else if !submission.conflicted {
                Button(submission.awaitingReceipt ? "重试获取回执" : "提交反馈") {
                    guard operation == nil else { return }
                    operation = Task {
                        defer { operation = nil }
                        await submission.submit(draft)
                    }
                }
                .buttonStyle(BigButton()).disabled(!canSubmit).opacity(canSubmit ? 1 : 0.5)
                .accessibilityIdentifier("submitFeedback")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: .infinity).background(.regularMaterial)
    }

    private var addScreenshot: some View {
        #if os(iOS)
        PhotosPicker(selection: $picked, maxSelectionCount: max(1, 3 - draft.screenshots.count),
                     selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current) {
            Label("添加截图", systemImage: "photo.badge.plus").frame(minHeight: 44)
        }
        .accessibilityIdentifier("addScreenshot")
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            prepareImages(count: items.count) { index in
                try await items[index].loadTransferable(type: Data.self) ?? Data()
            }
        }
        #else
        Button { pickingFiles = true } label: { Label("添加截图", systemImage: "photo.badge.plus") }
            .accessibilityIdentifier("addScreenshot")
            .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.png, .jpeg, .webP], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                prepareImages(count: urls.count) { index in
                    try await Task.detached(priority: .userInitiated) {
                        let url = urls[index]
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return try Data(contentsOf: url, options: .mappedIfSafe)
                    }.value
                }
            }
        #endif
    }

    private func prepareImages(count: Int, read: @escaping (Int) async throws -> Data) {
        guard !locked else { return }
        guard count + draft.screenshots.count <= 3 else { imageError = "最多可添加 3 张截图。"; return }
        imageError = nil
        operation = Task {
            defer { operation = nil }
            var images = [FeedbackScreenshot]()
            do {
                for index in 0..<count {
                    let data = try await read(index)
                    try Task.checkCancellation()
                    let image = try await Task.detached(priority: .userInitiated) {
                        try FeedbackScreenshot(imageData: data)
                    }.value
                    try Task.checkCancellation()
                    images.append(image)
                }
                draft.screenshots += images
            } catch {
                if !Task.isCancelled { imageError = "未能添加截图，请选择 32 MB 以内的静态 PNG、JPEG 或 WebP 图片。" }
            }
        }
    }

    private func receipt(_ id: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(Sprout.green)
            Text("已收到您的反馈").font(.title2.bold())
            Text("感谢您帮助我们改进萌呀。").foregroundStyle(Sprout.muted)
            Panel {
                Text("回执编号").font(.headline)
                Text(verbatim: id).font(.body.monospaced()).textSelection(.enabled)
                Button(copied ? "已复制" : "复制编号") {
                    #if os(iOS)
                    UIPasteboard.general.string = id
                    #else
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(id, forType: .string)
                    #endif
                    copied = true
                }.frame(minHeight: 44)
            }
            Button("完成") { dismiss() }.buttonStyle(BigButton())
        }.padding(.top, 24)
    }
}

private struct FeedbackImage: View {
    let screenshot: FeedbackScreenshot

    var body: some View {
        if let image = NativeBitmap(data: screenshot.jpeg) {
            #if os(iOS)
            Image(uiImage: image).resizable().scaledToFit()
            #else
            Image(nsImage: image).resizable().scaledToFit()
            #endif
        }
    }
}

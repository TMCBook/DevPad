import SwiftUI
import PencilKit

/// Notebook editor: one PencilKit canvas per page on top of the paper template,
/// plus a page strip along the bottom. Pages and strokes load from the backend on demand,
/// and drawing autosaves.
struct EditorView: View {
    @ObservedObject var notebook: Notebook
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var pageIndex = 0
    @StateObject private var controller = CanvasController()
    @State private var showRename = false
    @State private var showRenamePage = false
    @State private var titleDraft = ""

    // Code blocks
    @StateObject private var runs = RunCoordinator()
    @AppStorage("recognizer") private var recognizerRaw = RecognizerChoice.apple.rawValue
    @AppStorage("runPlace") private var runPlaceRaw = RunPlace.device.rawValue
    @State private var visualizing: VisualizedRun?
    @State private var readingBlock: UUID?
    @State private var blockError: String?

    private var recognizer: RecognizerChoice { RecognizerChoice(rawValue: recognizerRaw) ?? .apple }
    private var runPlace: RunPlace { RunPlace(rawValue: runPlaceRaw) ?? .device }

    private var ready: Bool { notebook.pagesLoaded && !notebook.pages.isEmpty }
    private var safeIndex: Int { max(0, min(pageIndex, notebook.pages.count - 1)) }
    private var currentPageId: UUID? { ready ? notebook.pages[safeIndex].id : nil }

    var body: some View {
        Group {
            if ready {
                VStack(spacing: 0) {
                    GeometryReader { geo in
                        let pad: CGFloat = 16
                        let scale = max(0.1, min((geo.size.width - pad * 2) / PageSize.width,
                                                 (geo.size.height - pad * 2) / PageSize.height))
                        pageCanvas(scale: scale)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .background(Color(white: 0.93))
                    Divider()
                    PageStrip(notebook: notebook, pageIndex: $pageIndex, onAdd: addPage)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(notebook.title)
        .navigationBarTitleDisplayMode(.inline)
        .background(RunnerHost(runner: runs.device).frame(width: 1, height: 1).opacity(0))
        .task {
            runs.server = ServerRunner(api: store.api)
            await store.loadPages(notebook)
        }
        .task(id: currentPageId) {
            guard let id = currentPageId else { return }
            await store.loadPage(notebook, pageId: id)
            let hasBlocks = !(notebook.pages.first { $0.id == id }?.blocks.isEmpty ?? true)
            if hasBlocks && runPlace == .device { runs.device.warmUp() }   // start loading Python before Run
        }
        .sheet(item: $visualizing) { VisualizerSheet(run: $0) }
        .alert("Code block", isPresented: Binding(
            get: { blockError != nil },
            set: { if !$0 { blockError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blockError ?? "")
        }
        .onDisappear { Task { await store.flush(notebook) } }
        .onChange(of: scenePhase) { phase in
            if phase != .active { Task { await store.flush(notebook) } }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { controller.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                Button { controller.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                Button(action: addBlock) { Image(systemName: "chevron.left.forwardslash.chevron.right") }
                    .disabled(!ready || !(notebook.pages[safeIndex].isLoaded))
                    .accessibilityLabel("Add code block")
                Menu {
                    Picker("Read handwriting with", selection: $recognizerRaw) {
                        ForEach(RecognizerChoice.allCases) { choice in
                            Text(choice.title).tag(choice.rawValue)
                        }
                    }
                    Text(recognizer.detail)
                    Divider()
                    Picker("Run code", selection: $runPlaceRaw) {
                        ForEach(RunPlace.allCases) { place in
                            Text(place.title).tag(place.rawValue)
                        }
                    }
                    Divider()
                    Button(role: .destructive, action: restartPage) {
                        Label("Restart (forget this page's variables)", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(!ready)
                } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Code settings")
                Menu {
                    Picker("Paper", selection: templateBinding) {
                        ForEach(PageTemplate.allCases) { t in
                            Text(t.label).tag(t)
                        }
                    }
                } label: { Image(systemName: "square.grid.3x3") }
                    .disabled(!ready)
                Button(action: addPage) { Image(systemName: "doc.badge.plus") }
                    .disabled(!ready)
                Button(role: .destructive, action: deletePage) { Image(systemName: "trash") }
                    .disabled(!ready || notebook.pages.count <= 1)
                Menu {
                    Button("Rename notebook") {
                        titleDraft = notebook.title
                        showRename = true
                    }
                    Button("Rename page") {
                        titleDraft = ready ? notebook.pages[safeIndex].title : ""
                        showRenamePage = true
                    }
                    .disabled(!ready)
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("Rename notebook", isPresented: $showRename) {
            TextField("Name", text: $titleDraft)
            Button("Save") {
                let n = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !n.isEmpty { Task { await store.renameNotebook(notebook, to: n) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename page", isPresented: $showRenamePage) {
            TextField("Title", text: $titleDraft)   // an empty title makes the page untitled again
            Button("Save") {
                if let id = currentPageId {
                    let t = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { await store.renamePage(id, to: t, in: notebook) }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func pageCanvas(scale: CGFloat) -> some View {
        let page = notebook.pages[safeIndex]
        let pageId = page.id
        ZStack(alignment: .topLeading) {
            PaperView(template: page.template)
            if page.isLoaded {
                PageCanvasView(
                    drawing: Binding(
                        get: { notebook.pages.first { $0.id == pageId }?.drawing ?? PKDrawing() },
                        set: { newDrawing in
                            guard let i = notebook.pages.firstIndex(where: { $0.id == pageId }) else { return }
                            notebook.pages[i].drawing = newDrawing
                            store.drawingChanged(in: notebook, pageId: pageId)
                        }
                    ),
                    controller: controller
                )
                ForEach(Array(page.blocks.enumerated()), id: \.element.id) { index, block in
                    blockView(block, label: "Block \(index + 1)", pageId: pageId)
                        .offset(x: block.frame.minX, y: block.frame.minY)
                }
            } else if store.failedPages.contains(pageId) {
                VStack(spacing: 12) {
                    Text("Couldn't load this page").foregroundColor(.secondary)
                    Button("Retry") { Task { await store.loadPage(notebook, pageId: pageId) } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .coordinateSpace(name: "page")   // code blocks measure drags in page points
        .frame(width: PageSize.width, height: PageSize.height, alignment: .topLeading)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: PageSize.width * scale, height: PageSize.height * scale, alignment: .topLeading)
        .shadow(color: .black.opacity(0.25), radius: 8)
        .id(pageId) // new canvas (and undo history) per page
    }

    // MARK: - Code blocks

    private func blockView(_ block: CodeBlock, label: String, pageId: UUID) -> some View {
        let id = block.id
        let update = { (ink: Bool, change: (inout CodeBlock) -> Void) in
            store.updateBlock(id, in: notebook, pageId: pageId, ink: ink, change)
        }
        return CodeBlockView(
            block: block,
            label: label,
            output: runs.outputs[id],
            isRunning: runs.running == id,
            isReading: readingBlock == id,
            canRun: runs.running == nil,
            actions: CodeBlockActions(
                setCode: { code in update(false) { $0.code = code } },
                setInk: { drawing in update(true) { $0.ink = drawing } },
                setFrame: { frame in update(false) { $0.frame = frame } },
                setMode: { mode in update(false) { $0.mode = mode } },
                run: { runBlock(id, label: label, pageId: pageId) },
                visualize: {
                    if let output = runs.outputs[id] { visualizing = VisualizedRun(title: label, trace: output.trace) }
                },
                readHandwriting: { readHandwriting(id, pageId: pageId) },
                clearOutput: { runs.clearOutput(id) },
                delete: {
                    runs.clearOutput(id)
                    Task { await store.deleteBlock(id, in: notebook, pageId: pageId) }
                }
            )
        )
    }

    /// The block as it is now (the views' copies can be a moment old).
    private func currentBlock(_ id: UUID, pageId: UUID) -> CodeBlock? {
        notebook.pages.first { $0.id == pageId }?.blocks.first { $0.id == id }
    }

    /// Adds a block under the lowest one on the page (or near the top of an empty page).
    private func addBlock() {
        guard let pageId = currentPageId, let page = notebook.pages.first(where: { $0.id == pageId }) else { return }
        let size = CodeBlock.defaultSize
        let below = page.blocks.map(\.frame.maxY).max().map { $0 + 40 } ?? 80
        let frame = CGRect(origin: CGPoint(x: (PageSize.width - size.width) / 2,
                                           y: min(below, PageSize.height - size.height - 20)),
                           size: size)
        if runPlace == .device { runs.device.warmUp() }
        Task { _ = await store.addBlock(to: notebook, pageId: pageId, frame: frame) }
    }

    private func runBlock(_ id: UUID, label: String, pageId: UUID) {
        guard let block = currentBlock(id, pageId: pageId) else { return }
        let place = runPlace
        Task { await runs.run(block, label: label, pageId: pageId, place: place) }
    }

    /// Reads the block's handwriting with the chosen reader and puts the code in the block (in Type mode, so it can
    /// be corrected before running). The handwriting stays, in case the reading was wrong.
    private func readHandwriting(_ id: UUID, pageId: UUID) {
        guard let block = currentBlock(id, pageId: pageId), readingBlock == nil else { return }
        let choice = recognizer
        readingBlock = id
        Task {
            defer { readingBlock = nil }
            do {
                let code = choice == .devpad
                    ? try await store.recognizeOnServer(id, in: notebook, pageId: pageId)
                    : try await HandwritingReader.read(block.ink, with: choice)
                store.updateBlock(id, in: notebook, pageId: pageId) {
                    $0.code = code
                    $0.mode = .type
                }
            } catch {
                blockError = error.localizedDescription
            }
        }
    }

    private func restartPage() {
        guard let pageId = currentPageId else { return }
        let ids = notebook.pages.first { $0.id == pageId }?.blocks.map(\.id) ?? []
        Task { await runs.restart(pageId: pageId, blockIds: ids) }
    }

    private var templateBinding: Binding<PageTemplate> {
        Binding(
            get: { ready ? notebook.pages[safeIndex].template : .blank },
            set: { newValue in
                if let id = currentPageId { store.setTemplate(newValue, for: id, in: notebook) }
            }
        )
    }

    private func addPage() {
        guard ready else { return }
        let template = notebook.pages[safeIndex].template
        let at = safeIndex + 1
        Task {
            if let landed = await store.addPage(to: notebook, at: at, template: template) { pageIndex = landed }
        }
    }

    private func deletePage() {
        guard let id = currentPageId else { return }
        Task {
            if await store.deletePage(from: notebook, pageId: id) {
                pageIndex = max(0, min(pageIndex, notebook.pages.count - 1))
            }
        }
    }
}

struct PageStrip: View {
    @ObservedObject var notebook: Notebook
    @Binding var pageIndex: Int
    let onAdd: () -> Void

    private let thumbWidth: CGFloat = 64

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(notebook.pages.enumerated()), id: \.element.id) { index, page in
                    let selected = index == pageIndex
                    VStack(spacing: 2) {
                        PageThumbnail(page: page)
                            .frame(width: thumbWidth, height: thumbWidth / PageSize.ratio)
                            .overlay(
                                Rectangle().stroke(selected ? Color.accentColor : Color.black.opacity(0.2),
                                                   lineWidth: selected ? 3 : 1)
                            )
                            .onTapGesture { pageIndex = index }
                        Text(page.title.isEmpty ? "\(index + 1)" : page.title)
                            .font(.caption)
                            .lineLimit(1)
                            .frame(width: thumbWidth)
                    }
                }
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .frame(width: thumbWidth, height: thumbWidth / PageSize.ratio)
                        .background(Color(white: 0.93))
                        .cornerRadius(4)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color.white)
    }
}

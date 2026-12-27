import SwiftUI
import PencilKit
import PhotosUI

struct NotebookEditor: View {
    @EnvironmentObject private var store: NotebookStore
    @EnvironmentObject private var aiSettings: AISettings
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme
    /// The appearance the page follows; see `PageAppearance.followedScheme`.
    @State private var pageColorScheme: ColorScheme?
    @AppStorage("fingerDrawing") private var fingerDrawing = false
    @AppStorage(PageAppearance.preferenceKey) private var darkPages = false
    @StateObject private var canvasController = CanvasController()
    @State private var currentPageID: UUID?
    @State private var pageEntryPosition: PageEntryPosition = .top
    @State private var drawing = PKDrawing()
    @State private var shapes: [NoteShape] = []
    @State private var pendingShapes: [NoteShape]?
    @State private var mode: CanvasMode = .ink
    @State private var pendingDrawing: PKDrawing?
    @State private var saveTask: Task<Void, Never>?
    @State private var inkSaveFailed = false
    @State private var shapeSaveFailed = false
    @State private var pageLoadError: String?
    @State private var showPages = false
    @State private var shareFile: ShareFile?
    @State private var confirmingClear = false
    @State private var confirmingDelete = false
    @State private var rename = false
    @State private var title = ""
    @StateObject private var aiChat = DrawingAIChat()
    @State private var showAIChat = false
    /// Bumped when a page's saved content changes, so only that page's thumbnail re-renders.
    @State private var pageRevisions: [UUID: Int] = [:]
    @State private var thumbnails = ThumbnailCache()
    @State private var choosingPhoto = false
    @State private var photoSelection: PhotosPickerItem?
    @State private var choosingImageFile = false
    @State private var readingHandwriting = false
    let notebookID: UUID
    /// The page to open first, such as one found by search.
    var initialPageID: UUID?
    /// Shows or hides the library sidebar beside the page.
    @Binding var showSidebar: Bool
    let onBack: () -> Void

    private var notebook: Notebook? { store.notebook(id: notebookID) }
    private var page: NotePage? { notebook?.pages.first { $0.id == currentPageID } }
    private var pageIndex: Int { notebook?.pages.firstIndex { $0.id == currentPageID } ?? 0 }
    private func isDark(_ page: NotePage?) -> Bool {
        PageAppearance.isDark(enabled: darkPages, colorScheme: pageColorScheme ?? colorScheme, hasPDFBackground: page?.backgroundFile != nil)
    }
    /// The stored setting is the opposite, so existing installations keep their choice.
    private var touchToScroll: Binding<Bool> { Binding(get: { !fingerDrawing }, set: { fingerDrawing = !$0 }) }
    private var saveFailed: Bool { inkSaveFailed || shapeSaveFailed }

    var body: some View {
        editor
            .onChange(of: colorScheme, initial: true) { _, scheme in
                pageColorScheme = PageAppearance.followedScheme(app: scheme, current: pageColorScheme, phase: scenePhase)
            }
            .onChange(of: scenePhase) { _, phase in
                pageColorScheme = PageAppearance.followedScheme(app: colorScheme, current: pageColorScheme, phase: phase)
            }
    }

    /// Kept apart from `body` so the compiler can type-check both quickly.
    private var editor: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                if showPages { pageRail.frame(width: sizeClass == .compact ? 105 : 140) }
                if let pageLoadError {
                    ContentUnavailableView {
                        Label("This page needs attention", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(pageLoadError + " This page has not been changed. You can open another page or import an editable backup from the library.")
                    }
                } else if let page {
                    DrawingCanvas(
                        pageID: page.id,
                        drawing: drawing,
                        paper: page.paper,
                        backgroundURL: store.backgroundURL(notebookID: notebookID, pageID: page.id),
                        imageDirectory: store.imageDirectory(notebookID: notebookID),
                        fingerDrawing: fingerDrawing,
                        darkPage: isDark(page),
                        controller: canvasController,
                        onChange: { changed in drawingChanged(changed, pageID: page.id) },
                        shapes: shapes,
                        mode: mode,
                        onShapesChange: { changed in shapesChanged(changed, pageID: page.id) },
                        canGoPrevious: pageIndex > 0,
                        // Swiping past the last page's bottom edge adds a new page.
                        canGoNext: true,
                        entryPosition: pageEntryPosition,
                        onPageTurn: { direction in turnPage(direction, from: page.id) }
                    )
                    .id(page.id)
                    .accessibilityLabel("Drawing page \(pageIndex + 1)")
                    .overlay(alignment: .bottomTrailing) {
                        if aiSettings.canUseChat { aiButton(pageID: page.id) }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .background(Theme.background)
        .navigationTitle(notebook?.title ?? "Notebook")
        // The top bar replaces the navigation bar, so the page gets its height.
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            guard currentPageID == nil, let pages = notebook?.pages, let first = pages.first else { return }
            loadPage(pages.first { $0.id == initialPageID }?.id ?? first.id)
        }
        .onDisappear { aiChat.cancel(); _ = flush() }
        .onChange(of: aiSettings.sharingConsent) { resetAIChat() }
        .onChange(of: aiSettings.apiKey) { resetAIChat() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                canvasController.discardTransientMarks()
                _ = flush()
            }
        }
        .sheet(item: $shareFile, onDismiss: { canvasController.focus() }) { item in ShareSheet(urls: item.urls) }
        .sheet(isPresented: $readingHandwriting, onDismiss: { canvasController.focus() }) {
            HandwritingTextSheet(drawing: drawing) { text in
                canvasController.addText(text, color: .black)
                // Shapes mode, so the new text box can be moved and resized straight away.
                mode = .shapes
            }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $photoSelection, matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: photoSelection) { _, item in
            guard let item, let pageID = currentPageID else { return }
            photoSelection = nil
            Task { @MainActor in
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        store.errorMessage = "The photo could not be loaded."
                        return
                    }
                    addImage(data, pageID: pageID)
                } catch { store.errorMessage = error.localizedDescription }
            }
        }
        .fileImporter(isPresented: $choosingImageFile, allowedContentTypes: [.image]) { result in
            guard let pageID = currentPageID else { return }
            switch result {
            case .success(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do { addImage(try Data(contentsOf: url), pageID: pageID) }
                catch { store.errorMessage = error.localizedDescription }
            case .failure(let error):
                store.errorMessage = error.localizedDescription
            }
        }
        .onChange(of: rename) { _, isPresented in
            if !isPresented { canvasController.focus() }
        }
        .alert("Clear this page?", isPresented: $confirmingClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear page", role: .destructive) { canvasController.clear() }
        } message: { Text("Removes all handwriting, drawings, text, shapes, and images. The paper and imported PDF stay in place. You can undo this while the page is open.") }
        .alert("Delete this page?", isPresented: $confirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete page", role: .destructive) { deleteCurrentPage() }
        } message: { Text("The page and its handwriting will be permanently removed. Export an editable backup first to keep a copy.") }
        .alert("Rename notebook", isPresented: $rename) {
            TextField("Notebook title", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.renameNotebook(id: notebookID, title: title) }
        }
    }

    /// One row for navigation, tools, and page actions. A compact window gets a second row.
    private var topBar: some View {
        VStack(spacing: 0) {
            if sizeClass == .compact {
                HStack(spacing: 4) {
                    navigationButtons
                    Text(notebook?.title ?? "Notebook").font(.headline).foregroundStyle(Theme.ink)
                        .lineLimit(1).frame(maxWidth: .infinity)
                    pageActions
                }
                .frame(height: 44)
                .avoidingWindowControls(.leading)
            }
            HStack(spacing: 4) {
                if sizeClass != .compact {
                    navigationButtons
                    BarSeparator()
                }
                ToolControls(mode: $mode, controller: canvasController, darkPage: isDark(page)) { source in
                    switch source {
                    case .photos: choosingPhoto = true
                    case .files: choosingImageFile = true
                    }
                }
                .disabled(pageLoadError != nil)
                if sizeClass != .compact {
                    BarSeparator()
                    pageActions
                }
            }
            .frame(height: 52)
            .avoidingWindowControls(sizeClass == .compact ? [] : .leading)
        }
        .padding(.horizontal, 12)
        .background(Theme.surface.opacity(0.95), ignoresSafeAreaEdges: .top)
    }

    private var navigationButtons: some View {
        HStack(spacing: 0) {
            Button(action: onBack) { Image(systemName: "chevron.left").barIcon(width: 36) }
                .accessibilityLabel("Back to Notebooks").help("Back to Notebooks")
            Button { showPages.toggle() } label: {
                Image(systemName: "sidebar.left").barIcon(width: 36, highlight: showPages ? Theme.accent : nil)
            }
            .accessibilityLabel(showPages ? "Hide pages" : "Show pages")
            .help(showPages ? "Hide pages" : "Show pages")
        }
        .barStyle()
        .fixedSize()
    }

    private var pageActions: some View {
        HStack(spacing: 0) {
            Toggle(isOn: touchToScroll) { Label("Touch to Scroll", systemImage: "hand.point.up.left") }
                .toggleStyle(BarToggleStyle())
                .help("Touch to Scroll: on, one finger moves the page. Off, one finger uses the selected tool.")
            Menu {
                Button("Page as PNG image", systemImage: "photo") { export(.png) }
                Button("Entire notebook as PDF", systemImage: "doc.richtext") { export(.pdf) }
                Button("Editable notebook backup", systemImage: "externaldrive") { export(.backup) }
            } label: { barLabel("Share or export", symbol: "square.and.arrow.up") }
            .help("Share or export")
            .disabled(pageLoadError != nil)
            Menu {
                Section(notebook?.title ?? "Notebook") {
                    // A dark page needs the dark appearance, chosen in the library sidebar.
                    if colorScheme == .dark {
                        Toggle("Dark pages", systemImage: "moon", isOn: $darkPages)
                            .disabled(page?.backgroundFile != nil)
                    }
                    Button("Handwriting as text", systemImage: "text.viewfinder") { if flush() { readingHandwriting = true } }
                        .disabled(drawing.strokes.isEmpty || pageLoadError != nil)
                    Button("Add page", systemImage: "plus.rectangle.on.rectangle") { addPage() }
                    Menu("Paper", systemImage: page?.paper.symbol ?? "rectangle") {
                        ForEach(PaperStyle.allCases) { style in
                            Button {
                                if let page { store.setPaper(notebookID: notebookID, pageID: page.id, paper: style) }
                            } label: {
                                Label(style.title, systemImage: page?.paper == style ? "checkmark" : style.symbol)
                            }
                        }
                    }
                    .disabled(page?.backgroundFile != nil || pageLoadError != nil)
                    Button("Rename notebook", systemImage: "pencil") { title = notebook?.title ?? ""; rename = true }
                    Button("Clear page", systemImage: "eraser", role: .destructive) { confirmingClear = true }
                        .disabled(pageLoadError != nil)
                    Button("Delete page", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                        .disabled((notebook?.pages.count ?? 0) <= 1)
                }
                // A compact window shows one column at a time; there, Back leads to the library.
                if sizeClass != .compact {
                    Toggle("Library sidebar", systemImage: "sidebar.squares.left", isOn: $showSidebar.animation())
                }
            } label: { barLabel("Page options", symbol: "ellipsis.circle") }
            .help("Page options")
        }
        .barStyle()
        .fixedSize()
    }

    private func barLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).labelStyle(.iconOnly).barIcon(width: 36)
    }

    private func resetAIChat() {
        showAIChat = false
        aiChat.newThread()
    }

    private func aiButton(pageID: UUID) -> some View {
        Button {
            showAIChat = true
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
                .overlay { Circle().strokeBorder(Theme.accent.opacity(0.2)) }
                .shadow(color: .black.opacity(0.09), radius: 5, y: 2)
        }
        .buttonStyle(.plain)
        .padding(14)
        .accessibilityLabel("Drawing AI")
        .popover(isPresented: $showAIChat, arrowEdge: .bottom) {
            DrawingAIChatView(chat: aiChat, provider: aiSettings.provider,
                              model: aiSettings.model, imageInput: aiSettings.imageInput,
                              pageNumber: pageIndex + 1, pageCount: notebook?.pages.count ?? 1) {
                guard aiSettings.canUseChat, currentPageID == pageID, pageLoadError == nil else { return }
                guard flush() else {
                    aiChat.errorMessage = "Retry saving the page before asking AI to edit it."
                    return
                }
                let original = AIPageContent(drawing: drawing, shapes: shapes)
                let info = AIPageState.PageInfo(number: pageIndex + 1, count: notebook?.pages.count ?? 1,
                                                paper: page?.paper ?? .ruled,
                                                hasPDFBackground: page?.backgroundFile != nil,
                                                shownDark: isDark(page),
                                                pen: canvasController.currentInk,
                                                backgroundURL: store.backgroundURL(notebookID: notebookID, pageID: pageID),
                                                imageDirectory: store.imageDirectory(notebookID: notebookID))
                aiChat.send(settings: aiSettings, page: original, info: info,
                            selectedObjectID: canvasController.selectedShape?.id) { changed in
                    guard currentPageID == pageID,
                          canvasController.applyAIPage(changed, replacing: original, pageID: pageID) else {
                        return .pageChanged
                    }
                    // Both layers are saved by flush; report a failure of either so the chat
                    // doesn't present a half-saved edit as done.
                    guard changed == original || flush() else { return .saveFailed }
                    return .applied
                }
            } onClose: {
                showAIChat = false
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button { previousPage() } label: { Image(systemName: "chevron.left") }
                .disabled(pageIndex == 0).accessibilityLabel("Previous page")
            Text("\(pageIndex + 1) / \(notebook?.pages.count ?? 1)")
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.ink)
            Button { nextPage() } label: { Image(systemName: "chevron.right") }
                .disabled(pageIndex >= (notebook?.pages.count ?? 1) - 1).accessibilityLabel("Next page")
            Spacer()
            if pageLoadError != nil {
                Label("Page unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.secondary)
            } else if saveFailed {
                Button("Retry save", systemImage: "exclamationmark.arrow.circlepath") { _ = flush() }
                    .foregroundStyle(.red)
            } else {
                Label(pendingDrawing == nil && pendingShapes == nil ? "Saved locally" : "Saving…", systemImage: pendingDrawing == nil && pendingShapes == nil ? "checkmark.circle" : "circle.dotted")
                    .foregroundStyle(Theme.secondary)
            }
            if sizeClass != .compact {
                Divider().frame(height: 12)
                Label(fingerDrawing ? "Finger draws" : "Finger scrolls", systemImage: fingerDrawing ? "hand.draw" : "hand.point.up.left")
                    .foregroundStyle(Theme.secondary)
            }
        }
        .font(.caption2)
        .imageScale(.small)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(Theme.surface.opacity(0.85))
    }

    private var pageRail: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                HStack {
                    Text("PAGES").font(.system(size: 10, weight: .semibold)).tracking(1.5)
                    Spacer()
                    Text("\(notebook?.pages.count ?? 0)").font(.caption)
                }
                .foregroundStyle(Theme.secondary)
                ForEach(Array((notebook?.pages ?? []).enumerated()), id: \.element.id) { index, item in
                    Button { switchPage(item.id) } label: {
                        VStack(spacing: 7) {
                            PagePreview(
                                notebookID: notebookID,
                                page: item,
                                revision: pageRevisions[item.id, default: 0],
                                cache: thumbnails,
                                dark: isDark(item),
                                activeDrawing: item.id == currentPageID ? drawing : nil,
                                activeShapes: item.id == currentPageID ? shapes : nil
                            )
                            .aspectRatio(0.75, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .overlay { RoundedRectangle(cornerRadius: 3).stroke(item.id == currentPageID ? Theme.accent : Theme.secondary.opacity(0.25), lineWidth: item.id == currentPageID ? 2 : 1) }
                            Text("\(index + 1)").font(.caption.monospacedDigit())
                                .foregroundStyle(item.id == currentPageID ? Theme.accent : Theme.secondary)
                        }
                        .padding(.horizontal, 4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Page \(index + 1)")
                    .accessibilityAddTraits(item.id == currentPageID ? .isSelected : [])
                }
                Button("Add page", systemImage: "plus") { addPage() }.font(.caption)
            }
            .padding(16)
        }
        .background(Theme.sidebar.opacity(0.8))
    }

    private func drawingChanged(_ changed: PKDrawing, pageID: UUID) {
        guard currentPageID == pageID else { return }
        drawing = changed
        pendingDrawing = changed
        inkSaveFailed = false
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(400)) }
            catch { return }
            persist(changed, pageID: pageID)
        }
    }

    private func persist(_ changed: PKDrawing, pageID: UUID) {
        do {
            try store.saveDrawing(changed, notebookID: notebookID, pageID: pageID)
            pendingDrawing = nil
            inkSaveFailed = false
            pageRevisions[pageID, default: 0] += 1
        } catch {
            inkSaveFailed = true
            store.errorMessage = error.localizedDescription
        }
    }

    private func shapesChanged(_ changed: [NoteShape], pageID: UUID) {
        guard currentPageID == pageID else { return }
        shapes = changed
        pendingShapes = changed
        persistShapes(changed, pageID: pageID)
    }

    private func persistShapes(_ changed: [NoteShape], pageID: UUID) {
        do {
            try store.saveShapes(changed, notebookID: notebookID, pageID: pageID)
            pendingShapes = nil
            shapeSaveFailed = false
            pageRevisions[pageID, default: 0] += 1
        } catch {
            shapeSaveFailed = true
            store.errorMessage = error.localizedDescription
        }
    }

    /// Flush before page changes, exports, and backgrounding to preserve the most recent stroke.
    @discardableResult
    private func flush() -> Bool {
        saveTask?.cancel()
        guard let id = currentPageID, pageLoadError == nil else { return true }
        let latest = canvasController.finishEditing(pageID: id) ?? pendingDrawing ?? drawing
        if pendingDrawing != nil || latest.dataRepresentation() != drawing.dataRepresentation() {
            drawing = latest
            persist(latest, pageID: id)
        }
        let latestShapes = canvasController.finishShapes(pageID: id) ?? pendingShapes ?? shapes
        if pendingShapes != nil || latestShapes != shapes {
            shapes = latestShapes
            persistShapes(latestShapes, pageID: id)
        }
        return !saveFailed
    }

    private func loadPage(_ id: UUID, entryPosition: PageEntryPosition = .top) {
        resetAIChat()
        pageEntryPosition = entryPosition
        currentPageID = id
        do {
            try PageRenderer.validateBackground(store.backgroundURL(notebookID: notebookID, pageID: id))
            drawing = try store.drawingForExport(notebookID: notebookID, pageID: id)
            shapes = try store.shapes(notebookID: notebookID, pageID: id)
            pageLoadError = nil
            inkSaveFailed = store.hasUnsavedDrawing(notebookID: notebookID, pageID: id)
            shapeSaveFailed = store.hasUnsavedShapes(notebookID: notebookID, pageID: id)
            pendingDrawing = inkSaveFailed ? drawing : nil
            pendingShapes = shapeSaveFailed ? shapes : nil
        } catch {
            drawing = PKDrawing()
            shapes = []
            pageLoadError = error.localizedDescription
            pendingDrawing = nil
            pendingShapes = nil
            inkSaveFailed = false
            shapeSaveFailed = false
        }
    }

    private func switchPage(_ id: UUID, entryPosition: PageEntryPosition = .top) {
        guard id != currentPageID, flush() else { return }
        loadPage(id, entryPosition: entryPosition)
    }

    private func turnPage(_ direction: PageTurnDirection, from sourcePageID: UUID) {
        guard currentPageID == sourcePageID, let pages = notebook?.pages else { return }
        let target = pageIndex + (direction == .next ? 1 : -1)
        if direction == .next && target == pages.count { addPage(); return }
        guard pages.indices.contains(target) else { return }
        switchPage(pages[target].id, entryPosition: direction == .previous ? .bottom : .top)
    }

    /// Copies a picture into the notebook and places it on the page it was chosen for.
    private func addImage(_ data: Data, pageID: UUID) {
        guard currentPageID == pageID, pageLoadError == nil else { return }
        do {
            let imported = try store.importImage(data, notebookID: notebookID)
            guard canvasController.addImage(filename: imported.filename, size: imported.size, pageID: pageID) else { return }
            // Select mode so the new picture can be moved and resized straight away.
            mode = .shapes
        } catch { store.errorMessage = error.localizedDescription }
    }

    private func addPage() {
        guard flush() else { return }
        if let id = store.addPage(notebookID: notebookID, paper: page?.paper ?? .ruled) { loadPage(id) }
    }

    private func previousPage() {
        guard let pages = notebook?.pages, pageIndex > 0 else { return }
        switchPage(pages[pageIndex - 1].id)
    }

    private func nextPage() {
        guard let pages = notebook?.pages, pageIndex + 1 < pages.count else { return }
        switchPage(pages[pageIndex + 1].id)
    }

    private func deleteCurrentPage() {
        guard let id = currentPageID, let pages = notebook?.pages, pages.count > 1, flush() else { return }
        let replacement = pages[pageIndex == 0 ? 1 : pageIndex - 1].id
        store.deletePage(notebookID: notebookID, pageID: id)
        if notebook?.pages.contains(where: { $0.id == id }) == false { loadPage(replacement) }
    }

    private enum ExportKind { case png, pdf, backup }

    private func export(_ kind: ExportKind) {
        guard flush(), pageLoadError == nil, let notebook, let page else { return }
        do {
            let url: URL
            switch kind {
            case .png:
                let savedDrawing = try store.drawingForExport(notebookID: notebookID, pageID: page.id)
                url = try PageRenderer.png(drawing: savedDrawing, paper: page.paper, backgroundURL: store.backgroundURL(notebookID: notebookID, pageID: page.id), shapes: shapes,
                                           imageDirectory: store.imageDirectory(notebookID: notebookID))
            case .pdf:
                url = try PageRenderer.pdf(notebook: notebook, store: store)
            case .backup:
                url = try store.exportBackup(notebookID: notebookID)
            }
            shareFile = ShareFile(urls: [url])
        } catch { store.errorMessage = error.localizedDescription }
    }
}

/// Rendered thumbnails by page, so scrolling the lazy rail doesn't re-read and re-render pages.
private final class ThumbnailCache {
    struct Key: Hashable { let page: UUID; let revision: Int; let paper: PaperStyle; let background: String?; let dark: Bool }
    private var images: [UUID: (key: Key, image: UIImage)] = [:]

    func image(for key: Key) -> UIImage? {
        images[key.page].flatMap { $0.key == key ? $0.image : nil }
    }
    func store(_ image: UIImage, for key: Key) { images[key.page] = (key, image) }
}

private struct PagePreview: View {
    @EnvironmentObject private var store: NotebookStore
    let notebookID: UUID
    let page: NotePage
    let revision: Int
    let cache: ThumbnailCache
    let dark: Bool
    let activeDrawing: PKDrawing?
    let activeShapes: [NoteShape]?
    @State private var image: UIImage?

    private var key: ThumbnailCache.Key {
        .init(page: page.id, revision: revision, paper: page.paper, background: page.backgroundFile, dark: dark)
    }

    var body: some View {
        Group {
            if let image = image ?? cache.image(for: key) { Image(uiImage: image).resizable().scaledToFit() }
            else { Rectangle().fill(dark ? Color(uiColor: PageAppearance.darkPaper) : .white) }
        }
        .task(id: key) {
            let key = key
            if let cached = cache.image(for: key) { image = cached; return }
            let ink = activeDrawing ?? store.drawing(notebookID: notebookID, pageID: page.id)
            let pageShapes = activeShapes ?? (try? store.shapes(notebookID: notebookID, pageID: page.id)) ?? []
            let rendered = PageRenderer.thumbnail(drawing: ink, paper: page.paper, backgroundURL: store.backgroundURL(notebookID: notebookID, pageID: page.id), shapes: pageShapes,
                                                  imageDirectory: store.imageDirectory(notebookID: notebookID), dark: dark)
            cache.store(rendered, for: key)
            image = rendered
        }
    }
}

private extension View {
    /// In a resized window, iPadOS 26 puts its close and resize buttons over the top leading corner.
    @ViewBuilder
    func avoidingWindowControls(_ edges: Edge.Set) -> some View {
        if #available(iOS 26.0, *) { containerCornerOffset(edges, sizeToFit: true) } else { self }
    }
}

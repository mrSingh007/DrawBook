import PencilKit
import SwiftUI

extension HandwritingRecognizer {
    /// Recognized lines from top to bottom; pieces beside each other share a line.
    static func text(from lines: [HandwritingLine]) -> String {
        rows(from: lines).map(\.text).joined(separator: "\n")
    }

    static func rows(from lines: [HandwritingLine]) -> [HandwrittenRow] {
        var rows: [[HandwritingLine]] = []
        for line in lines.sorted(by: { $0.bounds.midY < $1.bounds.midY }) {
            if let last = rows.last?.last, abs(last.bounds.midY - line.bounds.midY) < min(last.bounds.height, line.bounds.height) / 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { row in
            let row = row.sorted { $0.bounds.minX < $1.bounds.minX }
            return HandwrittenRow(text: row.map(\.text).joined(separator: " "), alternatives: row.flatMap(\.alternatives))
        }
    }
}

/// One row of a page's handwriting with the less likely readings of its parts.
struct HandwrittenRow: Codable, Equatable {
    let text: String
    let alternatives: [String]
}

/// Shows a page's handwriting as text to correct, copy, share, or place on the page.
struct HandwritingTextSheet: View {
    @Environment(\.dismiss) private var dismiss
    let drawing: PKDrawing
    let addToPage: (String) -> Void
    @State private var text: String?
    @State private var copied = false
    @State private var failed = false
    @State private var attempt = 0

    private var content: String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var fitsPage: Bool {
        content.utf8.count <= 4_000 && ShapeRenderer.textFitsPage(content, width: ShapeRenderer.newTextWidth,
                                                                  fontSize: NoteShape(kind: .text, frame: .zero).fontSize)
    }

    var body: some View {
        NavigationStack {
            Group {
                if failed {
                    ContentUnavailableView {
                        Label("Handwriting couldn't be read", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("Your page is unchanged.")
                    } actions: {
                        Button("Try Again") { failed = false; attempt += 1 }.buttonStyle(.borderedProminent)
                    }
                } else if text == nil {
                    ProgressView("Reading handwriting on this iPad…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if text == "" {
                    ContentUnavailableView("No handwriting recognized", systemImage: "text.viewfinder",
                                           description: Text("Larger, separate letters are easier to read."))
                } else {
                    editor
                }
            }
            .navigationTitle("Handwriting as Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task(id: attempt) {
            guard text == nil else { return }
            let lines = await HandwritingRecognizer.recognizeIfPossible(drawing)
            guard !Task.isCancelled else { return }
            text = lines.map(HandwritingRecognizer.text(from:))
            failed = lines == nil
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            // A space keeps the editor open when all text is deleted.
            TextEditor(text: Binding(get: { text ?? "" }, set: { text = $0.isEmpty ? " " : $0; copied = false }))
                .accessibilityLabel("Recognized text")
                .padding(6)
                .scrollContentBackground(.hidden)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
            Text(fitsPage ? "Recognized on this iPad. Check it for mistakes; your handwriting stays as it is."
                          : "This text is too long for one text box. Shorten it to add it to the page, or copy it.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = content
                    copied = true
                }
                ShareLink(item: content)
                Spacer()
                Button("Add to Page", systemImage: "text.badge.plus") { addToPage(content); dismiss() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!fitsPage)
            }
            .buttonStyle(.bordered)
            .disabled(content.isEmpty)
        }
        .padding()
    }
}

/// Finds words on the pages of the library: typed text at once, handwriting as each page is read.
@MainActor
final class PageSearch: ObservableObject {
    struct Match: Identifiable, Equatable {
        /// Copied and restored notebooks keep their page IDs, so a page ID alone can appear twice.
        var id: String { "\(notebookID)/\(pageID)" }
        let notebookID: UUID
        let pageID: UUID
        let title: String
        let pageNumber: Int
        /// The line the words are on.
        let line: String
    }

    @Published private(set) var matches: [Match] = []
    @Published private(set) var isSearching = false

    /// Shorter queries match nearly every page.
    static func isSearchable(_ query: String) -> Bool { trimmed(query).count >= 2 }
    private static func trimmed(_ query: String) -> String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    func search(_ query: String, in notebooks: [Notebook], store: NotebookStore) async {
        matches = []
        isSearching = Self.isSearchable(query)
        guard isSearching else { return }
        // A newer search owns the results once this one is cancelled.
        defer { if !Task.isCancelled { isSearching = false } }
        // Wait for a pause in typing before reading pages.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let query = Self.trimmed(query)
        for notebook in notebooks {
            for (index, page) in notebook.pages.enumerated() {
                let typed = page.shapes.compactMap(\.text)
                var line = Self.line(containing: query, in: typed)
                if line == nil {
                    line = Self.line(containing: query, in: await store.handwriting(notebookID: notebook.id, pageID: page.id))
                }
                // Saved text comes back at once; let the interface run between pages.
                await Task.yield()
                guard !Task.isCancelled else { return }
                if let line {
                    matches.append(Match(notebookID: notebook.id, pageID: page.id, title: notebook.title, pageNumber: index + 1, line: line))
                }
            }
        }
    }

    static func line(containing query: String, in texts: [String]) -> String? {
        for text in texts {
            for line in text.split(whereSeparator: \.isNewline) where line.localizedStandardContains(query) { return String(line) }
        }
        return nil
    }

    /// Cursive words are often right only in a less likely reading; the row is shown as it was read.
    static func line(containing query: String, in rows: [HandwrittenRow]) -> String? {
        let row = rows.first { $0.text.localizedStandardContains(query) }
            ?? rows.first { $0.alternatives.contains { $0.localizedStandardContains(query) } }
        return row?.text
    }
}

/// Pages found by the library's search field.
struct PageSearchResults: View {
    let matches: [PageSearch.Match]
    let isSearching: Bool
    let open: (PageSearch.Match) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("ON YOUR PAGES").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(Theme.secondary)
                if isSearching { ProgressView().controlSize(.small).accessibilityLabel("Searching pages") }
            }
            ForEach(matches) { match in
                Button { open(match) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "text.magnifyingglass").accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(match.line).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(2)
                            Text("\(match.title) · Page \(match.pageNumber)").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                    }
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(Theme.accent)
                    .padding(13)
                    .background(Theme.surface.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

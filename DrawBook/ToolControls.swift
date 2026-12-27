import SwiftUI
import PencilKit

enum ImageSource { case photos, files }

/// The drawing tools in the middle of the editor's single top bar.
struct ToolControls: View {
    @Binding var mode: CanvasMode
    @ObservedObject var controller: CanvasController
    /// Colors are stored for white paper; on a dark page the controls show and pick what the page shows.
    var darkPage = false
    var onAddImage: (ImageSource) -> Void = { _ in }
    @StateObject private var preferences = ToolPreferences()
    /// The active tool, which may be the eraser, lasso, or laser. Until one is tapped it is the remembered pen.
    @State private var tool: Brush?
    /// Where the style options are open. The selected tool and the style button show the same options.
    @State private var stylePopover: StyleAnchor?
    @State private var showingShapes = false
    @State private var textEdit: TextEdit?

    /// The tools' position in the scrolling area, which shows whether some are out of sight.
    @State private var toolsFrame = CGRect.zero
    @State private var toolAreaWidth: CGFloat = 0
    private static let toolArea = "toolArea"
    @State private var barWidth: CGFloat = 0
    private static let toolWidth: CGFloat = 34
    private static let toolSpacing: CGFloat = 3
    private static let edgeButtonWidth: CGFloat = 28

    private enum StyleAnchor: Equatable { case tool(Brush), button }

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 0) {
                Button { controller.undo() } label: { Image(systemName: "arrow.uturn.backward").barIcon(width: 32) }
                    .disabled(!controller.canUndo).accessibilityLabel("Undo").help("Undo")
                Button { controller.redo() } label: { Image(systemName: "arrow.uturn.forward").barIcon(width: 32) }
                    .disabled(!controller.canRedo).accessibilityLabel("Redo").help("Redo")
            }
            .fixedSize()
            BarSeparator()
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    tools.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.toolArea)) } action: { toolsFrame = $0 }
                }
                .coordinateSpace(.named(Self.toolArea))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolAreaWidth = $0 }
                // In a narrow window the current tool can lie outside the visible part.
                .onAppear { scroll.scrollTo(currentToolIndex, anchor: .center) }
                .onChange(of: barWidth) { _, _ in scroll.scrollTo(currentToolIndex, anchor: .center) }
                .overlay(alignment: .leading) {
                    if toolsFrame.minX < -4 {
                        moreToolsButton("chevron.compact.left", edge: .leading) { showPreviousTools(scroll) }
                    }
                }
                .overlay(alignment: .trailing) {
                    if toolsFrame.maxX > toolAreaWidth + 4 {
                        moreToolsButton("chevron.compact.right", edge: .trailing) { showMoreTools(scroll) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            BarSeparator()
            selectionActions
            styleButton
        }
        .barStyle()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .onAppear { applyBrush() }
        .onChange(of: preferences.settings) { _, _ in if mode == .ink { applyBrush() } }
        .sheet(item: $textEdit) { edit in
            TextEditSheet(target: edit.target, controller: controller) { text in
                if let target = edit.target {
                    guard controller.selectedShape?.id == target.id,
                          controller.selectedShape?.text == target.text else { return }
                    controller.updateSelectedText(text)
                } else {
                    controller.addText(text, color: preferences.settings.shapeColor)
                }
            }
        }
    }

    /// Each tool's id is its position, so the edge buttons can page through them.
    private var tools: some View {
        let brushCount = Brush.available.count
        return HStack(spacing: Self.toolSpacing) {
            ForEach(Array(Brush.available.enumerated()), id: \.element) { index, item in
                brushButton(item).id(index)
            }
            toolButton("Shapes", symbol: "square.on.circle", selected: mode == .shapes) {
                mode = .shapes
                showingShapes.toggle()
            }
            .popover(isPresented: $showingShapes, arrowEdge: .top) {
                shapeOptions.toolbarPopover(width: 310)
            }
            .id(brushCount)
            toolButton("Add Text", symbol: "text.badge.plus", selected: false) {
                mode = .shapes
                textEdit = TextEdit(target: nil)
            }
            .id(brushCount + 1)
            Menu {
                Button("Photo Library", systemImage: "photo.on.rectangle") { onAddImage(.photos) }
                Button("Files", systemImage: "folder") { onAddImage(.files) }
            } label: {
                Image(systemName: "photo.badge.plus").foregroundStyle(Theme.secondary).barIcon(width: Self.toolWidth)
            }
            .accessibilityLabel("Add Image")
            .help("Add Image")
            .id(brushCount + 2)
            toolButton("Ruler", symbol: "ruler", selected: controller.rulerActive && mode == .ink) {
                if mode != .ink { mode = .ink; applyBrush() }
                controller.toggleRuler()
            }
            .id(brushCount + 3)
        }
        .frame(height: 44)
    }

    private var currentToolIndex: Int {
        mode == .shapes ? Brush.available.count : Brush.available.firstIndex(of: brush) ?? 0
    }

    /// Scrolls to the first tool that is cut off or covered at the trailing edge.
    private func showMoreTools(_ scroll: ScrollViewProxy) {
        let clearEdge = toolAreaWidth - toolsFrame.minX - Self.edgeButtonWidth
        let index = Int(((clearEdge - Self.toolWidth) / (Self.toolWidth + Self.toolSpacing)).rounded(.down)) + 1
        scroll.scrollTo(min(index, Brush.available.count + 3), anchor: UnitPoint(x: edgeInset, y: 0.5))
    }

    /// Scrolls to the last tool that is cut off or covered at the leading edge.
    private func showPreviousTools(_ scroll: ScrollViewProxy) {
        let clearEdge = Self.edgeButtonWidth - toolsFrame.minX
        let index = Int((clearEdge / (Self.toolWidth + Self.toolSpacing)).rounded(.up)) - 1
        scroll.scrollTo(max(index, 0), anchor: UnitPoint(x: 1 - edgeInset, y: 0.5))
    }

    /// The scroll anchor that places a tool just clear of an edge button.
    private var edgeInset: CGFloat {
        min((Self.edgeButtonWidth + 2) / max(toolAreaWidth - Self.toolWidth, 1), 0.5)
    }

    /// Covers the edge of the tools while more of them lie beyond it, and scrolls to them.
    private func moreToolsButton(_ symbol: String, edge: HorizontalEdge, action: @escaping () -> Void) -> some View {
        Button { withAnimation { action() } } label: {
            Image(systemName: symbol)
                .foregroundStyle(Theme.secondary)
                .frame(width: Self.edgeButtonWidth, height: 44, alignment: edge == .leading ? .leading : .trailing)
                .background(LinearGradient(colors: [Theme.surface, Theme.surface, Theme.surface.opacity(0)],
                                           startPoint: edge == .leading ? .leading : .trailing,
                                           endPoint: edge == .leading ? .trailing : .leading))
                .contentShape(Rectangle())
        }
        .accessibilityLabel(edge == .leading ? "Previous tools" : "More tools")
    }

    /// Actions for the selected object stay outside the scrolling tools, so they are always in sight.
    private var selectionActions: some View {
        HStack(spacing: 0) {
            if mode == .shapes, let selectedText {
                toolButton("Edit Text", symbol: "character.cursor.ibeam", selected: false) {
                    textEdit = TextEdit(target: selectedText)
                }
            }
            if mode == .shapes && controller.selectedShape != nil {
                Button(role: .destructive) { controller.deleteSelectedShape() } label: {
                    Image(systemName: "trash").barIcon(width: Self.toolWidth)
                }
                .foregroundStyle(.red)
                .accessibilityLabel("Delete selected object")
                .help("Delete selected object")
            }
        }
        .fixedSize()
    }

    /// Shows the current color and size, so the options are also found without a second tap on the tool.
    private var styleButton: some View {
        Button { stylePopover = stylePopover == .button ? nil : .button } label: {
            HStack(spacing: 6) {
                if mode == .laser {
                    Circle().fill(.red).frame(width: 24, height: 24)
                } else if canStyle {
                    Circle().fill(pageColor.wrappedValue)
                        .overlay { Circle().stroke(Theme.swatchRing, lineWidth: 1) }
                        .frame(width: 24, height: 24)
                } else {
                    Image(systemName: "lineweight").frame(width: 24, height: 24)
                }
                if canResize {
                    Text(activeWidth.wrappedValue, format: .number.precision(.fractionLength(0...1)))
                        .font(.caption.monospacedDigit())
                }
            }
            .barIcon(width: 60)
        }
        .disabled(!canResize)
        .accessibilityLabel(mode == .laser ? "Laser color: red, fades after three seconds" : styleTitle)
        .accessibilityValue(canResize ? sizeDescription : "")
        .help(styleTitle)
        .popover(isPresented: isShowingStyle(at: .button), arrowEdge: .top) {
            styleOptions.toolbarPopover(width: 300)
        }
        .fixedSize()
    }

    private func isShowingStyle(at anchor: StyleAnchor) -> Binding<Bool> {
        Binding(get: { stylePopover == anchor }, set: { shown in
            if shown { stylePopover = anchor } else if stylePopover == anchor { stylePopover = nil }
        })
    }

    private var brush: Brush { tool ?? preferences.settings.pen }
    private var canStyle: Bool {
        (mode == .shapes && controller.selectedShape?.kind != .image) || (mode == .ink && brush.isInk)
    }
    private var isErasing: Bool { mode == .ink && brush == .eraser }
    private var canResize: Bool { canStyle || isErasing }
    private var selectedText: NoteShape? { controller.selectedShape.flatMap { $0.kind == .text ? $0 : nil } }
    private var isStylingText: Bool { mode == .shapes && selectedText != nil }
    private var styleTitle: String {
        if isStylingText { return "Text color and size" }
        if isErasing { return "Eraser size" }
        if mode == .ink && !brush.isInk { return "No options for this tool" }
        return mode == .shapes ? "Shape color and line width" : "Pen color, opacity, and size"
    }
    private var sizeDescription: String { "\(activeWidth.wrappedValue.formatted()) points" }
    private var sizeTitle: String {
        if isStylingText { return "Font size" }
        return mode == .shapes ? "Shape line width" : isErasing ? "Eraser diameter" : "Brush size"
    }
    private var sizeRange: ClosedRange<Double> {
        if isStylingText { return NoteShape.fontSizes }
        return isErasing ? ToolSettings.eraserWidths : ToolSettings.inkWidths
    }
    private var sizePresets: [Double] {
        if isStylingText { return [12, 18, 24, 36, 48] }
        return isErasing ? [8, 16, 24, 48, 80] : [1, 3, 6, 12, 24]
    }

    private func isSelected(_ item: Brush) -> Bool {
        mode == .laser ? item == .laser : mode == .ink && brush == item
    }

    private func brushButton(_ item: Brush) -> some View {
        let selected = isSelected(item)
        let tint: Color = item == .laser ? .red : Theme.accent
        return Button { select(item) } label: {
            Group {
                if item.isInk {
                    BrushNib(brush: item, color: shown(preferences.settings[item].color))
                        .frame(width: BrushNib.size.width, height: BrushNib.size.height)
                } else {
                    Image(systemName: item.symbol).font(.system(size: 21, weight: .regular))
                }
            }
            .foregroundStyle(selected ? tint : Theme.ink)
            .barIcon(width: Self.toolWidth, highlight: selected ? tint : nil)
        }
        .accessibilityLabel(item.title)
        .accessibilityHint(selected && canResize ? "Tap again for \(styleTitle.lowercased())" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(item.title)
        .popover(isPresented: isShowingStyle(at: .tool(item)), arrowEdge: .top) {
            styleOptions.toolbarPopover(width: 300)
        }
    }

    /// The first tap picks a tool; another tap on it opens its color, opacity, and size.
    private func select(_ item: Brush) {
        showingShapes = false
        if isSelected(item) {
            if canResize { stylePopover = stylePopover == .tool(item) ? nil : .tool(item) }
            return
        }
        stylePopover = nil
        if item == .laser { mode = .laser; return }
        tool = item
        preferences.settings.use(item)
        mode = .ink
        applyBrush()
    }

    private func toolButton(_ title: String, symbol: String, selected: Bool, tint: Color = Theme.accent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(selected ? tint : Theme.secondary)
                .barIcon(width: Self.toolWidth, highlight: selected ? tint : nil)
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }

    private var styleOptions: some View {
        VStack(alignment: .leading, spacing: 18) {
            sizeOptions
            if canStyle {
                Divider()
                colorOptions
            }
        }
    }

    private var sizeOptions: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(sizeTitle).font(.headline)
                Spacer()
                Text(activeWidth.wrappedValue, format: .number.precision(.fractionLength(0...1))).monospacedDigit()
            }
            Slider(value: activeWidth, in: sizeRange, step: 0.5)
                .accessibilityLabel(sizeTitle)
            HStack(spacing: 6) {
                ForEach(sizePresets, id: \.self) { width in
                    Button { activeWidth.wrappedValue = width } label: {
                        Group {
                            if isStylingText {
                                Text(width, format: .number).font(.subheadline.monospacedDigit())
                            } else {
                                Circle().fill(isErasing ? Theme.accent.opacity(0.12) : Theme.ink)
                                    .overlay { if isErasing { Circle().stroke(Theme.accent, lineWidth: 1) } }
                                    .frame(width: max(3, min(width, 32)), height: max(3, min(width, 32)))
                            }
                        }
                        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                        .background(abs(activeWidth.wrappedValue - width) < 0.1 ? Theme.accent.opacity(0.12) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(Int(width)) points")
                }
            }
            if isErasing {
                HStack {
                    Spacer()
                    Circle().fill(Theme.accent.opacity(0.08))
                        .overlay { Circle().stroke(Theme.accent, lineWidth: 1) }
                        .frame(width: activeWidth.wrappedValue, height: activeWidth.wrappedValue)
                        .frame(height: 80)
                        .accessibilityLabel("Eraser diameter preview")
                    Spacer()
                }
                Text("Rub over ink or shapes to erase only the area you touch.")
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
        }
    }

    private var colorOptions: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Opacity").font(.headline)
                Spacer()
                Text(opacity.wrappedValue, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            Slider(value: opacity, in: ToolSettings.opacities, step: 0.05)
                .accessibilityLabel("Opacity")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                ForEach(Array(palette.enumerated()), id: \.offset) { item in
                    Button { pageColor.wrappedValue = item.element.1 } label: {
                        Circle().fill(Color(uiColor: PageAppearance.shown(UIColor(item.element.1), dark: false)))
                            .overlay { Circle().stroke(Theme.swatchRing, lineWidth: 1) }
                            .frame(width: 30, height: 30).frame(maxWidth: .infinity, minHeight: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(item.element.0)
                }
            }
            ColorPicker("More colors", selection: pageColor, supportsOpacity: false)
        }
    }

    private var palette: [(String, Color)] {
        [("Black", .black), ("Gray", .gray), ("White", .white), ("Red", .red), ("Orange", .orange), ("Yellow", .yellow),
         ("Green", .green), ("Teal", .teal), ("Blue", .blue), ("Indigo", .indigo), ("Purple", .purple), ("Pink", .pink)]
    }

    private var shapeOptions: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let selected = controller.selectedShape, !selected.kind.isPrimitive {
                Text("Edit \(selected.kind.title.lowercased())").font(.headline)
                if selected.kind == .path && selected.closed {
                    Toggle("Fill path", isOn: selectedFill)
                }
            } else {
                Text(controller.selectedShape == nil ? "Add a shape" : "Edit shape").font(.headline)
                Picker("Shape", selection: selectedKind) {
                    ForEach(ShapeKind.allCases.filter(\.isPrimitive)) { item in
                        Label(item.title, systemImage: item.symbol).tag(item)
                    }
                }
                .pickerStyle(.menu)
                Toggle("Fill shape", isOn: selectedFill)
                    .disabled(selectedKind.wrappedValue == .line || selectedKind.wrappedValue == .arrow)
                Button("Add \(selectedKind.wrappedValue.title.lowercased())", systemImage: "plus") {
                    controller.addShape(kind: selectedKind.wrappedValue,
                                        color: selectedColor.wrappedValue,
                                        lineWidth: selectedWidth.wrappedValue, filled: selectedFill.wrappedValue)
                    showingShapes = false
                }
                .buttonStyle(.borderedProminent)
                // The toolbar's accent foreground carries into this popover; match other prominent buttons.
                .foregroundStyle(.white)
            }
            if let selected = controller.selectedShape {
                Divider()
                HStack {
                    Button("Rotate left", systemImage: "rotate.left") { controller.updateSelectedShape(rotation: selected.rotation - 15) }
                    Spacer()
                    Button("Rotate right", systemImage: "rotate.right") { controller.updateSelectedShape(rotation: selected.rotation + 15) }
                }
                .labelStyle(.iconOnly).font(.title3)
                Button("Duplicate", systemImage: "plus.square.on.square") { controller.duplicateSelectedShape(); showingShapes = false }
                Button("Delete \(selected.kind.title.lowercased())", systemImage: "trash", role: .destructive) {
                    controller.deleteSelectedShape()
                    showingShapes = false
                }
            }
            Text("Drag an object to move it. Drag its blue corner to resize. With Touch to Scroll on, tap an object before moving it with a finger.")
                .font(.caption).foregroundStyle(Theme.secondary)
        }
    }

    /// The active color as the page shows it. Picking a color keeps the opacity, which has its own slider.
    private var pageColor: Binding<Color> {
        Binding(get: { shown(activeColor.wrappedValue) }, set: { picked in
            var color = RGBAColor(uiColor: PageAppearance.stored(UIColor(picked), dark: darkPage))
            color.alpha = activeColor.wrappedValue.alpha
            activeColor.wrappedValue = color
        })
    }
    private var opacity: Binding<Double> {
        Binding(get: { activeColor.wrappedValue.alpha }, set: { activeColor.wrappedValue.alpha = $0 })
    }
    private func shown(_ color: RGBAColor) -> Color {
        Color(uiColor: PageAppearance.shown(color.uiColor, dark: darkPage))
    }
    private var activeColor: Binding<RGBAColor> { mode == .shapes ? selectedColor : $preferences.settings[brush].color }
    private var activeWidth: Binding<Double> {
        if isStylingText {
            return Binding(get: { selectedText?.fontSize ?? 24 }, set: { controller.updateSelectedShape(fontSize: $0) })
        }
        if mode == .shapes { return selectedWidth }
        return isErasing ? $preferences.settings.eraserWidth : $preferences.settings[brush].width
    }
    private var selectedKind: Binding<ShapeKind> {
        Binding(get: { controller.selectedShape?.kind ?? preferences.settings.shapeKind }, set: {
            preferences.settings.shapeKind = $0; controller.updateSelectedShape(kind: $0)
        })
    }
    private var selectedColor: Binding<RGBAColor> {
        Binding(get: { controller.selectedShape?.color ?? preferences.settings.shapeColor }, set: {
            preferences.settings.shapeColor = $0; controller.updateSelectedShape(color: $0)
        })
    }
    private var selectedWidth: Binding<Double> {
        Binding(get: { controller.selectedShape?.lineWidth ?? preferences.settings.shapeWidth }, set: {
            preferences.settings.shapeWidth = $0; controller.updateSelectedShape(lineWidth: $0)
        })
    }
    private var selectedFill: Binding<Bool> {
        Binding(get: { controller.selectedShape?.filled ?? preferences.settings.shapeFilled }, set: {
            preferences.settings.shapeFilled = $0; controller.updateSelectedShape(filled: $0)
        })
    }
    private func applyBrush() {
        switch brush {
        case .eraser: controller.useEraser(width: preferences.settings.eraserWidth)
        case .lasso: controller.useLasso()
        case .laser: break
        default:
            guard let inkType = brush.inkType else { return }
            let style = preferences.settings[brush]
            controller.configureInk(type: inkType, color: style.color.uiColor, width: style.width)
        }
    }

    private struct TextEdit: Identifiable {
        let id = UUID()
        let target: NoteShape?
    }

    private struct TextEditSheet: View {
        @Environment(\.dismiss) private var dismiss
        @FocusState private var editingText: Bool
        @State private var text: String
        @ObservedObject private var controller: CanvasController
        let target: NoteShape?
        let onSave: (String) -> Void

        init(target: NoteShape?, controller: CanvasController, onSave: @escaping (String) -> Void) {
            self.target = target
            self.controller = controller
            self.onSave = onSave
            _text = State(initialValue: target?.text ?? "")
        }

        /// Text taller than the page would be clipped on the canvas and in exports.
        private var tooTall: Bool {
            !ShapeRenderer.textFitsPage(text, width: target?.frame.width ?? ShapeRenderer.newTextWidth,
                                        fontSize: target?.fontSize ?? NoteShape(kind: .text, frame: .zero).fontSize)
        }

        private var targetChanged: Bool {
            guard let target else { return false }
            return controller.selectedShape?.id != target.id || controller.selectedShape?.text != target.text
        }

        var body: some View {
            NavigationStack {
                VStack(alignment: .leading, spacing: 10) {
                    TextEditor(text: $text)
                        .accessibilityLabel("Page text")
                        .focused($editingText)
                        .padding(6)
                        .scrollContentBackground(.hidden)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                    if targetChanged {
                        Text("The selected text changed. Reopen it to edit the latest version.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if text.utf8.count > 4_000 {
                        Text("This text is too long. Shorten it before saving.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if tooTall {
                        Text("This text is taller than the page. Shorten it or split it into several text boxes.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding()
                .navigationTitle(target == nil ? "Add Text" : "Edit Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(target == nil ? "Add" : "Save") {
                            onSave(text)
                            dismiss()
                        }
                        .disabled(targetChanged || text.utf8.count > 4_000 || tooTall ||
                                  text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .onAppear { editingText = true }
        }
    }

    /// Small, distinct nib silhouettes make the material visible before selecting it.
    struct BrushNib: View {
        @Environment(\.colorScheme) private var colorScheme
        var brush: Brush
        var color: Color

        /// About as tall as the symbols of the other tools.
        static let size = CGSize(width: 21, height: 26)
        /// The space the outlines below are drawn in.
        static let drawingSize = CGSize(width: 27, height: 34)

        var body: some View {
            // Bodies follow the toolbar, so the outline and the details on them need the opposite tone.
            // Lines across the ink color stay dark.
            let dark = colorScheme == .dark
            let outline = Color(white: dark ? 0.78 : 0.20)
            let casing = Color(white: dark ? 0.12 : 0.96)
            let detail = dark ? Color.white.opacity(0.8) : Color(white: 0.35)
            Canvas { context, size in
                context.scaleBy(x: size.width / Self.drawingSize.width, y: size.height / Self.drawingSize.height)
                func polygon(_ points: [CGPoint], fill: Color) {
                    var path = Path()
                    path.addLines(points)
                    path.closeSubpath()
                    context.fill(path, with: .color(fill))
                    context.stroke(path, with: .color(outline), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
                }
                func line(_ points: [CGPoint], color: Color = Color(white: 0.20), width: CGFloat = 1.2) {
                    var path = Path()
                    path.addLines(points)
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
                }
                /// Edged, so white ink shows on a light body and black ink on a dark one.
                func band(_ points: [CGPoint]) {
                    line(points, color: outline, width: 5)
                    line(points, color: color, width: 3)
                }
                switch brush {
                case .pen:
                    // A slim metal cone with a visible ball, unlike the split nib of the fountain pen.
                    polygon([CGPoint(x: 6, y: 15), CGPoint(x: 21, y: 15), CGPoint(x: 21, y: 28), CGPoint(x: 6, y: 28)], fill: casing)
                    for y in [18.5, 21.5, 24.5] { line([CGPoint(x: 8.5, y: y), CGPoint(x: 18.5, y: y)], color: detail, width: 1) }
                    polygon([CGPoint(x: 12, y: 5), CGPoint(x: 15, y: 5), CGPoint(x: 21, y: 15), CGPoint(x: 6, y: 15)], fill: Color(white: 0.82))
                    let ball = Path(ellipseIn: CGRect(x: 11.5, y: 1, width: 4, height: 4))
                    context.fill(ball, with: .color(color))
                    context.stroke(ball, with: .color(outline), lineWidth: 1)
                    polygon([CGPoint(x: 6, y: 28), CGPoint(x: 21, y: 28), CGPoint(x: 21, y: 33), CGPoint(x: 6, y: 33)], fill: color)
                case .fountainPen:
                    polygon([CGPoint(x: 13.5, y: 1), CGPoint(x: 23, y: 13), CGPoint(x: 20, y: 29), CGPoint(x: 7, y: 29), CGPoint(x: 4, y: 13)], fill: casing)
                    line([CGPoint(x: 13.5, y: 3), CGPoint(x: 13.5, y: 17)], color: detail, width: 1)
                    let hole = Path(ellipseIn: CGRect(x: 11, y: 15, width: 5, height: 5))
                    context.stroke(hole, with: .color(detail), lineWidth: 1)
                    polygon([CGPoint(x: 5, y: 29), CGPoint(x: 22, y: 29), CGPoint(x: 22, y: 33), CGPoint(x: 5, y: 33)], fill: color)
                case .monoline:
                    polygon([CGPoint(x: 13.5, y: 3), CGPoint(x: 21, y: 19), CGPoint(x: 21, y: 32), CGPoint(x: 6, y: 32), CGPoint(x: 6, y: 19)], fill: casing)
                    line([CGPoint(x: 8, y: 18), CGPoint(x: 19, y: 18)], color: detail)
                    band([CGPoint(x: 8.5, y: 27), CGPoint(x: 18.5, y: 27)])
                case .marker:
                    polygon([CGPoint(x: 8, y: 1), CGPoint(x: 19, y: 1), CGPoint(x: 19, y: 8), CGPoint(x: 22, y: 13), CGPoint(x: 22, y: 32), CGPoint(x: 5, y: 32), CGPoint(x: 5, y: 13), CGPoint(x: 8, y: 8)], fill: color)
                    line([CGPoint(x: 8, y: 7), CGPoint(x: 19, y: 7)])
                    line([CGPoint(x: 6, y: 14), CGPoint(x: 21, y: 14)])
                case .reed:
                    polygon([CGPoint(x: 8, y: 4), CGPoint(x: 19, y: 1), CGPoint(x: 19, y: 15), CGPoint(x: 22, y: 20), CGPoint(x: 22, y: 32), CGPoint(x: 5, y: 32), CGPoint(x: 5, y: 20), CGPoint(x: 8, y: 15)], fill: casing)
                    band([CGPoint(x: 10.5, y: 12), CGPoint(x: 16.5, y: 12)])
                    line([CGPoint(x: 6, y: 22), CGPoint(x: 21, y: 22)], color: .gray)
                case .pencil:
                    let wood = Color(red: 1, green: 0.77, blue: 0.60)
                    polygon([CGPoint(x: 13.5, y: 1), CGPoint(x: 22, y: 14), CGPoint(x: 22, y: 32), CGPoint(x: 5, y: 32), CGPoint(x: 5, y: 14)], fill: color)
                    polygon([CGPoint(x: 13.5, y: 1), CGPoint(x: 22, y: 14), CGPoint(x: 17, y: 18), CGPoint(x: 13.5, y: 14), CGPoint(x: 10, y: 18), CGPoint(x: 5, y: 14)], fill: wood)
                    polygon([CGPoint(x: 13.5, y: 1), CGPoint(x: 17, y: 6), CGPoint(x: 10, y: 6)], fill: color)
                    line([CGPoint(x: 10, y: 18), CGPoint(x: 10, y: 32)])
                    line([CGPoint(x: 17, y: 18), CGPoint(x: 17, y: 32)])
                case .watercolor:
                    var tip = Path()
                    tip.move(to: CGPoint(x: 18, y: 1))
                    tip.addCurve(to: CGPoint(x: 8, y: 21), control1: CGPoint(x: 4, y: 8), control2: CGPoint(x: 4, y: 15))
                    tip.addLine(to: CGPoint(x: 20, y: 21))
                    tip.addCurve(to: CGPoint(x: 18, y: 1), control1: CGPoint(x: 25, y: 13), control2: CGPoint(x: 16, y: 9))
                    context.fill(tip, with: .color(color))
                    context.stroke(tip, with: .color(outline), lineWidth: 1.2)
                    polygon([CGPoint(x: 8, y: 24), CGPoint(x: 20, y: 24), CGPoint(x: 18, y: 33), CGPoint(x: 10, y: 33)], fill: casing)
                case .crayon:
                    polygon([CGPoint(x: 10, y: 1), CGPoint(x: 17, y: 1), CGPoint(x: 22, y: 13), CGPoint(x: 22, y: 33), CGPoint(x: 5, y: 33), CGPoint(x: 5, y: 13)], fill: color)
                    line([CGPoint(x: 6, y: 13), CGPoint(x: 21, y: 13)])
                    line([CGPoint(x: 6, y: 19), CGPoint(x: 21, y: 19)])
                    line([CGPoint(x: 6, y: 29), CGPoint(x: 21, y: 29)])
                default: break
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// The thin line between groups of the editor's top bar.
struct BarSeparator: View {
    var body: some View { Divider().frame(height: 22).padding(.horizontal, 3) }
}

/// A toggle that looks like the selected tools beside it.
struct BarToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            configuration.label.labelStyle(.iconOnly)
                .barIcon(width: 36, highlight: configuration.isOn ? Theme.accent : nil)
        }
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

extension View {
    /// Applied to the bar's controls only, so sheets opened from the bar keep the system look.
    func barStyle() -> some View {
        buttonStyle(.plain)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Theme.accent)
    }

    /// The common hit area and selection highlight of the editor's top bar.
    func barIcon(width: CGFloat, highlight: Color? = nil) -> some View {
        frame(width: width, height: 40)
            .background(highlight?.opacity(0.12) ?? .clear, in: RoundedRectangle(cornerRadius: 10))
            .frame(height: 44)
            .contentShape(Rectangle())
    }

    fileprivate func toolbarPopover(width: CGFloat) -> some View {
        padding(18).frame(width: width)
            .presentationCompactAdaptation(.popover)
            .presentationBackground(Theme.surface)
    }
}

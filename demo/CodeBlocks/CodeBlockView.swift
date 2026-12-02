import PencilKit
import SwiftUI

/// What a code block on the page can ask the editor to do.
struct CodeBlockActions {
    var setCode: (String) -> Void
    var setInk: (PKDrawing) -> Void
    var setFrame: (CGRect) -> Void
    var setMode: (CodeBlock.Mode) -> Void
    var run: () -> Void
    var visualize: () -> Void
    var readHandwriting: () -> Void
    var clearOutput: () -> Void
    var delete: () -> Void
}

/// One code block on the page: a header (drag it to move the block; Run, Visualize, Type/Write), the code or
/// handwriting area, and the output of the last run underneath. Drag the bottom-right corner to resize.
///
/// The block is drawn inside the page's coordinate space (named "page"), so drags are measured in page points
/// whatever the zoom.
struct CodeBlockView: View {
    let block: CodeBlock
    let label: String
    let output: RunOutput?
    let isRunning: Bool
    let isReading: Bool
    let canRun: Bool
    let actions: CodeBlockActions

    @State private var moveStart: CGRect?
    @State private var resizeStart: CGRect?
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            editor
                .frame(height: block.frame.height)
            if let output {
                Divider()
                OutputView(output: output, onClear: actions.clearOutput)
            }
        }
        .frame(width: block.frame.width, alignment: .topLeading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor.opacity(0.5), lineWidth: 1.5))
        .overlay(alignment: .bottomTrailing) { resizeHandle }
        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        .confirmationDialog("Delete \(label)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete block", role: .destructive, action: actions.delete)
        } message: {
            Text("Its code and handwriting are removed from the page.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundColor(.secondary)
                .accessibilityLabel("Move block")
            Text(label).font(.subheadline.weight(.semibold))
            Text(block.language).font(.caption).foregroundColor(.secondary)
            Spacer(minLength: 8)

            Picker("Input", selection: Binding(get: { block.mode }, set: actions.setMode)) {
                Image(systemName: "keyboard").tag(CodeBlock.Mode.type).accessibilityLabel("Type")
                Image(systemName: "pencil.tip").tag(CodeBlock.Mode.write).accessibilityLabel("Write")
            }
            .pickerStyle(.segmented)
            .frame(width: 96)

            if block.mode == .write {
                Button(action: actions.readHandwriting) {
                    if isReading { ProgressView() } else { Label("Read", systemImage: "text.viewfinder") }
                }
                .disabled(isReading || block.ink.strokes.isEmpty)
            }
            Button(action: actions.visualize) { Image(systemName: "eye") }
                .disabled(output == nil)
                .accessibilityLabel("Step through the last run")
            Button(action: actions.run) {
                if isRunning { ProgressView() } else { Label("Run", systemImage: "play.fill") }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canRun || block.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Menu {
                Button("Clear output", action: actions.clearOutput).disabled(output == nil)
                Button("Clear handwriting") { actions.setInk(PKDrawing()) }.disabled(block.ink.strokes.isEmpty)
                Button("Delete block", role: .destructive) { confirmDelete = true }
            } label: { Image(systemName: "ellipsis.circle") }
        }
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(white: 0.96))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named("page"))
                .onChanged { value in
                    let start = moveStart ?? block.frame
                    moveStart = start
                    var frame = start.offsetBy(dx: value.translation.width, dy: value.translation.height)
                    frame.origin.x = min(max(frame.minX, -frame.width + 80), PageSize.width - 80)
                    frame.origin.y = min(max(frame.minY, 0), PageSize.height - 40)
                    actions.setFrame(frame)
                }
                .onEnded { _ in moveStart = nil }
        )
    }

    // MARK: Editing area

    @ViewBuilder
    private var editor: some View {
        switch block.mode {
        case .type:
            CodeTextView(text: Binding(get: { block.code }, set: actions.setCode))
        case .write:
            ZStack(alignment: .topLeading) {
                RuledLines(spacing: 48)
                BlockInkView(drawing: Binding(get: { block.ink }, set: actions.setInk))
                if block.ink.strokes.isEmpty {
                    Text("Write one line of code per line. Indent by starting further right.")
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var resizeHandle: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.caption)
            .padding(8)
            .foregroundColor(.secondary)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("page"))
                    .onChanged { value in
                        let start = resizeStart ?? block.frame
                        resizeStart = start
                        var frame = start
                        frame.size.width = max(CodeBlock.minSize.width, start.width + value.translation.width)
                        frame.size.height = max(CodeBlock.minSize.height, start.height + value.translation.height)
                        actions.setFrame(frame)
                    }
                    .onEnded { _ in resizeStart = nil }
            )
            .accessibilityLabel("Resize block")
    }
}

// MARK: - Output

struct OutputView: View {
    let output: RunOutput
    let onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Output").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                if output.place == .server {
                    Text("(ran on the server)").font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Button(action: onClear) { Image(systemName: "xmark") }
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .accessibilityLabel("Clear output")
            }
            if !output.stdout.isEmpty {
                Text(output.stdout.hasSuffix("\n") ? String(output.stdout.dropLast()) : output.stdout)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error = output.error {
                Text(errorText(error))
                    .font(.system(.callout, design: .monospaced))
                    .foregroundColor(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if output.truncated {
                Text("Stopped after \(PyodideRunner.maxSteps) steps.").font(.caption).foregroundColor(.orange)
            }
            if output.stdout.isEmpty && output.error == nil {
                Text("Ran with no output.").font(.callout).foregroundColor(.secondary)
            }
        }
        .padding(10)
        .background(Color(white: 0.98))
    }

    private func errorText(_ e: RunOutput.Failure) -> String {
        let at = e.line.map { " (line \($0))" } ?? ""
        return "\(e.type)\(at): \(e.message)"
    }
}

// MARK: - Code editor

/// A plain-text code editor: monospaced, no autocorrect or curly quotes, Tab inserts four spaces, and Return keeps
/// the line's indentation (one more level after a line ending in ":"). The Pencil can write in it too (Scribble).
struct CodeTextView: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .monospacedSystemFont(ofSize: 17, weight: .regular)
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.keyboardType = .asciiCapable
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        view.delegate = context.coordinator
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text { view.text = text }   // e.g. handwriting was just read into the block
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeTextView
        init(_ parent: CodeTextView) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
        }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            let current = view.text as NSString
            var insert: String?
            if text == "\t" {
                insert = "    "
            } else if text == "\n" {
                let lineStart = current.lineRange(for: NSRange(location: range.location, length: 0)).location
                let line = current.substring(with: NSRange(location: lineStart, length: range.location - lineStart))
                var indent = String(line.prefix { $0 == " " })
                if line.trimmingCharacters(in: .whitespaces).hasSuffix(":") { indent += "    " }
                insert = "\n" + indent
            }
            guard let insert else { return true }
            view.textStorage.replaceCharacters(in: range, with: insert)
            view.selectedRange = NSRange(location: range.location + (insert as NSString).length, length: 0)
            textViewDidChange(view)
            return false
        }
    }
}

// MARK: - Handwriting area

/// A small PencilKit canvas inside a block, always with a black pen (the page's tool picker stays with the page).
/// To start again, use Clear handwriting in the block's menu.
struct BlockInkView: UIViewRepresentable {
    @Binding var drawing: PKDrawing

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.drawing = drawing
        canvas.tool = PKInkingTool(.pen, color: .black, width: 3)
        canvas.drawingPolicy = .anyInput   // as on the page; switch both to .pencilOnly for the real app
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.isScrollEnabled = false
        canvas.delegate = context.coordinator
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        if canvas.drawing.strokes.count != drawing.strokes.count && drawing.strokes.isEmpty {
            canvas.drawing = drawing   // cleared from outside
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: BlockInkView
        init(_ parent: BlockInkView) { self.parent = parent }

        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {
            parent.drawing = canvas.drawing
        }
    }
}

/// Faint ruled lines so handwritten code lines stay apart (the reader splits lines by the gaps between them).
struct RuledLines: View {
    let spacing: CGFloat

    var body: some View {
        GeometryReader { geo in
            Path { path in
                var y = spacing
                while y < geo.size.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: geo.size.width, y: y))
                    y += spacing
                }
            }
            .stroke(Color.blue.opacity(0.12), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

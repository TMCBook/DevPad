import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/models.dart';
import '../config.dart';
import '../ink/ink_canvas.dart';
import '../library/library_store.dart';
import '../run/run_coordinator.dart';

/// What a block can ask the editor to do.
class BlockActions {
  final ValueChanged<String> setCode;
  final ValueChanged<List<InkStroke>> setInk;
  final ValueChanged<BlockFrame> setFrame;
  final ValueChanged<BlockMode> setMode;
  final VoidCallback run, visualize, readHandwriting, clearOutput, delete;

  const BlockActions({required this.setCode, required this.setInk, required this.setFrame, required this.setMode,
      required this.run, required this.visualize, required this.readHandwriting, required this.clearOutput,
      required this.delete});
}

/// One code block on the page: a header (drag it to move the block; Run, step through, type/write), the code or
/// handwriting, and the last run's output underneath. Drag the bottom-right corner to resize.
class CodeBlockWidget extends StatefulWidget {
  final CodeBlock block;
  final String label;
  final RunOutput? output;
  final bool running, reading, canRun, stylusOnly;
  /// Screen pixels per page point, to turn finger movement into page movement.
  final double scale;
  final BlockActions actions;

  const CodeBlockWidget({super.key, required this.block, required this.label, required this.output,
      required this.running, required this.reading, required this.canRun, required this.stylusOnly,
      required this.scale, required this.actions});

  @override
  State<CodeBlockWidget> createState() => _CodeBlockWidgetState();
}

class _CodeBlockWidgetState extends State<CodeBlockWidget> {
  Offset? _dragStart;
  BlockFrame? _frameAtStart;

  void _startDrag(DragStartDetails d) {
    _dragStart = d.globalPosition;
    _frameAtStart = widget.block.frame;
  }

  Offset _dragged(DragUpdateDetails d) => (d.globalPosition - _dragStart!) / widget.scale;

  void _move(DragUpdateDetails d) {
    if (_dragStart == null) return;
    final f = _frameAtStart!, delta = _dragged(d);
    widget.actions.setFrame(f.copyWith(
      x: (f.x + delta.dx).clamp(-f.width + 80, PageSize.width - 80),
      y: (f.y + delta.dy).clamp(0, PageSize.height - 40),
    ));
  }

  void _resize(DragUpdateDetails d) {
    if (_dragStart == null) return;
    final f = _frameAtStart!, delta = _dragged(d);
    widget.actions.setFrame(f.copyWith(
      width: (f.width + delta.dx).clamp(CodeBlock.minWidth, 2000),
      height: (f.height + delta.dy).clamp(CodeBlock.minHeight, 2000),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      color: Colors.white,
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: scheme.primary.withValues(alpha: 0.5), width: 1.5),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Stack(
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(context),
                const Divider(height: 1),
                SizedBox(
                  height: block.frame.height,
                  child: block.mode == BlockMode.type
                      ? CodeField(code: block.code, onChanged: widget.actions.setCode)
                      : _writingArea(),
                ),
                if (widget.output != null) ...[
                  const Divider(height: 1),
                  OutputPanel(output: widget.output!, onClear: widget.actions.clearOutput),
                ],
              ],
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: GestureDetector(
                onPanStart: _startDrag,
                onPanUpdate: _resize,
                onPanEnd: (_) => _dragStart = null,
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeDownRight,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(Icons.open_in_full, size: 16, color: Colors.grey.shade500),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final block = widget.block;
    final hasCode = block.code.trim().isNotEmpty;
    return GestureDetector(
      onPanStart: _startDrag,
      onPanUpdate: _move,
      onPanEnd: (_) => _dragStart = null,
      child: MouseRegion(
        cursor: SystemMouseCursors.move,
        child: Container(
          color: const Color(0xFFF4F5F8),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              Icon(Icons.drag_indicator, size: 20, color: Colors.grey.shade600),
              const SizedBox(width: 4),
              Text(widget.label, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Text(block.language, style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
              const Spacer(),
              SegmentedButton<BlockMode>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: BlockMode.type, icon: Icon(Icons.keyboard, size: 18), tooltip: 'Type'),
                  ButtonSegment(value: BlockMode.write, icon: Icon(Icons.edit, size: 18), tooltip: 'Write'),
                ],
                selected: {block.mode},
                onSelectionChanged: (s) => widget.actions.setMode(s.first),
              ),
              if (block.mode == BlockMode.write) ...[
                const SizedBox(width: 6),
                TextButton.icon(
                  onPressed: widget.reading || block.ink.isEmpty ? null : widget.actions.readHandwriting,
                  icon: widget.reading
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.document_scanner_outlined, size: 18),
                  label: const Text('Read'),
                ),
              ],
              IconButton(
                tooltip: 'Step through the last run',
                icon: const Icon(Icons.visibility_outlined),
                onPressed: widget.output == null ? null : widget.actions.visualize,
              ),
              FilledButton.icon(
                onPressed: widget.canRun && hasCode ? widget.actions.run : null,
                icon: widget.running
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.play_arrow, size: 18),
                label: const Text('Run'),
              ),
              PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: (v) {
                  if (v == 'clear-output') widget.actions.clearOutput();
                  if (v == 'clear-ink') widget.actions.setInk([]);
                  if (v == 'delete') _confirmDelete(context);
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'clear-output', enabled: widget.output != null, child: const Text('Clear output')),
                  PopupMenuItem(value: 'clear-ink', enabled: block.ink.isNotEmpty, child: const Text('Clear handwriting')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete block')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${widget.label}?'),
        content: const Text('Its code and handwriting are removed from the page.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (sure == true) widget.actions.delete();
  }

  Widget _writingArea() {
    final block = widget.block;
    return Stack(
      children: [
        const Positioned.fill(child: CustomPaint(painter: RuledLinesPainter(48))),
        if (block.ink.isEmpty)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Write one line of code per ruled line. Indent by starting further right.',
                style: TextStyle(color: Colors.grey)),
          ),
        Positioned.fill(
          child: InkCanvas(
            strokes: block.ink,
            settings: InkSettings(width: 3, stylusOnly: widget.stylusOnly),
            onChanged: widget.actions.setInk,
          ),
        ),
      ],
    );
  }
}

// ---------- Output ----------

class OutputPanel extends StatelessWidget {
  final RunOutput output;
  final VoidCallback onClear;
  const OutputPanel({super.key, required this.output, required this.onClear});

  @override
  Widget build(BuildContext context) {
    const mono = TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Menlo', 'Consolas', 'Courier'], fontSize: 14);
    final stdout = output.stdout.endsWith('\n') ? output.stdout.substring(0, output.stdout.length - 1) : output.stdout;
    final error = output.errorText;
    return Container(
      color: const Color(0xFFFAFAFB),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text('Output', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey.shade700)),
            if (output.place == RunPlace.server)
              Text('  (ran on the server)', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
            const Spacer(),
            IconButton(
              tooltip: 'Clear output',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              onPressed: onClear,
              icon: const Icon(Icons.close),
            ),
          ]),
          if (stdout.isNotEmpty) SelectableText(stdout, style: mono),
          if (error != null) SelectableText(error, style: mono.copyWith(color: Colors.red.shade700)),
          if (output.truncated)
            Text('Stopped after 1000 steps.', style: TextStyle(fontSize: 12, color: Colors.orange.shade800)),
          if (stdout.isEmpty && error == null) Text('Ran with no output.', style: TextStyle(color: Colors.grey.shade600)),
        ],
      ),
    );
  }
}

// ---------- Code editor ----------

/// A plain code editor: monospaced, Tab adds four spaces, Return keeps the line's indent (one more after ":").
class CodeField extends StatefulWidget {
  final String code;
  final ValueChanged<String> onChanged;
  const CodeField({super.key, required this.code, required this.onChanged});

  @override
  State<CodeField> createState() => _CodeFieldState();
}

class _CodeFieldState extends State<CodeField> {
  late final _controller = TextEditingController(text: widget.code);
  late final _focus = FocusNode(onKeyEvent: _onKey);

  @override
  void didUpdateWidget(CodeField old) {
    super.didUpdateWidget(old);
    if (widget.code != _controller.text) _controller.text = widget.code; // e.g. handwriting was just read in
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.tab) {
      _insert('    ');
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _insert(String text) {
    final v = _controller.value;
    final start = v.selection.isValid ? v.selection.start : v.text.length;
    final end = v.selection.isValid ? v.selection.end : v.text.length;
    _controller.value = TextEditingValue(
      text: v.text.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    widget.onChanged(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focus,
      expands: true,
      maxLines: null,
      keyboardType: TextInputType.multiline,
      autocorrect: false,
      enableSuggestions: false,
      smartQuotesType: SmartQuotesType.disabled,
      smartDashesType: SmartDashesType.disabled,
      textCapitalization: TextCapitalization.none,
      inputFormatters: [AutoIndent()],
      style: const TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Menlo', 'Consolas', 'Courier'], fontSize: 16, height: 1.4),
      decoration: const InputDecoration(
        border: InputBorder.none,
        contentPadding: EdgeInsets.all(12),
        hintText: 'Type Python here',
      ),
      onChanged: widget.onChanged,
    );
  }
}

/// When Return is pressed, the new line starts with the previous line's indent, plus four spaces after a ":".
class AutoIndent extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue value) {
    final cursor = value.selection.baseOffset;
    final typedNewline = value.text.length == old.text.length + 1 - (old.selection.end - old.selection.start) &&
        cursor > 0 &&
        value.text[cursor - 1] == '\n' &&
        value.selection.isCollapsed;
    if (!typedNewline) return value;
    final before = value.text.substring(0, cursor - 1);
    final lineStart = before.lastIndexOf('\n') + 1;
    final line = before.substring(lineStart);
    var indent = RegExp(r'^ *').stringMatch(line) ?? '';
    if (line.trimRight().endsWith(':')) indent += '    ';
    if (indent.isEmpty) return value;
    return TextEditingValue(
      text: value.text.replaceRange(cursor, cursor, indent),
      selection: TextSelection.collapsed(offset: cursor + indent.length),
    );
  }
}

/// Faint ruled lines so handwritten code lines stay apart (lines are split by the gaps between them).
class RuledLinesPainter extends CustomPainter {
  final double spacing;
  const RuledLinesPainter(this.spacing);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x221E5BB8)
      ..strokeWidth = 1;
    for (var y = spacing; y < size.height; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(RuledLinesPainter old) => old.spacing != spacing;
}

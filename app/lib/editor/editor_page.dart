import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/models.dart';
import '../config.dart';
import '../handwriting/readers.dart';
import '../ink/ink_canvas.dart';
import '../ink/paper.dart';
import '../library/folder_page.dart' show askText;
import '../library/library_store.dart';
import '../run/run_coordinator.dart';
import '../run/visualizer.dart';
import 'code_block_widget.dart';

const _penColors = [Colors.black, Color(0xFF1E5BB8), Color(0xFFD32F2F), Color(0xFF2E7D32)];

/// A notebook: one page at a time, scaled to fit, with drawing tools along the top, code blocks on the page, and the
/// pages along the bottom. Drawing and blocks save themselves about a second after the last change.
class EditorPage extends StatefulWidget {
  final Notebook notebook;
  const EditorPage({super.key, required this.notebook});

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  late final LibraryStore _store = context.read<LibraryStore>();
  late final RunCoordinator _runs = RunCoordinator(_store.api);
  late final AppLifecycleListener _lifecycle;

  int _pageIndex = 0;
  InkSettings _ink = const InkSettings();
  final _undo = <String, List<List<InkStroke>>>{};
  final _redo = <String, List<List<InkStroke>>>{};

  ReaderChoice _reader = ReaderChoice.apple;
  RunPlace _runPlace = RunPlace.device;
  String? _readingBlock;

  Notebook get notebook => widget.notebook;
  bool get _ready => notebook.pagesLoaded && notebook.pages.isNotEmpty;
  NotePage? get _page => _ready ? notebook.pages[_pageIndex.clamp(0, notebook.pages.length - 1)] : null;

  @override
  void initState() {
    super.initState();
    _runs.addListener(_refresh);
    _lifecycle = AppLifecycleListener(onPause: () => _store.flush(notebook), onHide: () => _store.flush(notebook));
    _loadSettings();
    _store.loadPages(notebook).then((_) => _showPage(0));
  }

  @override
  void dispose() {
    _store.flush(notebook);
    _lifecycle.dispose();
    _runs.removeListener(_refresh);
    _runs.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _reader = ReaderChoice.values.asNameMap()[prefs.getString('reader')] ?? ReaderChoice.apple;
      _runPlace = RunPlace.values.asNameMap()[prefs.getString('runPlace')] ?? RunPlace.device;
      _ink = _ink.copyWith(stylusOnly: prefs.getBool('stylusOnly') ?? false);
    });
  }

  Future<void> _save(String key, Object value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value is bool) {
      await prefs.setBool(key, value);
    } else {
      await prefs.setString(key, '$value');
    }
  }

  Future<void> _showPage(int index) async {
    if (!_ready) return;
    setState(() => _pageIndex = index.clamp(0, notebook.pages.length - 1));
    final page = _page!;
    await _store.loadPage(notebook, page);
    if (page.blocks.isNotEmpty && _runPlace == RunPlace.device) _runs.device.warmUp();
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));

  // ---------- Drawing ----------

  void _drawingChanged(NotePage page, List<InkStroke> strokes) {
    (_undo[page.id] ??= []).add(page.strokes);
    _redo[page.id]?.clear();
    _store.strokesChanged(notebook, page, strokes);
  }

  void _undoRedo(bool undo) {
    final page = _page;
    if (page == null) return;
    final from = (undo ? _undo : _redo)[page.id], to = (undo ? _redo : _undo)[page.id] ??= [];
    if (from == null || from.isEmpty) return;
    to.add(page.strokes);
    _store.strokesChanged(notebook, page, from.removeLast());
  }

  // ---------- Pages ----------

  Future<void> _addPage() async {
    final page = _page;
    if (page == null) return;
    final landed = await _store.addPage(notebook, _pageIndex + 1, page.template);
    if (landed != null) _showPage(landed);
  }

  Future<void> _deletePage() async {
    final page = _page;
    if (page == null) return;
    if (await _store.deletePage(notebook, page)) _showPage(min(_pageIndex, notebook.pages.length - 1));
  }

  // ---------- Code blocks ----------

  void _addBlock() {
    final page = _page;
    if (page == null || !page.loaded) return;
    // Under the lowest block, leaving room for its output if it has some.
    final below = page.blocks.isEmpty
        ? 80.0
        : page.blocks.map((b) => b.frame.bottom + (_runs.outputs.containsKey(b.id) ? 140 : 40)).reduce(max);
    _store.addBlock(
      notebook,
      page,
      BlockFrame((PageSize.width - CodeBlock.defaultWidth) / 2, min(below, PageSize.height - CodeBlock.defaultHeight - 20),
          CodeBlock.defaultWidth, CodeBlock.defaultHeight),
    );
    if (_runPlace == RunPlace.device) _runs.device.warmUp();
  }

  Future<void> _read(NotePage page, CodeBlock block) async {
    if (_readingBlock != null) return;
    setState(() => _readingBlock = block.id);
    try {
      final code = _reader == ReaderChoice.devpad
          ? await _store.recognizeOnServer(notebook, page, block)
          : await readOnDevice(block.ink, _reader);
      _store.updateBlock(notebook, page, block, (b) => b
        ..code = code
        ..mode = BlockMode.type);
    } catch (e) {
      _message('$e');
    } finally {
      if (mounted) setState(() => _readingBlock = null);
    }
  }

  Future<void> _restart() async {
    final page = _page;
    if (page == null) return;
    await _runs.restart(page.id, page.blocks.map((b) => b.id));
    _message('Forgot every variable on this page.');
  }

  Widget _block(NotePage page, CodeBlock block, int index, double scale) {
    final label = 'Block ${index + 1}';
    void update(void Function(CodeBlock) change, {bool ink = false}) =>
        _store.updateBlock(notebook, page, block, change, ink: ink);
    return CodeBlockWidget(
      key: ValueKey(block.id),
      block: block,
      label: label,
      output: _runs.outputs[block.id],
      running: _runs.running == block.id,
      reading: _readingBlock == block.id,
      canRun: _runs.running == null,
      stylusOnly: _ink.stylusOnly,
      scale: scale,
      actions: BlockActions(
        setCode: (code) => update((b) => b.code = code),
        setInk: (strokes) => update((b) => b.ink = strokes, ink: true),
        setFrame: (frame) => update((b) => b.frame = frame),
        setMode: (mode) => update((b) => b.mode = mode),
        run: () => _runs.run(pageId: page.id, blockId: block.id, code: block.code, label: label, place: _runPlace),
        visualize: () {
          final output = _runs.outputs[block.id];
          if (output != null) showVisualizer(context, label, output.trace);
        },
        readHandwriting: () => _read(page, block),
        clearOutput: () => _runs.clearOutput(block.id),
        delete: () {
          _runs.clearOutput(block.id);
          _store.deleteBlock(notebook, page, block);
        },
      ),
    );
  }

  // ---------- Building ----------

  @override
  Widget build(BuildContext context) {
    context.watch<LibraryStore>();
    final page = _page;
    return Scaffold(
      appBar: AppBar(
        title: Text(notebook.title),
        actions: [
          IconButton(tooltip: 'Add code block', icon: const Icon(Icons.code), onPressed: page?.loaded == true ? _addBlock : null),
          _codeMenu(),
          _paperMenu(page),
          IconButton(tooltip: 'Add page', icon: const Icon(Icons.note_add_outlined), onPressed: _ready ? _addPage : null),
          _moreMenu(page),
        ],
        bottom: PreferredSize(preferredSize: const Size.fromHeight(48), child: _drawingTools()),
      ),
      body: Stack(
        children: [
          Column(
            children: [
              Expanded(child: page == null ? const Center(child: CircularProgressIndicator()) : _pageArea(page)),
              const Divider(height: 1),
              if (_ready) _PageStrip(notebook: notebook, current: _pageIndex, onSelect: _showPage, onAdd: _addPage),
            ],
          ),
          if (_runs.status.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              top: 8,
              child: Center(child: Chip(label: Text(_runs.status), avatar: const Icon(Icons.play_arrow, size: 18))),
            ),
          if (_runs.device.host() case final host?) Positioned(left: 0, top: 0, child: host),
        ],
      ),
    );
  }

  Widget _pageArea(NotePage page) {
    return LayoutBuilder(builder: (context, box) {
      const pad = 16.0;
      final scale = max(0.1, min((box.maxWidth - pad * 2) / PageSize.width, (box.maxHeight - pad * 2) / PageSize.height));
      return Container(
        color: const Color(0xFFEDEDED),
        alignment: Alignment.center,
        child: Container(
          width: PageSize.width * scale,
          height: PageSize.height * scale,
          decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 8)]),
          child: FittedBox(
            child: SizedBox(
              width: PageSize.width,
              height: PageSize.height,
              child: Stack(
                children: [
                  Positioned.fill(child: Paper(template: page.template)),
                  if (page.loaded) ...[
                    Positioned.fill(
                      child: InkCanvas(
                        key: ValueKey('page-${page.id}'),
                        strokes: page.strokes,
                        settings: _ink,
                        onChanged: (s) => _drawingChanged(page, s),
                      ),
                    ),
                    for (final (i, block) in page.blocks.indexed)
                      Positioned(
                        left: block.frame.x,
                        top: block.frame.y,
                        width: block.frame.width,
                        child: _block(page, block, i, scale),
                      ),
                  ] else if (page.failed)
                    Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Text("Couldn't load this page"),
                        TextButton(onPressed: () => _store.loadPage(notebook, page), child: const Text('Retry')),
                      ]),
                    )
                  else
                    const Center(child: CircularProgressIndicator()),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _drawingTools() {
    Widget tool(InkTool t, IconData icon, String tip) => IconButton(
          tooltip: tip,
          isSelected: _ink.tool == t,
          icon: Icon(icon),
          onPressed: () => setState(() => _ink = _ink.copyWith(tool: t)),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          tool(InkTool.pen, Icons.edit, 'Pen'),
          tool(InkTool.highlighter, Icons.highlight, 'Highlighter'),
          tool(InkTool.eraser, Icons.auto_fix_normal, 'Eraser (removes whole strokes)'),
          const VerticalDivider(indent: 10, endIndent: 10),
          for (final c in _penColors)
            GestureDetector(
              onTap: () => setState(() => _ink = _ink.copyWith(color: c, tool: _ink.tool == InkTool.eraser ? InkTool.pen : null)),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  border: Border.all(color: _ink.color == c ? Colors.amber : Colors.white, width: 3),
                ),
              ),
            ),
          const VerticalDivider(indent: 10, endIndent: 10),
          for (final w in [1.5, 2.5, 5.0])
            IconButton(
              tooltip: 'Width $w',
              isSelected: _ink.width == w,
              icon: Icon(Icons.circle, size: 6 + w * 2),
              onPressed: () => setState(() => _ink = _ink.copyWith(width: w)),
            ),
          const VerticalDivider(indent: 10, endIndent: 10),
          IconButton(tooltip: 'Undo', icon: const Icon(Icons.undo), onPressed: () => _undoRedo(true)),
          IconButton(tooltip: 'Redo', icon: const Icon(Icons.redo), onPressed: () => _undoRedo(false)),
        ],
      ),
    );
  }

  Widget _codeMenu() {
    return PopupMenuButton<void>(
      tooltip: 'Code settings',
      icon: const Icon(Icons.settings_outlined),
      itemBuilder: (_) => [
        const PopupMenuItem(enabled: false, child: Text('Read handwriting with')),
        for (final r in ReaderChoice.values)
          CheckedPopupMenuItem(
            checked: _reader == r,
            onTap: () {
              setState(() => _reader = r);
              _save('reader', r.name);
            },
            child: ListTile(title: Text(r.title), subtitle: Text(r.detail), dense: true),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(enabled: false, child: Text('Run code')),
        for (final p in RunPlace.values)
          CheckedPopupMenuItem(
            checked: _runPlace == p,
            onTap: () {
              setState(() => _runPlace = p);
              _save('runPlace', p.name);
            },
            child: Text(p.title),
          ),
        const PopupMenuDivider(),
        CheckedPopupMenuItem(
          checked: _ink.stylusOnly,
          onTap: () {
            setState(() => _ink = _ink.copyWith(stylusOnly: !_ink.stylusOnly));
            _save('stylusOnly', _ink.stylusOnly);
          },
          child: const Text('Only the pencil draws'),
        ),
        PopupMenuItem(
          onTap: _restart,
          child: const ListTile(
            leading: Icon(Icons.restart_alt),
            title: Text('Restart'),
            subtitle: Text("Forget this page's variables"),
            dense: true,
          ),
        ),
      ],
    );
  }

  Widget _paperMenu(NotePage? page) {
    return PopupMenuButton<String>(
      tooltip: 'Paper',
      icon: const Icon(Icons.grid_on),
      enabled: page != null,
      onSelected: (t) => _store.setTemplate(notebook, page!, t),
      itemBuilder: (_) => [
        for (final t in pageTemplates)
          CheckedPopupMenuItem(value: t, checked: page?.template == t, child: Text('${t[0].toUpperCase()}${t.substring(1)}')),
      ],
    );
  }

  Widget _moreMenu(NotePage? page) {
    return PopupMenuButton<String>(
      onSelected: (choice) async {
        switch (choice) {
          case 'rename-notebook':
            final title = await askText(context, 'Rename notebook', 'Title', initial: notebook.title);
            if (title != null && title.isNotEmpty) await _store.renameNotebook(notebook, title);
          case 'rename-page':
            final title = await askText(context, 'Rename page', 'Title (empty = untitled)', initial: page?.title ?? '');
            if (title != null && page != null) await _store.renamePage(notebook, page, title);
          case 'delete-page':
            await _deletePage();
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'rename-notebook', child: Text('Rename notebook')),
        PopupMenuItem(value: 'rename-page', enabled: page != null, child: const Text('Rename page')),
        PopupMenuItem(
            value: 'delete-page', enabled: page != null && notebook.pages.length > 1, child: const Text('Delete page')),
      ],
    );
  }
}

/// Page thumbnails along the bottom.
class _PageStrip extends StatelessWidget {
  final Notebook notebook;
  final int current;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;

  const _PageStrip({required this.notebook, required this.current, required this.onSelect, required this.onAdd});

  static const _width = 56.0;

  @override
  Widget build(BuildContext context) {
    final height = _width * PageSize.height / PageSize.width;
    return SizedBox(
      height: height + 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          for (final (i, page) in notebook.pages.indexed)
            GestureDetector(
              onTap: () => onSelect(i),
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Column(children: [
                  Container(
                    width: _width,
                    height: height,
                    decoration: BoxDecoration(
                      border: Border.all(
                          color: i == current ? Theme.of(context).colorScheme.primary : Colors.black26,
                          width: i == current ? 3 : 1),
                    ),
                    child: FittedBox(
                      child: SizedBox(
                        width: PageSize.width,
                        height: PageSize.height,
                        child: Stack(children: [
                          Positioned.fill(child: Paper(template: page.template)),
                          Positioned.fill(child: CustomPaint(painter: InkPainter(page.strokes))),
                          for (final b in page.blocks)
                            Positioned(
                              left: b.frame.x,
                              top: b.frame.y,
                              width: b.frame.width,
                              height: b.frame.height,
                              child: Container(color: const Color(0x334051B5)),
                            ),
                        ]),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: _width,
                    child: Text(page.title.isEmpty ? '${i + 1}' : page.title,
                        maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
                  ),
                ]),
              ),
            ),
          IconButton(tooltip: 'Add page', onPressed: onAdd, icon: const Icon(Icons.add)),
        ],
      ),
    );
  }
}

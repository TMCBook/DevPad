import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/client.dart';
import '../api/models.dart';

// ---------- What the screens show ----------

class Folder {
  final String? id; // null = the library root (it only exists in the app)
  String name;
  List<Folder> folders = [];
  List<Notebook> notebooks = [];
  bool loaded = false;

  Folder({this.id, required this.name});

  bool get isRoot => id == null;
}

class Notebook {
  final String id;
  String title;
  String coverColor;
  List<NotePage> pages = [];
  bool pagesLoaded = false;
  int knownPageCount;

  Notebook({required this.id, required this.title, required this.coverColor, this.knownPageCount = 1});

  int get pageCount => pagesLoaded ? pages.length : knownPageCount;
}

enum BlockMode { type, write }

/// A code block on a page: you type or handwrite code in it and run it. A `code` cell on the server.
class CodeBlock {
  final String id; // the server's cell id
  String code;
  String language;
  List<InkStroke> ink; // handwriting, in the block's own coordinates (0,0 = its top-left corner)
  BlockFrame frame; // where it sits on the page; the height is the editing area, output shows below
  BlockMode mode; // only kept on this device

  CodeBlock({required this.id, this.code = '', this.language = 'python', List<InkStroke>? ink, required this.frame,
      this.mode = BlockMode.type})
      : ink = ink ?? [];

  static const minWidth = 260.0, minHeight = 120.0;
  static const defaultWidth = 740.0, defaultHeight = 220.0;
}

class NotePage {
  final String id;
  String? inkCellId; // the cell holding the page's ink (null until first saved)
  String title;
  String template; // blank, lined, grid, dotted
  List<InkStroke> strokes = [];
  List<CodeBlock> blocks = [];
  bool loaded;
  bool failed = false;

  NotePage({required this.id, this.title = '', this.template = 'blank', this.loaded = false});
}

const pageTemplates = ['blank', 'lined', 'grid', 'dotted'];

// ---------- The store ----------

/// Loads the library from the backend and saves changes to it. Folders load one level at a time, a notebook's pages
/// when it opens, and a page's strokes and code blocks when it is shown. Changes reach the screen after the server
/// accepts them, except drawing, typing and moving blocks, which show at once and save after a second of quiet.
class LibraryStore extends ChangeNotifier {
  final ApiClient api;
  final void Function() onSignedOut;
  final Folder root = Folder(name: 'Library');
  String? errorMessage;

  static const _saveDelay = Duration(seconds: 1);
  final _pageTimers = <String, Timer>{};
  final _pageOwners = <String, Notebook>{};
  final _pagesSaving = <String>{};
  final _pagesDirty = <String>{};
  final _blockTimers = <String, Timer>{};
  final _blockOwners = <String, (Notebook, NotePage)>{};
  final _blockInkChanged = <String>{};

  LibraryStore({required this.api, required this.onSignedOut});

  @override
  void dispose() {
    for (final t in [..._pageTimers.values, ..._blockTimers.values]) {
      t.cancel();
    }
    super.dispose();
  }

  // ---------- Folders and notebooks ----------

  Future<void> loadFolder(Folder folder) => _perform(() async {
        final folders = await api.listFolders(parentId: folder.id);
        final notebooks = await api.listNotebooks(folderId: folder.id);
        final knownFolders = {for (final f in folder.folders) f.id: f};
        folder.folders = [
          for (final dto in folders) (knownFolders[dto.id] ?? Folder(id: dto.id, name: dto.name))..name = dto.name,
        ];
        final knownNotebooks = {for (final n in folder.notebooks) n.id: n};
        folder.notebooks = [
          for (final dto in notebooks)
            (knownNotebooks[dto.id] ?? Notebook(id: dto.id, title: dto.title, coverColor: dto.coverColor))
              ..title = dto.title
              ..coverColor = dto.coverColor
              ..knownPageCount = dto.pageOrder.length,
        ];
        folder.loaded = true;
      });

  Future<void> createFolder(String name, Folder parent) => _perform(() async {
        final dto = await api.createFolder(name, parentId: parent.id);
        parent.folders.add(Folder(id: dto.id, name: dto.name)..loaded = true);
      });

  Future<void> renameFolder(Folder folder, String name) => _perform(() async {
        folder.name = (await api.renameFolder(folder.id!, name)).name;
      });

  /// Only empty folders can be deleted; the server's refusal is shown as an error.
  Future<void> deleteFolder(Folder folder, Folder parent) => _perform(() async {
        await api.deleteFolder(folder.id!);
        parent.folders.remove(folder);
      });

  Future<void> createNotebook(String title, String color, String template, Folder parent) => _perform(() async {
        final dto = await api.createNotebook(title: title, folderId: parent.id, coverColor: color, template: template);
        final notebook = Notebook(id: dto.id, title: dto.title, coverColor: dto.coverColor, knownPageCount: dto.pageOrder.length);
        if (dto.pageOrder.isNotEmpty) {
          notebook.pages = [NotePage(id: dto.pageOrder.first, template: template, loaded: true)];
          notebook.pagesLoaded = true;
        }
        parent.notebooks.add(notebook);
      });

  Future<void> renameNotebook(Notebook notebook, String title) => _perform(() async {
        notebook.title = (await api.renameNotebook(notebook.id, title)).title;
      });

  Future<void> deleteNotebook(Notebook notebook, Folder parent) => _perform(() async {
        await api.deleteNotebook(notebook.id);
        for (final page in notebook.pages) {
          _forgetPage(page);
        }
        parent.notebooks.remove(notebook);
      });

  // ---------- Pages ----------

  Future<void> loadPages(Notebook notebook) async {
    if (notebook.pagesLoaded) return;
    await _perform(() async {
      final dto = await api.notebook(notebook.id);
      final summaries = {for (final s in await api.listPages(notebook.id)) s.id: s};
      notebook.pages = [
        for (final id in dto.pageOrder)
          if (summaries[id] != null) NotePage(id: id, title: summaries[id]!.title, template: summaries[id]!.template),
      ];
      notebook.pagesLoaded = true;
    });
  }

  /// Fetches one page's strokes and code blocks.
  Future<void> loadPage(Notebook notebook, NotePage page) async {
    if (page.loaded) return;
    page.failed = false;
    notifyListeners();
    try {
      final dto = await api.page(notebook.id, page.id);
      final inkCell = dto.cells.where((c) => c.kind == CellKind.ink).firstOrNull;
      page
        ..inkCellId = inkCell?.id
        ..title = dto.title
        ..template = dto.template
        ..strokes = inkCell?.strokes ?? []
        ..blocks = _blocksFrom(dto.cells)
        ..loaded = true;
    } catch (e) {
      page.failed = true;
      _report(e);
    }
    notifyListeners();
  }

  /// Inserts a blank page at `index` and returns where it landed, or null if the server refused.
  Future<int?> addPage(Notebook notebook, int index, String template) async {
    int? landed;
    await _perform(() async {
      final at = index.clamp(0, notebook.pages.length);
      final dto = await api.createPage(notebook.id, template: template, position: at);
      final insertAt = at.clamp(0, notebook.pages.length);
      notebook.pages.insert(insertAt, NotePage(id: dto.id, template: template, loaded: true));
      landed = insertAt;
    });
    return landed;
  }

  /// A notebook keeps at least one page.
  Future<bool> deletePage(Notebook notebook, NotePage page) async {
    if (notebook.pages.length <= 1) return false;
    var deleted = false;
    await _perform(() async {
      await api.deletePage(notebook.id, page.id);
      notebook.pages.remove(page);
      _forgetPage(page);
      deleted = true;
    });
    return deleted;
  }

  Future<void> renamePage(Notebook notebook, NotePage page, String title) => _perform(() async {
        page.title = (await api.updatePage(notebook.id, page.id, title: title)).title;
      });

  /// Changes at once and goes back if the server refuses.
  Future<void> setTemplate(Notebook notebook, NotePage page, String template) async {
    final previous = page.template;
    page.template = template;
    notifyListeners();
    try {
      await api.updatePage(notebook.id, page.id, template: template);
    } catch (e) {
      page.template = previous;
      _report(e);
      notifyListeners();
    }
  }

  // ---------- Drawing autosave ----------

  /// Call whenever the page's drawing changes; it saves after a second of quiet.
  void strokesChanged(Notebook notebook, NotePage page, List<InkStroke> strokes) {
    page.strokes = strokes;
    _pageOwners[page.id] = notebook;
    _pageTimers[page.id]?.cancel();
    _pageTimers[page.id] = Timer(_saveDelay, () => _savePage(page));
    notifyListeners();
  }

  Future<void> _savePage(NotePage page) async {
    _pageTimers.remove(page.id);
    if (_pagesSaving.contains(page.id)) {
      _pagesDirty.add(page.id); // the running save goes again
      return;
    }
    final notebook = _pageOwners[page.id];
    if (notebook == null) return;
    _pagesSaving.add(page.id);
    try {
      do {
        _pagesDirty.remove(page.id);
        final strokes = List<InkStroke>.of(page.strokes);
        if (page.inkCellId != null) {
          await api.replaceStrokes(notebook.id, page.id, page.inkCellId!, strokes);
        } else if (strokes.isNotEmpty) {
          final cell = await api.createCell(notebook.id, page.id, kind: CellKind.ink, language: 'text', strokes: strokes);
          page.inkCellId = cell.id;
        }
      } while (_pagesDirty.contains(page.id));
    } catch (e) {
      _report(e);
      if (e is ApiException && e.isTransient) _pageTimers[page.id] = Timer(const Duration(seconds: 5), () => _savePage(page));
    } finally {
      _pagesSaving.remove(page.id);
    }
  }

  // ---------- Code blocks ----------

  Future<CodeBlock?> addBlock(Notebook notebook, NotePage page, BlockFrame frame) async {
    CodeBlock? block;
    await _perform(() async {
      final cell = await api.createCell(notebook.id, page.id, kind: CellKind.code, frame: frame);
      block = CodeBlock(id: cell.id, frame: frame);
      page.blocks.add(block!);
    });
    return block;
  }

  /// Changes a block on screen at once and saves it after a second of quiet. Pass `ink: true` when its handwriting
  /// changed (strokes are only sent then).
  void updateBlock(Notebook notebook, NotePage page, CodeBlock block, void Function(CodeBlock) change, {bool ink = false}) {
    change(block);
    _blockOwners[block.id] = (notebook, page);
    if (ink) _blockInkChanged.add(block.id);
    _blockTimers[block.id]?.cancel();
    _blockTimers[block.id] = Timer(_saveDelay, () => _saveBlock(block));
    notifyListeners();
  }

  Future<void> deleteBlock(Notebook notebook, NotePage page, CodeBlock block) => _perform(() async {
        _blockTimers.remove(block.id)?.cancel();
        await api.deleteCell(notebook.id, page.id, block.id);
        page.blocks.remove(block);
        _forgetBlock(block.id);
      });

  /// Reads the block's handwriting with the DevPad model on the server, after saving it there.
  Future<String> recognizeOnServer(Notebook notebook, NotePage page, CodeBlock block) async {
    _blockTimers.remove(block.id)?.cancel();
    _blockOwners[block.id] = (notebook, page);
    _blockInkChanged.add(block.id);
    await _saveBlock(block);
    if (_blockInkChanged.contains(block.id)) {
      throw ApiException(0, "Couldn't save the handwriting, so the server can't read it yet.");
    }
    return api.recognize(notebook.id, page.id, block.id);
  }

  Future<void> _saveBlock(CodeBlock block) async {
    _blockTimers.remove(block.id);
    final owner = _blockOwners[block.id];
    if (owner == null || !owner.$2.blocks.contains(block)) return;
    final (notebook, page) = owner;
    final sendInk = _blockInkChanged.remove(block.id);
    try {
      await api.updateCell(notebook.id, page.id, block.id, code: block.code, language: block.language, frame: block.frame);
      if (sendInk) await api.replaceStrokes(notebook.id, page.id, block.id, List.of(block.ink));
    } catch (e) {
      if (sendInk) _blockInkChanged.add(block.id);
      _report(e);
      if (e is ApiException && e.isTransient) {
        _blockTimers[block.id] = Timer(const Duration(seconds: 5), () => _saveBlock(block));
      }
    }
  }

  /// Saves everything waiting to be saved (leaving the editor, the app going to the background).
  Future<void> flush(Notebook notebook) async {
    for (final page in notebook.pages) {
      final pageTimer = _pageTimers.remove(page.id);
      if (pageTimer != null) {
        pageTimer.cancel();
        await _savePage(page);
      }
      for (final block in page.blocks) {
        final blockTimer = _blockTimers.remove(block.id);
        if (blockTimer != null) {
          blockTimer.cancel();
          await _saveBlock(block);
        }
      }
    }
  }

  void _forgetPage(NotePage page) {
    _pageTimers.remove(page.id)?.cancel();
    _pageOwners.remove(page.id);
    _pagesDirty.remove(page.id);
    for (final b in page.blocks) {
      _forgetBlock(b.id);
    }
  }

  void _forgetBlock(String id) {
    _blockTimers.remove(id)?.cancel();
    _blockOwners.remove(id);
    _blockInkChanged.remove(id);
  }

  /// Code cells become blocks. Cells made elsewhere have no place on the page: they are stacked down it.
  static List<CodeBlock> _blocksFrom(List<CellDto> cells) {
    var nextY = 40.0;
    return [
      for (final cell in cells.where((c) => c.kind == CellKind.code))
        () {
          final frame = cell.frame ?? BlockFrame(40, nextY, CodeBlock.defaultWidth, CodeBlock.defaultHeight);
          if (frame.bottom + 60 > nextY) nextY = frame.bottom + 60;
          return CodeBlock(
            id: cell.id,
            code: cell.code,
            language: cell.language,
            ink: cell.strokes,
            frame: frame,
            mode: cell.code.isEmpty && cell.strokes.isNotEmpty ? BlockMode.write : BlockMode.type,
          );
        }(),
    ];
  }

  // ---------- Errors ----------

  Future<void> _perform(Future<void> Function() work) async {
    try {
      await work();
    } catch (e) {
      _report(e);
    }
    notifyListeners();
  }

  void _report(Object error) {
    if (error is ApiException && error.isUnauthorized) {
      onSignedOut();
      return;
    }
    errorMessage = error.toString();
    notifyListeners();
  }

  void clearError() {
    errorMessage = null;
    notifyListeners();
  }
}

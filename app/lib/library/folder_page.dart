import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/auth.dart';
import '../editor/editor_page.dart';
import '../ink/ink_canvas.dart';
import 'library_store.dart';

const notebookColors = ['#4051B5', '#008A7A', '#E53935', '#F9A825', '#8E24AA', '#455A64'];

/// A folder's contents: subfolders and notebooks in a grid. Tap to open, long-press (or right-click) for more.
class FolderPage extends StatefulWidget {
  final Folder folder;
  const FolderPage({super.key, required this.folder});

  @override
  State<FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<FolderPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<LibraryStore>().loadFolder(widget.folder));
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final folder = widget.folder;
    return Scaffold(
      appBar: AppBar(
        title: Text(folder.name),
        actions: [
          IconButton(
            tooltip: 'New folder',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: () async {
              final name = await askText(context, 'New folder', 'Name');
              if (name != null && name.isNotEmpty) await store.createFolder(name, folder);
            },
          ),
          IconButton(
            tooltip: 'New notebook',
            icon: const Icon(Icons.note_add_outlined),
            onPressed: () => showDialog<void>(context: context, builder: (_) => NewNotebookDialog(store: store, parent: folder)),
          ),
          if (folder.isRoot)
            PopupMenuButton<String>(
              onSelected: (_) => context.read<AuthController>().signOut(),
              itemBuilder: (_) => [
                PopupMenuItem(enabled: false, child: Text(context.read<AuthController>().email ?? '')),
                const PopupMenuItem(value: 'out', child: Text('Sign out')),
              ],
            ),
        ],
      ),
      body: !folder.loaded
          ? const Center(child: CircularProgressIndicator())
          : folder.folders.isEmpty && folder.notebooks.isEmpty
              ? const Center(child: Text('Nothing here yet. Make a notebook with the button at the top.'))
              : RefreshIndicator(
                  onRefresh: () => store.loadFolder(folder),
                  child: GridView.extent(
                    padding: const EdgeInsets.all(24),
                    maxCrossAxisExtent: 180,
                    mainAxisSpacing: 24,
                    crossAxisSpacing: 24,
                    childAspectRatio: 0.68,
                    children: [
                      for (final f in folder.folders) _FolderTile(folder: f, parent: folder),
                      for (final n in folder.notebooks) _NotebookTile(notebook: n, parent: folder),
                    ],
                  ),
                ),
    );
  }
}

class _FolderTile extends StatelessWidget {
  final Folder folder, parent;
  const _FolderTile({required this.folder, required this.parent});

  @override
  Widget build(BuildContext context) {
    final store = context.read<LibraryStore>();
    return _Tile(
      label: folder.name,
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FolderPage(folder: folder))),
      menu: [
        ('Rename', () async {
          final name = await askText(context, 'Rename folder', 'Name', initial: folder.name);
          if (name != null && name.isNotEmpty) await store.renameFolder(folder, name);
        }),
        ('Delete', () => store.deleteFolder(folder, parent)),
      ],
      child: const Icon(Icons.folder, size: 96, color: Color(0xFF7FA7D9)),
    );
  }
}

class _NotebookTile extends StatelessWidget {
  final Notebook notebook;
  final Folder parent;
  const _NotebookTile({required this.notebook, required this.parent});

  @override
  Widget build(BuildContext context) {
    final store = context.read<LibraryStore>();
    final color = colorFromHex(notebook.coverColor);
    return _Tile(
      label: notebook.title,
      subtitle: '${notebook.pageCount} page${notebook.pageCount == 1 ? '' : 's'}',
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EditorPage(notebook: notebook))),
      menu: [
        ('Rename', () async {
          final title = await askText(context, 'Rename notebook', 'Title', initial: notebook.title);
          if (title != null && title.isNotEmpty) await store.renameNotebook(notebook, title);
        }),
        ('Delete', () async {
          final sure = await confirm(context, 'Delete "${notebook.title}"?', 'Its pages and code are deleted too.');
          if (sure) await store.deleteNotebook(notebook, parent);
        }),
      ],
      child: Container(
        decoration: BoxDecoration(
          color: color,
          borderRadius: const BorderRadius.horizontal(left: Radius.circular(4), right: Radius.circular(10)),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 2))],
        ),
        child: const Center(child: Icon(Icons.code, color: Colors.white70, size: 40)),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final String label;
  final String? subtitle;
  final VoidCallback onTap;
  final List<(String, VoidCallback)> menu;
  final Widget child;

  const _Tile({required this.label, this.subtitle, required this.onTap, required this.menu, required this.child});

  Future<void> _showMenu(BuildContext context, Offset at) async {
    final chosen = await showMenu<int>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [for (var i = 0; i < menu.length; i++) PopupMenuItem(value: i, child: Text(menu[i].$1))],
    );
    if (chosen != null) menu[chosen].$2();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPressStart: (d) => _showMenu(context, d.globalPosition),
      onSecondaryTapDown: (d) => _showMenu(context, d.globalPosition),
      child: Column(
        children: [
          Expanded(child: SizedBox(width: double.infinity, child: child)),
          const SizedBox(height: 8),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (subtitle != null) Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class NewNotebookDialog extends StatefulWidget {
  final LibraryStore store;
  final Folder parent;
  const NewNotebookDialog({super.key, required this.store, required this.parent});

  @override
  State<NewNotebookDialog> createState() => _NewNotebookDialogState();
}

class _NewNotebookDialogState extends State<NewNotebookDialog> {
  final _title = TextEditingController(text: 'Untitled');
  String _color = notebookColors.first;
  String _template = 'lined';

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New notebook'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(controller: _title, autofocus: true, decoration: const InputDecoration(labelText: 'Title')),
          const SizedBox(height: 16),
          Wrap(spacing: 8, children: [
            for (final c in notebookColors)
              GestureDetector(
                onTap: () => setState(() => _color = c),
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: colorFromHex(c),
                  child: _color == c ? const Icon(Icons.check, color: Colors.white, size: 18) : null,
                ),
              ),
          ]),
          const SizedBox(height: 16),
          DropdownButton<String>(
            value: _template,
            onChanged: (t) => setState(() => _template = t ?? _template),
            items: [for (final t in pageTemplates) DropdownMenuItem(value: t, child: Text('${t[0].toUpperCase()}${t.substring(1)} paper'))],
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final title = _title.text.trim();
            widget.store.createNotebook(title.isEmpty ? 'Untitled' : title, _color, _template, widget.parent);
            Navigator.pop(context);
          },
          child: const Text('Create'),
        ),
      ],
    );
  }
}

Future<String?> askText(BuildContext context, String title, String label, {String initial = ''}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        onSubmitted: (v) => Navigator.pop(context, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('Save')),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String message) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    ) ??
    false;

import 'package:material_ui/material_ui.dart';

import '../l10n.dart';
import '../models.dart';
import 'theme.dart';
import 'util.dart';

class FileTreeNode {
  FileTreeNode({required this.name, required this.key});

  final String name;
  final String key;
  final Map<String, FileTreeNode> children = {};
  final List<int> fileIndices = [];

  List<int> allIndices() {
    final out = <int>[...fileIndices];
    for (final ch in children.values) {
      out.addAll(ch.allIndices());
    }
    return out;
  }
}

FileTreeNode buildFileTree(List<FileItem> files) {
  final root = FileTreeNode(name: '', key: '');
  for (final f in files) {
    final normalized = f.path.replaceAll('\\', '/');
    final parts = normalized.split('/').where((s) => s.isNotEmpty).toList();
    var node = root;
    for (var i = 0; i < parts.length - 1; i++) {
      final seg = parts[i];
      final k = parts.sublist(0, i + 1).join('/');
      node = node.children.putIfAbsent(seg, () => FileTreeNode(name: seg, key: k));
    }
    node.fileIndices.add(f.index);
  }
  return root;
}

/// Interactive directory-tree file selector with type filters, search,
/// quick-selection presets, tri-state folder checkboxes, and completed-file locks.
class TaskFileTreeView extends StatefulWidget {
  const TaskFileTreeView({
    super.key,
    required this.task,
    required this.lang,
    required this.selection,
    required this.editable,
    required this.onSelectionChanged,
  });

  final TaskItem task;
  final String lang;
  final Set<int> selection;
  final bool editable;
  final ValueChanged<Set<int>> onSelectionChanged;

  @override
  State<TaskFileTreeView> createState() => _TaskFileTreeViewState();
}

class _TaskFileTreeViewState extends State<TaskFileTreeView> {
  final Set<String> _collapsed = {};
  FileKind? _kindFilter;
  String _query = '';
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
  }

  @override
  void didUpdateWidget(covariant TaskFileTreeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task.id != widget.task.id) {
      _collapsed.clear();
      _kindFilter = null;
      _query = '';
      _searchController.clear();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _isLocked(FileItem f) {
    return widget.task.status != 'pending' && f.selected && f.size > 0 && f.completed >= f.size;
  }

  Set<int> _withLocked(Set<int> next) {
    if (widget.task.status == 'pending') return next;
    for (final f in widget.task.files) {
      if (_isLocked(f)) next.add(f.index);
    }
    return next;
  }

  void _toggleFile(FileItem f) {
    if (!widget.editable) return;
    if (_isLocked(f)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L.t(widget.lang, 'fileCompletedLocked'))),
      );
      return;
    }
    final next = Set<int>.of(widget.selection);
    if (next.contains(f.index)) {
      next.remove(f.index);
    } else {
      next.add(f.index);
    }
    widget.onSelectionChanged(next);
  }

  void _toggleFolder(FileTreeNode node) {
    if (!widget.editable) return;
    final indices = node.allIndices();
    final next = Set<int>.of(widget.selection);
    final allOn = indices.every(next.contains);
    for (final idx in indices) {
      if (allOn) {
        next.remove(idx);
      } else {
        next.add(idx);
      }
    }
    widget.onSelectionChanged(_withLocked(next));
  }

  void _applyPreset(String preset) {
    if (!widget.editable) return;
    final files = widget.task.files;
    final next = <int>{};
    switch (preset) {
      case 'all':
        for (final f in files) {
          next.add(f.index);
        }
        break;
      case 'none':
        break;
      case 'inv':
        for (final f in files) {
          if (!widget.selection.contains(f.index)) next.add(f.index);
        }
        break;
      case 'video':
        for (final f in files) {
          final kind = detectFileKind(f.path);
          final isSample = f.path.toLowerCase().contains('sample');
          if ((kind == FileKind.video || kind == FileKind.subtitle) && !isSample) {
            next.add(f.index);
          }
        }
        break;
      case 'big':
        const minBytes = 20 * 1024 * 1024;
        for (final f in files) {
          if (f.size >= minBytes) next.add(f.index);
        }
        break;
    }
    widget.onSelectionChanged(_withLocked(next));
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final lang = widget.lang;
    final files = widget.task.files;
    final byIndex = {for (final f in files) f.index: f};

    final kindCounts = <FileKind, int>{};
    for (final f in files) {
      final k = detectFileKind(f.path);
      kindCounts[k] = (kindCounts[k] ?? 0) + 1;
    }

    final isFlat = _kindFilter != null || _query.trim().isNotEmpty;
    final rows = <Widget>[];
    if (isFlat) {
      final q = _query.trim().toLowerCase();
      final matched = files.where((f) {
        if (_kindFilter != null && detectFileKind(f.path) != _kindFilter) return false;
        if (q.isNotEmpty && !f.path.toLowerCase().contains(q)) return false;
        return true;
      }).toList();
      if (matched.isEmpty) {
        rows.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Text(L.t(lang, 'noMatchingFiles'), style: TextStyle(color: c.faint, fontSize: 13)),
            ),
          ),
        );
      } else {
        for (final f in matched) {
          rows.add(_buildFileRow(c, f, 0, showFullPath: true));
        }
      }
    } else {
      final root = buildFileTree(files);
      _appendTreeRows(c, root, 0, byIndex, rows);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (files.length > 6) ...[
                SizedBox(
                  height: 32,
                  child: TextField(
                    controller: _searchController,
                    onChanged: (v) => setState(() => _query = v),
                    style: TextStyle(fontSize: 13, color: c.text),
                    decoration: InputDecoration(
                      hintText: '${L.t(lang, 'searchFiles')} (${files.length})',
                      hintStyle: TextStyle(fontSize: 12.5, color: c.faint),
                      prefixIcon: Icon(Icons.search_rounded, size: 16, color: c.faint),
                      prefixIconConstraints: const BoxConstraints(minWidth: 32),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                      filled: true,
                      fillColor: c.panel2,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(color: c.line),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(color: c.line),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(color: c.accent),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _filterPill(c, L.t(lang, 'filterAll'), files.length, _kindFilter == null, () {
                      setState(() => _kindFilter = null);
                    }),
                    for (final entry in kindCounts.entries) ...[
                      const SizedBox(width: 6),
                      _filterPill(
                        c,
                        fileKindLabel(lang, entry.key),
                        entry.value,
                        _kindFilter == entry.key,
                        () => setState(() => _kindFilter = entry.key),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.editable) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  children: [
                    _quickBtn(c, L.t(lang, 'selectAll'), () => _applyPreset('all')),
                    _quickBtn(c, L.t(lang, 'selectNone'), () => _applyPreset('none')),
                    _quickBtn(c, L.t(lang, 'invertSelect'), () => _applyPreset('inv')),
                    if (kindCounts.containsKey(FileKind.video))
                      _quickBtn(c, L.t(lang, 'onlyVideoSub'), () => _applyPreset('video')),
                    _quickBtn(c, L.t(lang, 'skipSmall'), () => _applyPreset('big')),
                  ],
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(children: rows),
        ),
      ],
    );
  }

  void _appendTreeRows(
    AppColors c,
    FileTreeNode node,
    int depth,
    Map<int, FileItem> byIndex,
    List<Widget> out,
  ) {
    final folders = node.children.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    for (final ch in folders) {
      final indices = ch.allIndices();
      final selectedCount = indices.where(widget.selection.contains).length;
      var totalSize = 0;
      for (final idx in indices) {
        totalSize += byIndex[idx]?.size ?? 0;
      }
      final open = !_collapsed.contains(ch.key);
      final bool? triState = selectedCount == 0
          ? false
          : (selectedCount == indices.length ? true : null);
      out.add(_buildFolderRow(c, ch, depth, open, triState, indices.length, selectedCount, totalSize));
      if (open) {
        _appendTreeRows(c, ch, depth + 1, byIndex, out);
      }
    }
    final fileIndices = List<int>.of(node.fileIndices)
      ..sort((a, b) => (byIndex[a]?.path ?? '').compareTo(byIndex[b]?.path ?? ''));
    for (final idx in fileIndices) {
      final f = byIndex[idx];
      if (f != null) {
        out.add(_buildFileRow(c, f, depth, showFullPath: false));
      }
    }
  }

  Widget _buildFolderRow(
    AppColors c,
    FileTreeNode node,
    int depth,
    bool open,
    bool? triState,
    int totalCount,
    int selectedCount,
    int totalSize,
  ) {
    final lang = widget.lang;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: widget.editable ? () => _toggleFolder(node) : () {
        setState(() {
          if (open) {
            _collapsed.add(node.key);
          } else {
            _collapsed.remove(node.key);
          }
        });
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(8.0 + depth * 18.0, 5, 10, 5),
        child: Row(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: () {
                setState(() {
                  if (open) {
                    _collapsed.add(node.key);
                  } else {
                    _collapsed.remove(node.key);
                  }
                });
              },
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(
                  open ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_right_rounded,
                  size: 18,
                  color: c.faint,
                ),
              ),
            ),
            if (widget.editable)
              SizedBox(
                width: 28,
                height: 28,
                child: Checkbox(
                  value: triState,
                  tristate: true,
                  onChanged: (_) => _toggleFolder(node),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            const SizedBox(width: 4),
            Icon(Icons.folder_outlined, size: 18, color: c.muted),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    node.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: selectedCount > 0 ? c.text : c.faint,
                    ),
                  ),
                  Text(
                    '$totalCount ${L.t(lang, 'itemsLabel')} · ${L.t(lang, 'selectedShort')} $selectedCount',
                    style: TextStyle(fontSize: 11.5, color: c.faint),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatBytes(totalSize),
              style: TextStyle(
                fontSize: 12,
                color: c.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFileRow(AppColors c, FileItem f, int depth, {required bool showFullPath}) {
    final lang = widget.lang;
    final kind = detectFileKind(f.path);
    final selected = widget.selection.contains(f.index);
    final done = f.size > 0 && f.completed >= f.size;
    final locked = _isLocked(f);
    final ratio = f.size > 0 ? (f.completed / f.size).clamp(0.0, 1.0) : 0.0;
    final normalized = f.path.replaceAll('\\', '/');
    final displayName = showFullPath ? normalized : normalized.split('/').last;

    final String statusText;
    if (widget.task.status == 'pending') {
      statusText = fileKindLabel(lang, kind);
    } else if (done) {
      statusText = L.t(lang, 'fileDone');
    } else if (!selected) {
      statusText = L.t(lang, 'fileSkipped');
    } else if (f.completed > 0 && widget.task.status == 'downloading') {
      statusText = '${L.t(lang, 'fileDownloading')} ${(ratio * 100).toStringAsFixed(1)}%';
    } else if (widget.task.status == 'downloading' && widget.task.seeders == 0) {
      statusText = L.t(lang, 'fileWaitingSeed');
    } else if (f.completed > 0) {
      statusText = '${(ratio * 100).toStringAsFixed(1)}%';
    } else {
      statusText = L.t(lang, 'fileWaiting');
    }

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: widget.editable ? () => _toggleFile(f) : null,
      child: Padding(
        padding: EdgeInsets.fromLTRB(12.0 + depth * 18.0, 6, 10, 6),
        child: Row(
          children: [
            if (!showFullPath) const SizedBox(width: 14),
            if (widget.editable)
              SizedBox(
                width: 28,
                height: 28,
                child: Checkbox(
                  value: locked ? true : selected,
                  activeColor: locked ? c.ok : c.accent,
                  onChanged: (_) => _toggleFile(f),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            const SizedBox(width: 4),
            Icon(fileKindIcon(kind), size: 17, color: fileKindColor(kind, c)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: selected ? c.text : c.faint,
                    ),
                  ),
                  Text(
                    statusText,
                    style: TextStyle(fontSize: 11.5, color: done ? c.ok : c.faint),
                  ),
                ],
              ),
            ),
            if (widget.task.status != 'pending' && selected) ...[
              const SizedBox(width: 8),
              SizedBox(
                width: 48,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 4,
                    color: done ? c.ok : c.accent,
                    backgroundColor: c.panel2,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 8),
            SizedBox(
              width: 62,
              child: Text(
                formatBytes(f.size),
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12,
                  color: c.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterPill(AppColors c, String label, int count, bool active, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: active ? c.text : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? c.text : c.line),
        ),
        alignment: Alignment.center,
        child: Text(
          '$label $count',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: active ? c.panel : c.muted,
          ),
        ),
      ),
    );
  }

  Widget _quickBtn(AppColors c, String label, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Text(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.accent),
        ),
      ),
    );
  }
}

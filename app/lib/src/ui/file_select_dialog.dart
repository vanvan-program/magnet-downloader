import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../l10n.dart';
import '../models.dart';
import 'util.dart';

/// File list for a task. While the task is waiting for confirmation this is the
/// "choose files to download" dialog; for running / finished tasks the same
/// list is editable so additional files can be ticked and downloaded later.
Future<void> showFileSelectDialog(BuildContext context, AppState state, TaskItem task) {
  return showDialog<void>(
    context: context,
    builder: (_) => _TaskFilesDialog(state: state, taskId: task.id, fallback: task),
  );
}

/// Live view of a task's files with per-file progress and editable selection.
Future<void> showTaskFilesDialog(BuildContext context, AppState state, TaskItem task) {
  return showDialog<void>(
    context: context,
    builder: (_) => _TaskFilesDialog(state: state, taskId: task.id, fallback: task),
  );
}

class _TaskFilesDialog extends StatefulWidget {
  const _TaskFilesDialog({required this.state, required this.taskId, required this.fallback});

  final AppState state;
  final int taskId;
  final TaskItem fallback;

  @override
  State<_TaskFilesDialog> createState() => _TaskFilesDialogState();
}

class _TaskFilesDialogState extends State<_TaskFilesDialog> {
  /// Draft selection while the user edits. Null means "same as the task"
  /// (for a pending task with nothing selected yet, all files are ticked).
  Set<int>? _draft;
  bool _busy = false;
  String? _error;

  AppState get state => widget.state;

  TaskItem _resolve() {
    for (final t in state.tasks) {
      if (t.id == widget.taskId) return t;
    }
    return widget.fallback;
  }

  Set<int> _selectionOf(TaskItem task) {
    final draft = _draft;
    if (draft != null) return draft;
    if (task.selected.isNotEmpty) return task.selected.toSet();
    return {for (final f in task.files) f.index};
  }

  bool _isDirty(TaskItem task) {
    final draft = _draft;
    if (draft == null) return false;
    final current = task.selected.toSet();
    if (draft.length != current.length) return true;
    return !draft.containsAll(current);
  }

  int _selectedSize(TaskItem task, Set<int> selection) {
    var total = 0;
    for (final f in task.files) {
      if (selection.contains(f.index)) total += f.size;
    }
    return total;
  }

  void _toggle(TaskItem task, int index, bool? on) {
    setState(() {
      final next = Set<int>.of(_selectionOf(task));
      if (on == true) {
        next.add(index);
      } else {
        next.remove(index);
      }
      _draft = next;
      _error = null;
    });
  }

  void _selectAll(TaskItem task, bool all) {
    setState(() {
      _draft = all ? {for (final f in task.files) f.index} : <int>{};
      _error = null;
    });
  }

  Future<void> _apply(TaskItem task) async {
    final lang = state.lang;
    final selection = _selectionOf(task);
    if (selection.isEmpty) {
      setState(() => _error = L.t(lang, 'noFilesSelected'));
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final indices = selection.toList()..sort();
    final env = await state.updateSelection(task.id, indices);
    if (!mounted) return;
    if (!env.ok) {
      setState(() {
        _busy = false;
        _error = L.error(lang, env.code, env.message);
      });
      return;
    }
    navigator.pop();
    messenger.showSnackBar(SnackBar(content: Text(L.t(lang, task.isPending ? 'downloadStarted' : 'selectionUpdated'))));
  }

  Future<void> _openFolder(TaskItem task) => openFolderOrShowDialog(context, state, task.savePath);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final lang = state.lang;
        final theme = Theme.of(context);
        final task = _resolve();
        final files = task.files;
        final selection = _selectionOf(task);
        final dirty = _isDirty(task);
        final editable = task.status != 'parsing' && files.isNotEmpty;
        final canApply = editable && !_busy && selection.isNotEmpty && (dirty || task.isPending);
        final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontSize: 11);
        return AlertDialog(
          title: Row(
            children: [
              Expanded(
                child: Text(
                  L.t(lang, task.isPending ? 'selectFiles' : 'filesTitle'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '${files.length} ${L.t(lang, 'filesCount')}',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
          content: SizedBox(
            width: 560,
            height: 420,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${L.t(lang, 'selectedLabel')} ${formatBytes(_selectedSize(task, selection))} · ${L.t(lang, 'totalLabel')} ${formatBytes(task.totalSize)}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    Text(
                      '${(task.progress * 100).clamp(0, 100).toStringAsFixed(1)}%',
                      style: theme.textTheme.labelMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(4)),
                  child: LinearProgressIndicator(
                    value: task.progress.clamp(0.0, 1.0),
                    minHeight: 5,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(Icons.hub_outlined, size: 13, color: theme.colorScheme.outline),
                    const SizedBox(width: 4),
                    Text('${L.t(lang, 'peers')} ${task.peers} · ${L.t(lang, 'seeders')} ${task.seeders}', style: muted),
                  ],
                ),
                if (task.status == 'downloading' && task.seeders == 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    L.t(lang, 'noSeedersHint'),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error, fontSize: 11),
                  ),
                ],
                if (editable) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(child: Text(L.t(lang, 'selectionHint'), style: muted)),
                      TextButton(
                        onPressed: _busy ? null : () => _selectAll(task, true),
                        child: Text(L.t(lang, 'selectAll')),
                      ),
                      TextButton(
                        onPressed: _busy ? null : () => _selectAll(task, false),
                        child: Text(L.t(lang, 'selectNone')),
                      ),
                    ],
                  ),
                ],
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(_error!, style: TextStyle(color: theme.colorScheme.error, fontSize: 12)),
                  ),
                const Divider(height: 1),
                Expanded(
                  child: files.isEmpty
                      ? Center(
                          child: Text(
                            L.t(lang, 'pendingHint'),
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        )
                      : ListView.separated(
                          itemCount: files.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, i) => _fileRow(context, lang, theme, files[i], task, selection, editable),
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () => _openFolder(task),
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: Text(L.t(lang, 'openFolder')),
            ),
            TextButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              child: Text(L.t(lang, task.isPending ? 'cancel' : 'close')),
            ),
            if (editable)
              FilledButton.icon(
                onPressed: canApply ? () => _apply(task) : null,
                icon: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.download_rounded, size: 18),
                label: Text(L.t(lang, task.isPending ? 'startDownload' : 'downloadSelected')),
              ),
          ],
        );
      },
    );
  }

  Widget _fileRow(
    BuildContext context,
    String lang,
    ThemeData theme,
    FileItem f,
    TaskItem task,
    Set<int> selection,
    bool editable,
  ) {
    final isSelected = selection.contains(f.index);
    final ratio = f.size > 0 ? (f.completed / f.size).clamp(0.0, 1.0) : 0.0;
    final done = f.size > 0 && f.completed >= f.size;
    final active = isSelected && !done && f.completed > 0;
    final String statusText;
    if (!isSelected) {
      statusText = done ? L.t(lang, 'fileDone') : L.t(lang, 'fileSkipped');
    } else if (done) {
      statusText = L.t(lang, 'fileDone');
    } else if (active) {
      statusText = L.t(lang, 'fileDownloading');
    } else if (task.status == 'downloading' && task.seeders == 0) {
      statusText = L.t(lang, 'fileWaitingSeed');
    } else {
      statusText = L.t(lang, 'fileWaiting');
    }
    final Color accent;
    if (!isSelected) {
      accent = done ? theme.colorScheme.primary : theme.colorScheme.outline;
    } else if (done) {
      accent = theme.colorScheme.primary;
    } else {
      accent = theme.colorScheme.tertiary;
    }
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontSize: 11);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (editable)
            SizedBox(
              width: 32,
              height: 32,
              child: Checkbox(
                value: isSelected,
                onChanged: _busy ? null : (v) => _toggle(task, f.index, v),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 8),
              child: Icon(
                done
                    ? Icons.check_circle_rounded
                    : active
                        ? Icons.downloading_rounded
                        : isSelected
                            ? Icons.schedule_rounded
                            : Icons.remove_circle_outline_rounded,
                size: 18,
                color: accent,
              ),
            ),
          const SizedBox(width: 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  f.path,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: isSelected ? null : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(3)),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 4,
                    color: accent,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${formatBytes(f.completed)} / ${formatBytes(f.size)}',
                        style: muted,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${(ratio * 100).toStringAsFixed(1)}% · $statusText',
                      style: muted?.copyWith(color: isSelected ? accent : muted.color),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

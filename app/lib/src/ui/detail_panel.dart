import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../l10n.dart';
import '../models.dart';
import 'file_tree.dart';
import 'sparkline.dart';
import 'theme.dart';
import 'util.dart';

/// Right-hand detail pane (desktop) or full-screen detail view (mobile) for a
/// selected task: live metrics, 60s sparkline, parsing stepper, file tree,
/// metadata tab, and contextual footer actions.
class TaskDetailPanel extends StatefulWidget {
  const TaskDetailPanel({
    super.key,
    required this.state,
    required this.task,
    required this.onClose,
    required this.onRequestDelete,
  });

  final AppState state;
  final TaskItem task;
  final VoidCallback onClose;
  final ValueChanged<TaskItem> onRequestDelete;

  @override
  State<TaskDetailPanel> createState() => _TaskDetailPanelState();
}

class _TaskDetailPanelState extends State<TaskDetailPanel> {
  Set<int>? _draft;
  String _tab = 'files'; // 'files' | 'info'
  bool _busy = false;
  String? _error;

  @override
  void didUpdateWidget(covariant TaskDetailPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task.id != widget.task.id) {
      _draft = null;
      _tab = 'files';
      _busy = false;
      _error = null;
    }
  }

  Set<int> _currentSelection(TaskItem task) {
    if (_draft != null) return _draft!;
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

  int _selectedSize(TaskItem task, Set<int> sel) {
    var total = 0;
    for (final f in task.files) {
      if (sel.contains(f.index)) total += f.size;
    }
    return total;
  }

  int _addedBytes(TaskItem task, Set<int> sel) {
    var total = 0;
    for (final f in task.files) {
      if (sel.contains(f.index) && !f.selected) {
        final rem = f.size - f.completed;
        if (rem > 0) total += rem;
      }
    }
    return total;
  }

  Future<void> _apply(TaskItem task) async {
    final lang = widget.state.lang;
    final sel = _currentSelection(task);
    if (sel.isEmpty) {
      setState(() => _error = L.t(lang, 'noFilesSelected'));
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final indices = sel.toList()..sort();
    final wasPending = task.isPending;
    final env = await widget.state.updateSelection(task.id, indices);
    if (!mounted) return;
    if (!env.ok) {
      setState(() {
        _busy = false;
        _error = L.error(lang, env.code, env.message);
      });
      return;
    }
    setState(() {
      _busy = false;
      _draft = null;
      _error = null;
    });
    messenger.showSnackBar(
      SnackBar(content: Text(L.t(lang, wasPending ? 'downloadStarted' : 'selectionUpdated'))),
    );
  }

  Future<void> _copy(String text) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: text));
    messenger.showSnackBar(SnackBar(content: Text(L.t(widget.state.lang, 'copied'))));
  }

  Future<void> _retry(TaskItem task) async {
    final messenger = ScaffoldMessenger.of(context);
    final env = await widget.state.retryTask(task);
    if (!env.ok) {
      messenger.showSnackBar(SnackBar(content: Text(L.error(widget.state.lang, env.code, env.message))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final lang = widget.state.lang;
    final task = widget.task;
    final (stFg, stSoft) = c.statusPair(task.status);
    final sel = _currentSelection(task);
    final dirty = _isDirty(task);
    final showStats = task.status == 'downloading' ||
        task.status == 'paused' ||
        task.status == 'seeding' ||
        task.status == 'done';
    final editable = task.status != 'parsing' && task.status != 'error' && task.files.isNotEmpty;
    final history = widget.state.taskSpeedHistory[task.id] ?? const <int>[];

    return Material(
      color: c.panel,
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(12, 14, 16, 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.line)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton(
                  tooltip: L.t(lang, 'close'),
                  icon: Icon(Icons.arrow_back_ios_new_rounded, size: 17, color: c.muted),
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onClose,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.displayName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text, height: 1.3),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                            decoration: BoxDecoration(
                              color: stSoft,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              statusLabel(lang, task.status),
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: stFg),
                            ),
                          ),
                          if (task.infoHash.isNotEmpty)
                            InkWell(
                              onTap: () => _copy(task.infoHash),
                              child: Text(
                                task.infoHash.length > 8 ? task.infoHash.substring(0, 8) : task.infoHash,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: c.muted,
                                  decoration: TextDecoration.underline,
                                  decorationStyle: TextDecorationStyle.dashed,
                                ),
                              ),
                            ),
                          if (task.totalSize > 0)
                            Text(
                              formatBytes(task.totalSize),
                              style: TextStyle(fontSize: 12, color: c.muted),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Scrollable body
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showStats) ...[
                    _buildMetricTiles(c, lang, task),
                    if (history.length >= 2)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                        child: Stack(
                          children: [
                            SpeedSparkline(
                              samples: history,
                              color: task.status == 'seeding' ? c.seed : c.accent,
                              width: double.infinity,
                              height: 58,
                            ),
                            Positioned(
                              right: 0,
                              top: 0,
                              child: Text(L.t(lang, 'last60s'), style: TextStyle(fontSize: 11, color: c.faint)),
                            ),
                          ],
                        ),
                      ),
                    _buildBigProgress(c, task, stFg),
                  ] else
                    const SizedBox(height: 12),

                  _buildContextBanner(c, lang, task),

                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: Text(_error!, style: TextStyle(color: c.err, fontSize: 12.5)),
                    ),

                  if (task.status == 'parsing')
                    _buildParsingSteps(c, lang, task)
                  else if (task.status == 'error')
                    _buildInfoTab(c, lang, task)
                  else ...[
                    // Tabs
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                      child: Row(
                        children: [
                          _tabBtn(c, '${L.t(lang, 'tabFiles')} (${task.files.length})', _tab == 'files', () {
                            setState(() => _tab = 'files');
                          }),
                          const SizedBox(width: 16),
                          _tabBtn(c, L.t(lang, 'tabInfo'), _tab == 'info', () {
                            setState(() => _tab = 'info');
                          }),
                        ],
                      ),
                    ),
                    if (_tab == 'files')
                      TaskFileTreeView(
                        task: task,
                        lang: lang,
                        selection: sel,
                        editable: editable && !_busy,
                        onSelectionChanged: (next) => setState(() {
                          _draft = next;
                          _error = null;
                        }),
                      )
                    else
                      _buildInfoTab(c, lang, task),
                  ],
                ],
              ),
            ),
          ),

          // Footer
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: c.panel,
              border: Border(top: BorderSide(color: c.line)),
            ),
            child: _buildFooter(c, lang, task, sel, dirty),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricTiles(AppColors c, String lang, TaskItem task) {
    final etaText = task.status == 'downloading'
        ? (task.etaSeconds != null ? formatEta(task.etaSeconds!) : '—')
        : (task.status == 'done' || task.status == 'seeding' ? L.t(lang, 'statusDone') : '—');
    final speedText = task.status == 'seeding'
        ? '↑ ${formatSpeed(task.uploadRate)}'
        : formatSpeed(task.downloadRate);

    Widget tile(String label, String value) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: c.panel,
            border: Border(right: BorderSide(color: c.line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontSize: 11, color: c.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: c.text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: Row(
        children: [
          tile(L.t(lang, 'progressLabel'), '${(task.progress * 100).clamp(0, 100).toStringAsFixed(1)}%'),
          tile(L.t(lang, 'speedLabel'), speedText),
          tile(L.t(lang, 'etaLabel'), etaText),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              color: c.panel,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(L.t(lang, 'peersSeedersLabel'), style: TextStyle(fontSize: 11, color: c.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(
                    '${task.peers} / ${task.seeders}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: c.text,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBigProgress(AppColors c, TaskItem task, Color barColor) {
    final partial = task.selectedSize > 0 && task.selectedSize < task.totalSize;
    final done = partial ? task.selectedDone : task.downloaded;
    final total = partial ? task.selectedSize : task.totalSize;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: task.progress.clamp(0.0, 1.0),
              minHeight: 7,
              color: barColor,
              backgroundColor: c.panel2,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${formatBytes(done)} / ${formatBytes(total)}',
                style: TextStyle(
                  fontSize: 12,
                  color: c.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '${(task.progress * 100).clamp(0, 100).toStringAsFixed(1)}%',
                style: TextStyle(
                  fontSize: 12,
                  color: c.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildContextBanner(AppColors c, String lang, TaskItem task) {
    if (task.status == 'downloading' && task.peers <= 1) {
      return _noteCard(
        bg: c.warnSoft,
        iconColor: c.warn,
        icon: Icons.warning_amber_rounded,
        title: L.t(lang, 'lowPeersTitle'),
        body: L.t(lang, 'lowPeersBullets'),
        textColor: c.text,
      );
    }
    if (task.status == 'error') {
      return _noteCard(
        bg: c.errSoft,
        iconColor: c.err,
        icon: Icons.error_outline_rounded,
        title: L.t(lang, 'errorBannerTitle'),
        body: task.errorCode == 'METADATA_TIMEOUT'
            ? L.t(lang, 'errorBannerBullets')
            : (task.errorMessage.isNotEmpty ? task.errorMessage : L.t(lang, 'errorBannerBullets')),
        textColor: c.text,
        actions: Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: c.err, foregroundColor: Colors.white, visualDensity: VisualDensity.compact),
              onPressed: () => _retry(task),
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: Text(L.t(lang, 'retry')),
            ),
            if (task.magnet.isNotEmpty)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => _copy(task.magnet),
                icon: const Icon(Icons.copy_rounded, size: 15),
                label: Text(L.t(lang, 'copyMagnet')),
              ),
          ],
        ),
      );
    }
    if (task.status == 'pending') {
      return _noteCard(
        bg: c.accentSoft,
        iconColor: c.accent,
        icon: Icons.info_outline_rounded,
        title: L.t(lang, 'pendingBannerTitle'),
        body: L.t(lang, 'pendingBannerBody'),
        textColor: c.text,
      );
    }
    return const SizedBox.shrink();
  }

  Widget _noteCard({
    required Color bg,
    required Color iconColor,
    required IconData icon,
    required String title,
    required String body,
    required Color textColor,
    Widget? actions,
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(11)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textColor)),
                const SizedBox(height: 3),
                Text(body, style: TextStyle(fontSize: 12.2, height: 1.45, color: textColor.withValues(alpha: 0.85))),
                if (actions != null) ...[
                  const SizedBox(height: 8),
                  actions,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildParsingSteps(AppColors c, String lang, TaskItem task) {
    final elapsed = (DateTime.now().millisecondsSinceEpoch ~/ 1000) - task.addedAt;
    final safeElapsed = elapsed < 0 ? 0 : elapsed;

    Widget stepRow(int state, String text) {
      // state: 0 = waiting, 1 = running, 2 = done
      Widget dot;
      if (state == 2) {
        dot = Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(color: c.ok, shape: BoxShape.circle),
          child: const Icon(Icons.check_rounded, size: 13, color: Colors.white),
        );
      } else if (state == 1) {
        dot = SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
        );
      } else {
        dot = Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: c.line, width: 1.6),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            dot,
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: TextStyle(fontSize: 13, color: state > 0 ? c.text : c.muted),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          stepRow(safeElapsed >= 1 ? 2 : 1, L.t(lang, 'stepDht')),
          stepRow(safeElapsed >= 3 ? 2 : (safeElapsed >= 1 ? 1 : 0), L.t(lang, 'stepTracker')),
          stepRow(safeElapsed >= 3 ? 1 : 0, L.t(lang, 'stepMetadata')),
          stepRow(0, L.t(lang, 'stepSelect')),
          const SizedBox(height: 8),
          Text(
            '${L.t(lang, 'waitedPrefix')} ${formatClock(safeElapsed)} · ${L.t(lang, 'parsingSlowNote')}',
            style: TextStyle(fontSize: 12, color: c.faint),
          ),
          const SizedBox(height: 14),
          for (final alpha in [0.9, 0.65, 0.4])
            Container(
              height: 36,
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: c.panel2.withValues(alpha: alpha),
                borderRadius: BorderRadius.circular(8),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildInfoTab(AppColors c, String lang, TaskItem task) {
    Widget kv(String label, String value, {bool mono = false, Widget? trailing}) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 82,
              child: Text(label, style: TextStyle(fontSize: 12.5, color: c.muted)),
            ),
            Expanded(
              child: SelectableText(
                value,
                maxLines: 2,
                style: TextStyle(
                  fontSize: mono ? 12 : 13,
                  fontFamily: mono ? 'monospace' : null,
                  color: c.text,
                ),
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      child: Column(
        children: [
          kv(
            L.t(lang, 'infoSavePath'),
            task.savePath,
            mono: true,
            trailing: IconButton(
              tooltip: L.t(lang, 'openFolder'),
              icon: Icon(Icons.folder_open_rounded, size: 18, color: c.muted),
              visualDensity: VisualDensity.compact,
              onPressed: () => openFolderOrShowDialog(context, widget.state, task.savePath),
            ),
          ),
          kv(
            L.t(lang, 'infoHash'),
            task.infoHash,
            mono: true,
            trailing: IconButton(
              tooltip: L.t(lang, 'copied'),
              icon: Icon(Icons.copy_rounded, size: 17, color: c.muted),
              visualDensity: VisualDensity.compact,
              onPressed: () => _copy(task.infoHash),
            ),
          ),
          if (task.magnet.isNotEmpty)
            kv(
              L.t(lang, 'infoMagnet'),
              task.magnet,
              mono: true,
              trailing: IconButton(
                tooltip: L.t(lang, 'copyMagnet'),
                icon: Icon(Icons.copy_rounded, size: 17, color: c.muted),
                visualDensity: VisualDensity.compact,
                onPressed: () => _copy(task.magnet),
              ),
            ),
          kv(L.t(lang, 'infoTotalSize'), formatBytes(task.totalSize)),
          kv(L.t(lang, 'infoFiles'), '${task.files.length} · ${L.t(lang, 'selectedShort')} ${task.selected.length}'),
          kv(L.t(lang, 'infoAddedAt'), formatTimestamp(task.addedAt, lang)),
          if (task.completedAt > 0)
            kv(L.t(lang, 'infoCompletedAt'), formatTimestamp(task.completedAt, lang)),
          kv(L.t(lang, 'infoUploaded'), formatBytes(task.uploaded)),
        ],
      ),
    );
  }

  Widget _tabBtn(AppColors c, String label, bool active, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: active ? c.accent : Colors.transparent, width: 2),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: active ? c.text : c.muted,
          ),
        ),
      ),
    );
  }

  Widget _buildFooter(AppColors c, String lang, TaskItem task, Set<int> sel, bool dirty) {
    if (task.isPending) {
      final size = _selectedSize(task, sel);
      return Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${L.t(lang, 'selectedShort')} ${sel.length} / ${task.files.length}',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text),
                ),
                Text(formatBytes(size), style: TextStyle(fontSize: 12, color: c.muted)),
              ],
            ),
          ),
          TextButton(
            onPressed: _busy ? null : () => widget.onRequestDelete(task),
            child: Text(L.t(lang, 'cancel')),
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            onPressed: (_busy || sel.isEmpty) ? null : () => _apply(task),
            icon: _busy
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.download_rounded, size: 17),
            label: Text(L.t(lang, 'startDownload')),
          ),
        ],
      );
    }

    if (dirty) {
      final added = _addedBytes(task, sel);
      return Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(L.t(lang, 'selectionChanged'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text)),
                if (added > 0)
                  Text('+${formatBytes(added)}', style: TextStyle(fontSize: 12, color: c.muted)),
              ],
            ),
          ),
          TextButton(
            onPressed: _busy ? null : () => setState(() => _draft = null),
            child: Text(L.t(lang, 'revert')),
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            onPressed: (_busy || sel.isEmpty) ? null : () => _apply(task),
            icon: _busy
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.download_rounded, size: 17),
            label: Text(L.t(lang, 'downloadSelectedShort')),
          ),
        ],
      );
    }

    Widget? primaryBtn;
    switch (task.status) {
      case 'downloading':
      case 'parsing':
        primaryBtn = FilledButton.tonalIcon(
          onPressed: () => widget.state.pauseTask(task.id),
          icon: const Icon(Icons.pause_rounded, size: 17),
          label: Text(L.t(lang, 'pause')),
        );
        break;
      case 'paused':
        primaryBtn = FilledButton.tonalIcon(
          onPressed: () => widget.state.resumeTask(task.id),
          icon: const Icon(Icons.play_arrow_rounded, size: 17),
          label: Text(L.t(lang, 'resume')),
        );
        break;
      case 'seeding':
        primaryBtn = FilledButton.tonalIcon(
          onPressed: () => widget.state.pauseTask(task.id),
          icon: const Icon(Icons.stop_rounded, size: 17),
          label: Text(L.t(lang, 'stopSeeding')),
        );
        break;
      case 'error':
        primaryBtn = FilledButton.icon(
          onPressed: () => _retry(task),
          icon: const Icon(Icons.refresh_rounded, size: 17),
          label: Text(L.t(lang, 'retry')),
        );
        break;
    }

    return Row(
      children: [
        Expanded(
          child: task.isDone
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(L.t(lang, 'doneBannerTitle'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text)),
                    Text(L.t(lang, 'doneBannerSub'), style: TextStyle(fontSize: 11.5, color: c.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                )
              : const SizedBox.shrink(),
        ),
        IconButton(
          tooltip: L.t(lang, 'remove'),
          icon: Icon(Icons.delete_outline_rounded, size: 19, color: c.muted),
          onPressed: () => widget.onRequestDelete(task),
        ),
        const SizedBox(width: 4),
        FilledButton.tonalIcon(
          onPressed: () => openFolderOrShowDialog(context, widget.state, task.savePath),
          icon: const Icon(Icons.folder_open_rounded, size: 17),
          label: Text(L.t(lang, 'openFolder')),
        ),
        if (primaryBtn != null) ...[
          const SizedBox(width: 6),
          primaryBtn,
        ],
      ],
    );
  }
}

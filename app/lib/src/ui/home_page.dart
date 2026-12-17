import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../l10n.dart';
import '../models.dart';
import 'add_dialog.dart';
import 'file_select_dialog.dart';
import 'settings_page.dart';
import 'torrent_picker.dart';
import 'util.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state});

  final AppState state;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _dialogOpen = false;
  bool _candidateScheduled = false;
  bool _storagePromptOpen = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onStateChanged());
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted) return;
    if (widget.state.needsStoragePrompt && !_storagePromptOpen && !_dialogOpen) {
      _storagePromptOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await _showStoragePrompt();
        _storagePromptOpen = false;
      });
      return;
    }
    if (widget.state.clipboardCandidate != null && !_dialogOpen && !_candidateScheduled) {
      _candidateScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _candidateScheduled = false;
        _handleClipboardCandidate();
      });
    }
  }

  Future<void> _showStoragePrompt() async {
    if (!mounted || _dialogOpen) return;
    _dialogOpen = true;
    try {
      final lang = widget.state.lang;
      final choice = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(L.t(lang, 'storageTitle')),
          content: Text(L.t(lang, 'storageBody')),
          actions: [
            TextButton(onPressed: () => Navigator.of(c).pop('later'), child: Text(L.t(lang, 'storageLater'))),
            FilledButton(onPressed: () => Navigator.of(c).pop('grant'), child: Text(L.t(lang, 'storageGrant'))),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == 'grant') {
        await widget.state.requestStorageAccess();
      } else {
        widget.state.dismissStoragePrompt();
      }
    } finally {
      _dialogOpen = false;
    }
  }

  Future<void> _handleClipboardCandidate() async {
    if (_dialogOpen || !mounted) return;
    final raw = widget.state.takeClipboardCandidate();
    if (raw == null || !raw.toLowerCase().contains('magnet:?')) return;
    // Already-added links must not pop the dialog again (clipboard watcher,
    // shared text or a re-delivered Android intent).
    if (await widget.state.hasTaskForText(raw)) return;
    if (!mounted || _dialogOpen) return;
    await _openAdd(prefill: raw);
  }

  Future<void> _openAdd({String? prefill}) async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    try {
      await showAddMagnetDialog(context, widget.state, prefill: prefill);
    } finally {
      _dialogOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) {
        final s = widget.state;
        final lang = s.lang;
        final theme = Theme.of(context);
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.travel_explore_rounded, size: 20, color: theme.colorScheme.onPrimaryContainer),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(L.t(lang, 'appTitle'), style: const TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.2)),
                    Text(
                      L.t(lang, 'appSubtitle'),
                      style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            height: 1.0,
                          ),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: L.t(lang, 'settings'),
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => SettingsPage(state: s)),
                ),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: !s.ready
              ? const Center(child: CircularProgressIndicator())
              : s.fatalError != null
                  ? _FatalView(state: s)
                  : Column(
                      children: [
                        if (!s.config.hideVpnTip)
                          _VpnTipBanner(lang: lang, onDismiss: s.dismissVpnTip),
                        Expanded(
                          child: s.tasks.isEmpty
                              ? _EmptyView(state: s, onAddMagnet: () => _openAdd())
                              : ListView.separated(
                                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 96),
                                  itemCount: s.tasks.length,
                                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                                  itemBuilder: (context, i) => _TaskCard(state: s, task: s.tasks[i]),
                                ),
                        ),
                      ],
                    ),
          // The empty state already offers "add magnet" / "choose .torrent"
          // buttons, so the floating button only appears once tasks exist.
          floatingActionButton: s.ready && s.fatalError == null && s.tasks.isNotEmpty
              ? FloatingActionButton.extended(
                  onPressed: () => _openAdd(),
                  icon: const Icon(Icons.add_link_rounded),
                  label: Text(L.t(lang, 'addMagnet')),
                )
              : null,
        );
      },
    );
  }
}

/// Dismissible reminder: P2P traffic is often throttled or blocked by
/// networks/ISPs unless an accelerator / VPN (proxy) is enabled.
class _VpnTipBanner extends StatelessWidget {
  const _VpnTipBanner({required this.lang, required this.onDismiss});

  final String lang;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.vpn_lock_rounded, size: 18, color: scheme.onSecondaryContainer),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    L.t(lang, 'vpnTipTitle'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: scheme.onSecondaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    L.t(lang, 'vpnTip'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSecondaryContainer),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: L.t(lang, 'dismiss'),
              icon: Icon(Icons.close_rounded, size: 16, color: scheme.onSecondaryContainer),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              onPressed: onDismiss,
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyView extends StatelessWidget {
  const _EmptyView({required this.state, required this.onAddMagnet});

  final AppState state;
  final VoidCallback onAddMagnet;

  @override
  Widget build(BuildContext context) {
    final lang = state.lang;
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_download_outlined, size: 72, color: theme.colorScheme.outlineVariant),
            const SizedBox(height: 16),
            Text(L.t(lang, 'emptyTitle'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Text(
                L.t(lang, 'emptyHint'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: onAddMagnet,
                  icon: const Icon(Icons.add_link_rounded, size: 18),
                  label: Text(L.t(lang, 'addMagnet')),
                ),
                OutlinedButton.icon(
                  onPressed: () => pickAndAddTorrent(context, state),
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: Text(L.t(lang, 'pickTorrent')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FatalView extends StatelessWidget {
  const _FatalView({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 56, color: theme.colorScheme.error),
            const SizedBox(height: 12),
            Text('Core initialization failed', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            SelectableText(
              state.fatalError ?? '',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.state, required this.task});

  final AppState state;
  final TaskItem task;

  Future<void> _confirmRemove(BuildContext context) async {
    final lang = state.lang;
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L.t(lang, 'confirmDeleteTitle')),
        content: Text('${L.t(lang, 'confirmDeleteBody')}\n\n${task.displayName}'),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop('cancel'), child: Text(L.t(lang, 'cancel'))),
          TextButton(onPressed: () => Navigator.of(c).pop('keep'), child: Text(L.t(lang, 'keepFiles'))),
          FilledButton(onPressed: () => Navigator.of(c).pop('delete'), child: Text(L.t(lang, 'deleteFiles'))),
        ],
      ),
    );
    if (choice == 'keep') await state.removeTask(task.id, false);
    if (choice == 'delete') await state.removeTask(task.id, true);
  }

  Future<void> _retry(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final env = await state.retryTask(task);
    if (!env.ok) {
      messenger.showSnackBar(SnackBar(content: Text(L.error(state.lang, env.code, env.message))));
    }
  }

  Future<void> _copyMagnet(BuildContext context) async {
    if (task.magnet.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: task.magnet));
    messenger.showSnackBar(SnackBar(content: Text(L.t(state.lang, 'magnetCopied'))));
  }

  Future<void> _openFolder(BuildContext context) => openFolderOrShowDialog(context, state, task.savePath);

  Future<void> _openFiles(BuildContext context) async {
    if (task.isPending) {
      await showFileSelectDialog(context, state, task);
    } else {
      await showTaskFilesDialog(context, state, task);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = state.lang;
    final theme = Theme.of(context);
    final color = statusColor(context, task.status);
    final showPath = task.savePath.isNotEmpty && task.status != 'parsing';

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      task.displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (task.status == 'downloading' || task.status == 'seeding' || task.status == 'parsing')
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: SizedBox(
                            width: 10,
                            height: 10,
                            child: CircularProgressIndicator(strokeWidth: 1.6, color: color),
                          ),
                        ),
                      Text(
                        statusLabel(lang, task.status),
                        style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: '',
                  icon: const Icon(Icons.more_vert_rounded, size: 20),
                  onSelected: (action) async {
                    switch (action) {
                      case 'select':
                      case 'view':
                        await _openFiles(context);
                        break;
                      case 'pause':
                        await state.pauseTask(task.id);
                        break;
                      case 'resume':
                        await state.resumeTask(task.id);
                        break;
                      case 'retry':
                        await _retry(context);
                        break;
                      case 'copyMagnet':
                        await _copyMagnet(context);
                        break;
                      case 'remove':
                        await _confirmRemove(context);
                        break;
                    }
                  },
                  itemBuilder: (_) => [
                    if (task.isPending)
                      PopupMenuItem(
                        value: 'select',
                        child: ListTile(leading: const Icon(Icons.checklist_rounded), title: Text(L.t(lang, 'selectFiles')), contentPadding: EdgeInsets.zero),
                      ),
                    if (!task.isPending && task.files.isNotEmpty)
                      PopupMenuItem(
                        value: 'view',
                        child: ListTile(leading: const Icon(Icons.list_alt_rounded), title: Text(L.t(lang, 'viewFiles')), contentPadding: EdgeInsets.zero),
                      ),
                    if (task.status == 'downloading' || task.status == 'seeding' || task.status == 'parsing' || task.status == 'pending')
                      PopupMenuItem(
                        value: 'pause',
                        child: ListTile(leading: const Icon(Icons.pause_rounded), title: Text(L.t(lang, 'pause')), contentPadding: EdgeInsets.zero),
                      ),
                    if (task.isPaused)
                      PopupMenuItem(
                        value: 'resume',
                        child: ListTile(leading: const Icon(Icons.play_arrow_rounded), title: Text(L.t(lang, 'resume')), contentPadding: EdgeInsets.zero),
                      ),
                    if (task.isError)
                      PopupMenuItem(
                        value: 'retry',
                        child: ListTile(leading: const Icon(Icons.refresh_rounded), title: Text(L.t(lang, 'retry')), contentPadding: EdgeInsets.zero),
                      ),
                    if (task.magnet.isNotEmpty)
                      PopupMenuItem(
                        value: 'copyMagnet',
                        child: ListTile(leading: const Icon(Icons.link_rounded), title: Text(L.t(lang, 'copyMagnet')), contentPadding: EdgeInsets.zero),
                      ),
                    PopupMenuItem(
                      value: 'remove',
                      child: ListTile(leading: const Icon(Icons.delete_outline_rounded), title: Text(L.t(lang, 'remove')), contentPadding: EdgeInsets.zero),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _buildBody(context, lang, theme),
            ),
            if (showPath) ...[
              const SizedBox(height: 8),
              InkWell(
                onTap: () => _openFolder(context),
                borderRadius: const BorderRadius.all(Radius.circular(6)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Icon(Icons.folder_outlined, size: 13, color: theme.colorScheme.outline),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          task.savePath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline, fontSize: 11),
                        ),
                      ),
                      Icon(Icons.open_in_new_rounded, size: 12, color: theme.colorScheme.outline),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, String lang, ThemeData theme) {
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    switch (task.status) {
      case 'parsing':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const ClipRRect(
              borderRadius: BorderRadius.all(Radius.circular(4)),
              child: LinearProgressIndicator(minHeight: 5),
            ),
            const SizedBox(height: 8),
            Text(L.t(lang, 'parsingHint'), style: muted),
            const SizedBox(height: 2),
            Text(L.t(lang, 'searchingPeers'), style: muted?.copyWith(fontSize: 11)),
          ],
        );
      case 'pending':
        return Row(
          children: [
            Expanded(child: Text(L.t(lang, 'pendingHint'), style: muted)),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: () => showFileSelectDialog(context, state, task),
              icon: const Icon(Icons.checklist_rounded, size: 18),
              label: Text(L.t(lang, 'selectFiles')),
            ),
          ],
        );
      case 'error':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              task.errorCode == 'METADATA_TIMEOUT' ? L.t(lang, 'errorMetadata') : (task.errorMessage.isNotEmpty ? task.errorMessage : L.t(lang, 'statusError')),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _retry(context),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: Text(L.t(lang, 'retry')),
            ),
          ],
        );
      default:
        return _buildProgress(context, lang, theme);
    }
  }

  Widget _buildProgress(BuildContext context, String lang, ThemeData theme) {
    final partial = task.selectedSize > 0 && task.selectedSize < task.totalSize;
    final doneBytes = partial ? task.selectedDone : task.downloaded;
    final totalBytes = partial ? task.selectedSize : task.totalSize;
    final sizeText = partial
        ? '${L.t(lang, 'downloadedLabel')} ${formatBytes(doneBytes)} / ${L.t(lang, 'selectedLabel')} ${formatBytes(totalBytes)}'
        : '${formatBytes(doneBytes)} / ${formatBytes(totalBytes)}';
    final isDone = task.status == 'done';

    // Primary stat reflects what the task is doing right now: completed tasks
    // show the final size (no stale speed), paused tasks show size only,
    // seeding shows upload progress, downloading shows speed + size.
    final Widget primaryStat;
    if (isDone) {
      primaryStat = _stat(theme, Icons.check_circle_outline_rounded, sizeText);
    } else if (task.status == 'paused') {
      primaryStat = _stat(theme, Icons.south_rounded, sizeText);
    } else if (task.status == 'seeding') {
      primaryStat = _stat(theme, Icons.north_rounded, '${formatSpeed(task.uploadRate)} · ${formatBytes(task.uploaded)}');
    } else {
      primaryStat = _stat(theme, Icons.south_rounded, '${formatSpeed(task.downloadRate)} · $sizeText');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: const BorderRadius.all(Radius.circular(4)),
                child: LinearProgressIndicator(
                  value: task.progress.clamp(0.0, 1.0),
                  minHeight: 6,
                  color: statusColor(context, task.status),
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text('${(task.progress * 100).clamp(0, 100).toStringAsFixed(1)}%', style: theme.textTheme.labelMedium),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            primaryStat,
            if (task.etaSeconds != null)
              _stat(theme, Icons.schedule_rounded, formatEta(task.etaSeconds!)),
            if (partial) _stat(theme, Icons.inventory_2_outlined, '${L.t(lang, 'totalLabel')} ${formatBytes(task.totalSize)}'),
            if (!isDone && task.status != 'paused') ...[
              _stat(theme, Icons.hub_outlined, '${L.t(lang, 'peers')} ${task.peers}'),
              _stat(theme, Icons.volunteer_activism_outlined, '${L.t(lang, 'seeders')} ${task.seeders}'),
            ],
            if (task.files.isNotEmpty)
              _stat(theme, Icons.description_outlined, '${task.files.length} ${L.t(lang, 'filesCount')}'),
          ],
        ),
        if (task.status == 'downloading' && task.peers <= 1) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 13, color: theme.colorScheme.outline),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  L.t(lang, 'slowHint'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontSize: 11),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _actions(context, lang),
        ),
      ],
    );
  }

  List<Widget> _actions(BuildContext context, String lang) {
    final openFolder = FilledButton.tonalIcon(
      onPressed: () => _openFolder(context),
      icon: const Icon(Icons.folder_open_rounded, size: 18),
      label: Text(L.t(lang, 'openFolder')),
    );
    final viewFiles = OutlinedButton.icon(
      onPressed: () => _openFiles(context),
      icon: const Icon(Icons.list_alt_rounded, size: 18),
      label: Text(L.t(lang, 'viewFiles')),
    );
    switch (task.status) {
      case 'downloading':
        return [
          FilledButton.tonalIcon(
            onPressed: () => _openFiles(context),
            icon: const Icon(Icons.list_alt_rounded, size: 18),
            label: Text(L.t(lang, 'viewFiles')),
          ),
          OutlinedButton.icon(
            onPressed: () => state.pauseTask(task.id),
            icon: const Icon(Icons.pause_rounded, size: 18),
            label: Text(L.t(lang, 'pause')),
          ),
        ];
      case 'paused':
        return [
          FilledButton.tonalIcon(
            onPressed: () => state.resumeTask(task.id),
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(L.t(lang, 'resume')),
          ),
          viewFiles,
        ];
      case 'seeding':
        return [viewFiles];
      case 'done':
        return [
          openFolder,
          OutlinedButton.icon(
            onPressed: () => _openFiles(context),
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            label: Text(L.t(lang, 'continueDownload')),
          ),
        ];
      default:
        return const [];
    }
  }

  Widget _stat(ThemeData theme, IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: theme.colorScheme.outline),
        const SizedBox(width: 4),
        Text(text, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

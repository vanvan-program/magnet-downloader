import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../l10n.dart';
import '../models.dart';
import 'detail_panel.dart';
import 'settings_page.dart';
import 'sparkline.dart';
import 'theme.dart';
import 'torrent_picker.dart';
import 'util.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state});

  final AppState state;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final TextEditingController _omniController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _omniFocus = FocusNode();
  final FocusNode _searchFocus = FocusNode();

  String _filter = 'all'; // all | active | pending | paused | done | error
  String _sort = 'added'; // added | name | progress | speed | size
  String _searchQuery = '';
  int? _selectedId;
  bool _omniBusy = false;
  MagnetPreview _omniPreview = const MagnetPreview(empty: true);

  /// Non-modal clipboard/share candidate card displayed at bottom-right.
  String? _clipCardRaw;
  MagnetPreview? _clipCardPreview;

  bool _storagePromptOpen = false;
  bool _candidateScheduled = false;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state.addListener(_onStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onStateChanged());
  }

  @override
  void dispose() {
    state.removeListener(_onStateChanged);
    _omniController.dispose();
    _searchController.dispose();
    _omniFocus.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted) return;
    if (state.needsStoragePrompt && !_storagePromptOpen) {
      _storagePromptOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await _showStoragePrompt();
        _storagePromptOpen = false;
      });
      return;
    }
    if (state.clipboardCandidate != null && !_candidateScheduled) {
      _candidateScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _candidateScheduled = false;
        _handleClipboardCandidate();
      });
    }
  }

  Future<void> _showStoragePrompt() async {
    if (!mounted) return;
    final lang = state.lang;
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
      await state.requestStorageAccess();
    } else {
      state.dismissStoragePrompt();
    }
  }

  Future<void> _handleClipboardCandidate() async {
    if (!mounted) return;
    final raw = state.takeClipboardCandidate();
    if (raw == null || !raw.toLowerCase().contains('magnet:?')) return;
    if (await state.hasTaskForText(raw)) return;
    if (!mounted) return;
    final preview = parseMagnetPreview(raw);
    if (!preview.valid) return;
    setState(() {
      _clipCardRaw = raw;
      _clipCardPreview = preview;
    });
  }

  Future<void> _submitOmni([String? overrideRaw]) async {
    if (_omniBusy) return;
    final lang = state.lang;
    final raw = (overrideRaw ?? _omniController.text).trim();
    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(L.t(lang, 'errorEmpty'))));
      return;
    }
    setState(() => _omniBusy = true);
    final messenger = ScaffoldMessenger.of(context);
    final env = await state.addMagnet(raw);
    if (!mounted) return;
    setState(() => _omniBusy = false);
    if (!env.ok) {
      messenger.showSnackBar(SnackBar(content: Text(L.error(lang, env.code, env.message))));
      return;
    }
    if (overrideRaw == null) {
      _omniController.clear();
      _omniPreview = const MagnetPreview(empty: true);
    }
    final newId = env.data is Map ? (env.data as Map)['id'] as int? : null;
    setState(() {
      if (_filter != 'all' && _filter != 'active') _filter = 'all';
      if (newId != null) _selectedId = newId;
    });
    messenger.showSnackBar(SnackBar(content: Text(L.t(lang, 'added'))));
  }

  Future<void> _pasteOmni() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    setState(() {
      _omniController.text = text;
      _omniPreview = parseMagnetPreview(text);
    });
    _omniFocus.requestFocus();
  }

  Future<void> _pickTorrent() async {
    final beforeIds = {for (final t in state.tasks) t.id};
    final ok = await pickAndAddTorrent(context, state);
    if (!ok || !mounted) return;
    for (final t in state.tasks) {
      if (!beforeIds.contains(t.id)) {
        setState(() {
          if (_filter != 'all' && _filter != 'pending') _filter = 'all';
          _selectedId = t.id;
        });
        break;
      }
    }
  }

  Future<void> _toggleTheme() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    await state.updateConfig({'theme': isDark ? 'light' : 'dark'});
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SettingsPage(state: state)),
    );
  }

  Future<void> _confirmRemove(TaskItem task) async {
    final lang = state.lang;
    final c = AppColors.of(context);
    var deleteFiles = false;
    final partial = task.selectedSize > 0 && task.selectedSize < task.totalSize;
    final doneBytes = partial ? task.selectedDone : task.downloaded;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(L.t(lang, 'confirmDeleteTitle')),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600, color: c.text),
                ),
                const SizedBox(height: 12),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setDialogState(() => deleteFiles = !deleteFiles),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      border: Border.all(color: deleteFiles ? c.err : c.line),
                      borderRadius: BorderRadius.circular(10),
                      color: deleteFiles ? c.errSoft : Colors.transparent,
                    ),
                    child: Row(
                      children: [
                        Checkbox(
                          value: deleteFiles,
                          activeColor: c.err,
                          onChanged: (v) => setDialogState(() => deleteFiles = v == true),
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                L.t(lang, 'deleteAlsoFiles'),
                                style: TextStyle(fontWeight: FontWeight.w500, color: c.text),
                              ),
                              Text(
                                doneBytes > 0
                                    ? '${L.t(lang, 'deleteWillErase')} ${formatBytes(doneBytes)}'
                                    : L.t(lang, 'deleteNoData'),
                                style: TextStyle(fontSize: 12, color: c.muted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(L.t(lang, 'cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: c.err, foregroundColor: Colors.white),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(L.t(lang, 'remove')),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) {
      if (_selectedId == task.id) {
        setState(() => _selectedId = null);
      }
      await state.removeTask(task.id, deleteFiles);
    }
  }

  bool _matchesFilter(TaskItem t, String key) {
    switch (key) {
      case 'active':
        return t.status == 'downloading' || t.status == 'parsing';
      case 'pending':
        return t.status == 'pending';
      case 'paused':
        return t.status == 'paused';
      case 'done':
        return t.status == 'done' || t.status == 'seeding';
      case 'error':
        return t.status == 'error';
      default:
        return true;
    }
  }

  List<TaskItem> _visibleTasks() {
    final q = _searchQuery.trim().toLowerCase();
    final list = state.tasks.where((t) {
      if (!_matchesFilter(t, _filter)) return false;
      if (q.isNotEmpty && !t.displayName.toLowerCase().contains(q)) return false;
      return true;
    }).toList();

    list.sort((a, b) {
      switch (_sort) {
        case 'name':
          return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
        case 'progress':
          return b.progress.compareTo(a.progress);
        case 'speed':
          return b.downloadRate.compareTo(a.downloadRate);
        case 'size':
          return b.totalSize.compareTo(a.totalSize);
        default:
          return b.addedAt.compareTo(a.addedAt);
      }
    });
    return list;
  }

  TaskItem? _selectedTask() {
    final id = _selectedId;
    if (id == null) return null;
    for (final t in state.tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_omniFocus.hasFocus || _searchFocus.hasFocus) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape && _selectedId != null) {
      setState(() => _selectedId = null);
      return KeyEventResult.handled;
    }
    final sel = _selectedTask();
    if (sel == null) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.delete) {
      _confirmRemove(sel);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      if (sel.status == 'downloading' || sel.status == 'parsing' || sel.status == 'seeding') {
        state.pauseTask(sel.id);
        return KeyEventResult.handled;
      } else if (sel.status == 'paused') {
        state.resumeTask(sel.id);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      onKeyEvent: _handleKeyEvent,
      child: AnimatedBuilder(
        animation: state,
        builder: (context, _) {
          final c = AppColors.of(context);
          final lang = state.lang;
          if (!state.ready) {
            return Scaffold(
              backgroundColor: c.bg,
              body: const Center(child: CircularProgressIndicator()),
            );
          }
          if (state.fatalError != null) {
            return Scaffold(
              backgroundColor: c.bg,
              body: _FatalView(state: state),
            );
          }

          final selected = _selectedTask();
          final visible = _visibleTasks();

          return Scaffold(
            backgroundColor: c.bg,
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final isMobile = width < 860;
                  final isWide = width >= 1180;

                  final mainPane = _buildMainPane(c, lang, visible, isMobile: isMobile);

                  return Stack(
                    children: [
                      Row(
                        children: [
                          if (!isMobile) _buildSidebar(c, lang),
                          Expanded(child: mainPane),
                          if (isWide && selected != null)
                            Container(
                              width: 420,
                              decoration: BoxDecoration(
                                border: Border(left: BorderSide(color: c.line)),
                              ),
                              child: TaskDetailPanel(
                                state: state,
                                task: selected,
                                onClose: () => setState(() => _selectedId = null),
                                onRequestDelete: _confirmRemove,
                              ),
                            ),
                        ],
                      ),

                      // Overlay drawer (tablet) or full-screen detail (mobile)
                      if (!isWide && selected != null) ...[
                        if (!isMobile)
                          Positioned.fill(
                            child: GestureDetector(
                              onTap: () => setState(() => _selectedId = null),
                              child: Container(color: Colors.black.withValues(alpha: 0.28)),
                            ),
                          ),
                        Positioned(
                          top: 0,
                          bottom: 0,
                          right: 0,
                          width: isMobile ? width : 420,
                          child: Container(
                            decoration: BoxDecoration(
                              border: isMobile ? null : Border(left: BorderSide(color: c.line)),
                              boxShadow: isMobile
                                  ? null
                                  : [BoxShadow(color: Colors.black.withValues(alpha: 0.16), blurRadius: 24)],
                            ),
                            child: TaskDetailPanel(
                              state: state,
                              task: selected,
                              onClose: () => setState(() => _selectedId = null),
                              onRequestDelete: _confirmRemove,
                            ),
                          ),
                        ),
                      ],

                      // Non-modal clipboard detected card
                      if (_clipCardRaw != null && _clipCardPreview != null)
                        Positioned(
                          right: isMobile ? 12 : 20,
                          left: isMobile ? 12 : null,
                          bottom: 16,
                          child: _buildClipboardCard(c, lang, _clipCardRaw!, _clipCardPreview!),
                        ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSidebar(AppColors c, String lang) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final navItems = [
      ('all', L.t(lang, 'filterAll'), Icons.layers_outlined),
      ('active', L.t(lang, 'filterActive'), Icons.download_rounded),
      ('pending', L.t(lang, 'filterPending'), Icons.checklist_rounded),
      ('paused', L.t(lang, 'filterPaused'), Icons.pause_rounded),
      ('done', L.t(lang, 'filterDone'), Icons.check_rounded),
      ('error', L.t(lang, 'filterError'), Icons.warning_amber_rounded),
    ];

    return Container(
      width: 236,
      decoration: BoxDecoration(
        color: c.panel,
        border: Border(right: BorderSide(color: c.line)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 14),
            child: Row(
              children: [
                _brandLogo(),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(L.t(lang, 'appTitle'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text, height: 1.1)),
                    Text(L.t(lang, 'appSubtitle'), style: TextStyle(fontSize: 11.5, color: c.muted)),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
            child: Text(L.t(lang, 'navTasks'), style: TextStyle(fontSize: 11, color: c.faint, letterSpacing: 0.5)),
          ),
          for (final item in navItems) _navRow(c, item.$1, item.$2, item.$3),
          const Spacer(),
          _buildNetCard(c, lang),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: _openSettings,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.tune_rounded, size: 17, color: c.muted),
                        const SizedBox(width: 8),
                        Text(L.t(lang, 'settings'), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.muted)),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: L.t(lang, 'toggleTheme'),
                icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: 18, color: c.muted),
                onPressed: _toggleTheme,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _navRow(AppColors c, String key, String label, IconData icon) {
    final active = _filter == key;
    final count = state.tasks.where((t) => _matchesFilter(t, key)).length;
    final hot = key == 'pending' && count > 0;

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => setState(() => _filter = key),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: active ? c.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: active ? c.accent : c.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: active ? c.accent : c.muted,
                  ),
                ),
              ),
              if (hot)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(color: c.warn, borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    '$count',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white),
                  ),
                )
              else
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 12,
                    color: active ? c.accent : c.faint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNetCard(AppColors c, String lang) {
    final downloading = state.tasks.where((t) => t.status == 'downloading').toList();
    final peers = downloading.fold<int>(0, (sum, t) => sum + t.peers);
    final int lvl;
    if (downloading.isEmpty) {
      lvl = 3;
    } else if (peers > 30) {
      lvl = 4;
    } else if (peers > 10) {
      lvl = 3;
    } else if (peers > 3) {
      lvl = 2;
    } else {
      lvl = 1;
    }
    final statusText = [
      '',
      L.t(lang, 'p2pLimited'),
      L.t(lang, 'p2pFair'),
      L.t(lang, 'p2pGood'),
      L.t(lang, 'p2pBest'),
    ][lvl];
    final bad = lvl <= 2;
    final barColor = bad ? c.warn : c.ok;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bad ? c.warnSoft : c.panel2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: bad ? c.warn.withValues(alpha: 0.35) : c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.public_rounded, size: 16, color: bad ? c.warn : c.text),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${L.t(lang, 'p2pConn')} · $statusText',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 1; i <= 4; i++)
                    Container(
                      width: 4,
                      height: 3.0 + i * 3.0,
                      margin: const EdgeInsets.only(left: 2),
                      decoration: BoxDecoration(
                        color: i <= lvl ? barColor : c.line,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            downloading.isNotEmpty
                ? '$peers ${L.t(lang, 'peers')} · ${L.t(lang, 'p2pActiveDht')}${bad ? '\n${L.t(lang, 'p2pLimitedHint')}' : ''}'
                : L.t(lang, 'p2pIdle'),
            style: TextStyle(fontSize: 11.5, color: c.muted, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _buildMainPane(AppColors c, String lang, List<TaskItem> visible, {required bool isMobile}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      children: [
        if (isMobile)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
            child: Row(
              children: [
                _brandLogo(size: 32),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(L.t(lang, 'appTitle'), style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: c.text, height: 1.1)),
                      Text(
                        '↓ ${formatSpeed(state.totalDownloadRate)}  ↑ ${formatSpeed(state.totalUploadRate)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: c.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: L.t(lang, 'toggleTheme'),
                  icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: 20, color: c.muted),
                  onPressed: _toggleTheme,
                ),
                IconButton(
                  tooltip: L.t(lang, 'settings'),
                  icon: Icon(Icons.tune_rounded, size: 20, color: c.muted),
                  onPressed: _openSettings,
                ),
              ],
            ),
          ),

        // Top Omni-bar + global speed card
        Padding(
          padding: EdgeInsets.fromLTRB(isMobile ? 14 : 24, isMobile ? 8 : 16, isMobile ? 14 : 24, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _buildOmniBar(c, lang, isMobile: isMobile)),
              if (!isMobile) ...[
                const SizedBox(width: 14),
                _buildGlobalStatCard(c, lang),
              ],
            ],
          ),
        ),

        // Toolbar (title, search, sort, bulk actions)
        Padding(
          padding: EdgeInsets.fromLTRB(isMobile ? 16 : 24, 10, isMobile ? 16 : 24, 6),
          child: Row(
            children: [
              Text(
                _filterTitle(lang),
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text),
              ),
              const SizedBox(width: 6),
              Text(
                '${visible.length}',
                style: TextStyle(
                  fontSize: 13,
                  color: c.faint,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              if (!isMobile) ...[
                SizedBox(
                  width: 165,
                  height: 32,
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocus,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    style: TextStyle(fontSize: 13, color: c.text),
                    decoration: InputDecoration(
                      hintText: L.t(lang, 'searchTasks'),
                      hintStyle: TextStyle(fontSize: 12.5, color: c.faint),
                      prefixIcon: Icon(Icons.search_rounded, size: 16, color: c.faint),
                      prefixIconConstraints: const BoxConstraints(minWidth: 30),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
                      filled: true,
                      fillColor: c.panel,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(color: c.line),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(color: c.line),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: c.panel,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: c.line),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _sort,
                      isDense: true,
                      style: TextStyle(fontSize: 12.5, color: c.text),
                      dropdownColor: c.panel,
                      items: [
                        DropdownMenuItem(value: 'added', child: Text(L.t(lang, 'sortAdded'))),
                        DropdownMenuItem(value: 'name', child: Text(L.t(lang, 'sortName'))),
                        DropdownMenuItem(value: 'progress', child: Text(L.t(lang, 'sortProgress'))),
                        DropdownMenuItem(value: 'speed', child: Text(L.t(lang, 'sortSpeed'))),
                        DropdownMenuItem(value: 'size', child: Text(L.t(lang, 'sortSize'))),
                      ],
                      onChanged: (v) => setState(() => _sort = v ?? 'added'),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: c.muted,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    await state.pauseAllActive();
                    messenger.showSnackBar(SnackBar(content: Text(L.t(lang, 'pausedAll'))));
                  },
                  icon: const Icon(Icons.pause_rounded, size: 15),
                  label: Text(L.t(lang, 'pauseAll'), style: const TextStyle(fontSize: 12.5)),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: c.muted,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    await state.resumeAllPaused();
                    messenger.showSnackBar(SnackBar(content: Text(L.t(lang, 'resumedAll'))));
                  },
                  icon: const Icon(Icons.play_arrow_rounded, size: 15),
                  label: Text(L.t(lang, 'resumeAll'), style: const TextStyle(fontSize: 12.5)),
                ),
              ],
            ],
          ),
        ),

        // Mobile horizontal filter chips
        if (isMobile)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
            child: Row(
              children: [
                for (final entry in [
                  ('all', L.t(lang, 'filterAll')),
                  ('active', L.t(lang, 'filterActive')),
                  ('pending', L.t(lang, 'filterPending')),
                  ('paused', L.t(lang, 'filterPaused')),
                  ('done', L.t(lang, 'filterDone')),
                  ('error', L.t(lang, 'filterError')),
                ]) ...[
                  _mobileFilterChip(c, entry.$1, entry.$2),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),

        // Task list or empty state
        Expanded(
          child: visible.isEmpty
              ? _buildEmptyState(c, lang)
              : ListView.separated(
                  padding: EdgeInsets.fromLTRB(isMobile ? 12 : 24, 4, isMobile ? 12 : 24, 32),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final task = visible[index];
                    return _TaskRow(
                      task: task,
                      lang: lang,
                      selected: _selectedId == task.id,
                      isMobile: isMobile,
                      onTap: () {
                        setState(() {
                          _selectedId = (_selectedId == task.id && !isMobile) ? null : task.id;
                        });
                      },
                      onOpenDetail: () => setState(() => _selectedId = task.id),
                      onPause: () => state.pauseTask(task.id),
                      onResume: () => state.resumeTask(task.id),
                      onRetry: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final env = await state.retryTask(task);
                        if (!env.ok) {
                          messenger.showSnackBar(SnackBar(content: Text(L.error(lang, env.code, env.message))));
                        }
                      },
                      onOpenFolder: () => openFolderOrShowDialog(context, state, task.savePath),
                      onDelete: () => _confirmRemove(task),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildOmniBar(AppColors c, String lang, {required bool isMobile}) {
    final hasError = _omniPreview.errorCode != null;
    final isValid = _omniPreview.valid;

    String hintText;
    Color hintColor;
    IconData? hintIcon;
    if (_omniPreview.empty) {
      hintText = L.t(lang, 'omniDefaultHint');
      hintColor = c.muted;
    } else if (hasError) {
      hintText = L.error(lang, _omniPreview.errorCode, null);
      hintColor = c.err;
      hintIcon = Icons.error_outline_rounded;
    } else {
      final namePart = _omniPreview.displayName.isNotEmpty ? ' · ${_omniPreview.displayName}' : '';
      final trPart = _omniPreview.trackerCount > 0
          ? ' · ${_omniPreview.trackerCount} ${L.t(lang, 'omniTrackersCount')}'
          : ' · ${L.t(lang, 'omniNoTrackers')}';
      hintText = '${L.t(lang, 'omniValid')}$namePart$trPart · ${L.t(lang, 'omniEnterToAdd')}';
      hintColor = c.ok;
      hintIcon = Icons.check_circle_outline_rounded;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(12, 5, 6, 5),
          decoration: BoxDecoration(
            color: c.panel,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: hasError ? c.err : (isValid ? c.ok : c.line),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            children: [
              Icon(Icons.link_rounded, size: 18, color: c.faint),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _omniController,
                  focusNode: _omniFocus,
                  enabled: !_omniBusy,
                  style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: c.text),
                  decoration: InputDecoration(
                    hintText: L.t(lang, 'omniPlaceholder'),
                    hintStyle: TextStyle(fontFamily: '', fontSize: 13, color: c.faint),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  onChanged: (v) => setState(() => _omniPreview = parseMagnetPreview(v)),
                  onSubmitted: (_) => _submitOmni(),
                ),
              ),
              IconButton(
                tooltip: L.t(lang, 'paste'),
                icon: Icon(Icons.content_paste_rounded, size: 17, color: c.muted),
                visualDensity: VisualDensity.compact,
                onPressed: _omniBusy ? null : _pasteOmni,
              ),
              const SizedBox(width: 2),
              if (isMobile)
                IconButton(
                  tooltip: L.t(lang, 'pickTorrent'),
                  icon: Icon(Icons.upload_file_rounded, size: 18, color: c.text),
                  visualDensity: VisualDensity.compact,
                  onPressed: _omniBusy ? null : _pickTorrent,
                )
              else
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.panel2,
                    foregroundColor: c.text,
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  ),
                  onPressed: _omniBusy ? null : _pickTorrent,
                  icon: const Icon(Icons.upload_file_rounded, size: 16),
                  label: Text(L.t(lang, 'torrentShort'), style: const TextStyle(fontSize: 13)),
                ),
              const SizedBox(width: 6),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: c.accent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
                onPressed: _omniBusy ? null : () => _submitOmni(),
                icon: _omniBusy
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.add_rounded, size: 17),
                label: Text(L.t(lang, 'add'), style: const TextStyle(fontSize: 13)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 5),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              if (hintIcon != null) ...[
                Icon(hintIcon, size: 13, color: hintColor),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Text(
                  hintText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.8, color: hintColor),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildGlobalStatCard(AppColors c, String lang) {
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Icon(Icons.arrow_downward_rounded, size: 11, color: c.muted),
                  const SizedBox(width: 2),
                  Text(L.t(lang, 'downloadLabel'), style: TextStyle(fontSize: 10.5, color: c.muted)),
                ],
              ),
              Text(
                formatSpeed(state.totalDownloadRate),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: c.text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(width: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Icon(Icons.arrow_upward_rounded, size: 11, color: c.muted),
                  const SizedBox(width: 2),
                  Text(L.t(lang, 'uploadLabel'), style: TextStyle(fontSize: 10.5, color: c.muted)),
                ],
              ),
              Text(
                formatSpeed(state.totalUploadRate),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: c.text,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(width: 12),
          SpeedSparkline(
            samples: state.globalDownloadHistory,
            color: c.accent,
            width: 96,
            height: 32,
          ),
        ],
      ),
    );
  }

  Widget _mobileFilterChip(AppColors c, String key, String label) {
    final active = _filter == key;
    final count = state.tasks.where((t) => _matchesFilter(t, key)).length;
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => setState(() => _filter = key),
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: active ? c.text : c.panel,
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

  Widget _buildEmptyState(AppColors c, String lang) {
    final (IconData ic, String title, String hint) = switch (_filter) {
      'active' => (Icons.download_rounded, L.t(lang, 'emptyActiveTitle'), L.t(lang, 'emptyActiveHint')),
      'pending' => (Icons.checklist_rounded, L.t(lang, 'emptyPendingTitle'), L.t(lang, 'emptyPendingHint')),
      'paused' => (Icons.pause_rounded, L.t(lang, 'emptyPausedTitle'), ''),
      'done' => (Icons.check_circle_outline_rounded, L.t(lang, 'emptyDoneTitle'), ''),
      'error' => (Icons.check_rounded, L.t(lang, 'emptyErrorTitle'), L.t(lang, 'emptyErrorHint')),
      _ => (Icons.download_rounded, L.t(lang, 'emptyTitle'), L.t(lang, 'emptyHint')),
    };

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 78,
              height: 78,
              decoration: BoxDecoration(
                color: c.accentSoft,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(ic, size: 36, color: c.accent),
            ),
            const SizedBox(height: 14),
            Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text)),
            if (hint.isNotEmpty) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  hint,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: c.muted, height: 1.5),
                ),
              ),
            ],
            if (_filter == 'all') ...[
              const SizedBox(height: 18),
              OutlinedButton.icon(
                onPressed: _pickTorrent,
                icon: const Icon(Icons.upload_file_rounded, size: 17),
                label: Text(L.t(lang, 'pickTorrent')),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildClipboardCard(AppColors c, String lang, String raw, MagnetPreview preview) {
    return Container(
      width: 340,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 24, offset: const Offset(0, 8)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.content_paste_rounded, size: 17, color: c.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  L.t(lang, 'clipDetected'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, size: 16, color: c.muted),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                onPressed: () => setState(() {
                  _clipCardRaw = null;
                  _clipCardPreview = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(color: c.panel2, borderRadius: BorderRadius.circular(7)),
            child: Text(
              preview.displayName.isNotEmpty ? preview.displayName : preview.hash,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: c.muted),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => setState(() {
                  _clipCardRaw = null;
                  _clipCardPreview = null;
                }),
                child: Text(L.t(lang, 'ignore')),
              ),
              const SizedBox(width: 6),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: c.accent,
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () {
                  final link = raw;
                  setState(() {
                    _clipCardRaw = null;
                    _clipCardPreview = null;
                  });
                  _submitOmni(link);
                },
                icon: const Icon(Icons.add_rounded, size: 16),
                label: Text(L.t(lang, 'addDownload')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _brandLogo({double size = 34}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF5B8EF5), Color(0xFF2F6FED), Color(0xFF7C3AED)],
        ),
        boxShadow: [
          BoxShadow(color: const Color(0xFF2F6FED).withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 3)),
        ],
      ),
      child: const Icon(Icons.download_rounded, size: 19, color: Colors.white),
    );
  }

  String _filterTitle(String lang) {
    switch (_filter) {
      case 'active':
        return L.t(lang, 'filterActive');
      case 'pending':
        return L.t(lang, 'filterPending');
      case 'paused':
        return L.t(lang, 'filterPaused');
      case 'done':
        return L.t(lang, 'filterDone');
      case 'error':
        return L.t(lang, 'filterError');
      default:
        return L.t(lang, 'filterAllTitle');
    }
  }
}

class _TaskRow extends StatefulWidget {
  const _TaskRow({
    required this.task,
    required this.lang,
    required this.selected,
    required this.isMobile,
    required this.onTap,
    required this.onOpenDetail,
    required this.onPause,
    required this.onResume,
    required this.onRetry,
    required this.onOpenFolder,
    required this.onDelete,
  });

  final TaskItem task;
  final String lang;
  final bool selected;
  final bool isMobile;
  final VoidCallback onTap;
  final VoidCallback onOpenDetail;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onRetry;
  final VoidCallback onOpenFolder;
  final VoidCallback onDelete;

  @override
  State<_TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<_TaskRow> {
  bool _hovered = false;

  IconData _leadingIcon(TaskItem t) {
    if (t.status == 'parsing') return Icons.public_rounded;
    if (t.status == 'error') return Icons.warning_amber_rounded;
    if (t.status == 'pending') return Icons.checklist_rounded;
    if (t.files.isEmpty) return Icons.insert_drive_file_outlined;
    var largest = t.files.first;
    for (final f in t.files) {
      if (f.size > largest.size) largest = f;
    }
    return fileKindIcon(detectFileKind(largest.path));
  }

  String _subtitle(TaskItem t, String lang) {
    final partial = t.selectedSize > 0 && t.selectedSize < t.totalSize;
    final done = partial ? t.selectedDone : t.downloaded;
    final total = partial ? t.selectedSize : t.totalSize;
    switch (t.status) {
      case 'parsing':
        final elapsed = (DateTime.now().millisecondsSinceEpoch ~/ 1000) - t.addedAt;
        return '${L.t(lang, 'waitedPrefix')} ${formatClock(elapsed < 0 ? 0 : elapsed)}';
      case 'pending':
        return '${t.files.length} ${L.t(lang, 'filesCount')} · ${formatBytes(t.totalSize)}';
      case 'downloading':
        return '${formatBytes(done)} / ${formatBytes(total)} · ${t.peers} ${L.t(lang, 'peers')} · ${t.seeders} ${L.t(lang, 'seeders')}';
      case 'paused':
        return '${formatBytes(done)} / ${formatBytes(total)} · ${(t.progress * 100).clamp(0, 100).toStringAsFixed(1)}%';
      case 'seeding':
        final ratio = total > 0 ? (t.uploaded / total).toStringAsFixed(2) : '0.00';
        return '${formatBytes(t.uploaded)} · $ratio${L.t(lang, 'unitRatio')}';
      case 'done':
        return '${formatBytes(total)} · ${t.files.length} ${L.t(lang, 'filesCount')} · ${formatTimestamp(t.completedAt > 0 ? t.completedAt : t.addedAt, lang)}';
      case 'error':
        return t.errorCode == 'METADATA_TIMEOUT'
            ? L.t(lang, 'errorMetadata')
            : (t.errorMessage.isNotEmpty ? t.errorMessage : L.t(lang, 'statusError'));
      default:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final t = widget.task;
    final lang = widget.lang;
    final (stFg, stSoft) = c.statusPair(t.status);
    final showSecondary = _hovered || widget.selected;
    final showBar = t.status != 'error' && t.status != 'pending';
    final lowPeers = t.status == 'downloading' && t.peers <= 1;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.panel,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: widget.selected
                  ? c.accent
                  : (_hovered ? c.accent.withValues(alpha: 0.35) : c.line),
            ),
            boxShadow: widget.selected
                ? [BoxShadow(color: c.accentSoft, blurRadius: 0, spreadRadius: 2.5)]
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(widget.isMobile ? 12 : 14, 11, widget.isMobile ? 12 : 14, showBar ? 10 : 12),
                child: Row(
                  children: [
                    Container(
                      width: widget.isMobile ? 36 : 40,
                      height: widget.isMobile ? 36 : 40,
                      decoration: BoxDecoration(
                        color: stSoft,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(_leadingIcon(t), size: 20, color: stFg),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(color: stFg, shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                statusLabel(lang, t.status),
                                style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600, color: stFg),
                              ),
                              if (lowPeers) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(color: c.warnSoft, borderRadius: BorderRadius.circular(12)),
                                  child: Text(
                                    L.t(lang, 'lowPeersChip'),
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.warn),
                                  ),
                                ),
                              ],
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _subtitle(t, lang),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12.2, color: c.muted),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    _buildRightStat(c, t, lang),
                    if (!widget.isMobile) ...[
                      const SizedBox(width: 8),
                      _buildRowActions(c, t, lang, showSecondary),
                    ] else if (t.isPending) ...[
                      const SizedBox(width: 6),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.accent,
                          foregroundColor: Colors.white,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: widget.onOpenDetail,
                        child: Text(L.t(lang, 'selectFiles'), style: const TextStyle(fontSize: 12)),
                      ),
                    ] else if (t.isError) ...[
                      const SizedBox(width: 6),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: widget.onRetry,
                        child: Text(L.t(lang, 'retry'), style: const TextStyle(fontSize: 12)),
                      ),
                    ],
                  ],
                ),
              ),
              if (showBar)
                LinearProgressIndicator(
                  value: t.status == 'parsing' ? null : t.progress.clamp(0.0, 1.0),
                  minHeight: 3,
                  color: stFg,
                  backgroundColor: stFg.withValues(alpha: 0.12),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRightStat(AppColors c, TaskItem t, String lang) {
    final partial = t.selectedSize > 0 && t.selectedSize < t.totalSize;
    final total = partial ? t.selectedSize : t.totalSize;
    switch (t.status) {
      case 'downloading':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              formatSpeed(t.downloadRate),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: c.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              t.etaSeconds != null ? formatEta(t.etaSeconds!) : '${(t.progress * 100).toStringAsFixed(0)}%',
              style: TextStyle(
                fontSize: 11.8,
                color: c.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        );
      case 'seeding':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '↑ ${formatSpeed(t.uploadRate)}',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: c.seed,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text('${t.peers} ${L.t(lang, 'peers')}', style: TextStyle(fontSize: 11.8, color: c.muted)),
          ],
        );
      case 'paused':
        return Text(
          '${(t.progress * 100).clamp(0, 100).toStringAsFixed(1)}%',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: c.muted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
      case 'done':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('100%', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c.ok)),
            Text(formatBytes(total), style: TextStyle(fontSize: 11.8, color: c.muted)),
          ],
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildRowActions(AppColors c, TaskItem t, String lang, bool showSecondary) {
    Widget iconBtn(IconData ic, String tip, VoidCallback onPressed, {bool danger = false}) {
      return AnimatedOpacity(
        opacity: showSecondary ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 120),
        child: IgnorePointer(
          ignoring: !showSecondary,
          child: IconButton(
            tooltip: tip,
            icon: Icon(ic, size: 18, color: danger ? c.err : c.muted),
            visualDensity: VisualDensity.compact,
            onPressed: onPressed,
          ),
        ),
      );
    }

    switch (t.status) {
      case 'pending':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: c.accent,
                foregroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: widget.onOpenDetail,
              icon: const Icon(Icons.checklist_rounded, size: 15),
              label: Text(L.t(lang, 'selectFiles'), style: const TextStyle(fontSize: 12.5)),
            ),
            iconBtn(Icons.delete_outline_rounded, L.t(lang, 'remove'), widget.onDelete, danger: true),
          ],
        );
      case 'error':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: widget.onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: Text(L.t(lang, 'retry'), style: const TextStyle(fontSize: 12.5)),
            ),
            iconBtn(Icons.delete_outline_rounded, L.t(lang, 'remove'), widget.onDelete, danger: true),
          ],
        );
      case 'downloading':
      case 'parsing':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconBtn(Icons.pause_rounded, L.t(lang, 'pause'), widget.onPause),
            iconBtn(Icons.folder_open_rounded, L.t(lang, 'openFolder'), widget.onOpenFolder),
            iconBtn(Icons.delete_outline_rounded, L.t(lang, 'remove'), widget.onDelete, danger: true),
          ],
        );
      case 'paused':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconBtn(Icons.play_arrow_rounded, L.t(lang, 'resume'), widget.onResume),
            iconBtn(Icons.folder_open_rounded, L.t(lang, 'openFolder'), widget.onOpenFolder),
            iconBtn(Icons.delete_outline_rounded, L.t(lang, 'remove'), widget.onDelete, danger: true),
          ],
        );
      case 'seeding':
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconBtn(Icons.stop_rounded, L.t(lang, 'stopSeeding'), widget.onPause),
            iconBtn(Icons.folder_open_rounded, L.t(lang, 'openFolder'), widget.onOpenFolder),
            iconBtn(Icons.delete_outline_rounded, L.t(lang, 'remove'), widget.onDelete, danger: true),
          ],
        );
      default:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconBtn(Icons.folder_open_rounded, L.t(lang, 'openFolder'), widget.onOpenFolder),
            iconBtn(Icons.delete_outline_rounded, L.t(lang, 'remove'), widget.onDelete, danger: true),
          ],
        );
    }
  }
}

class _FatalView extends StatelessWidget {
  const _FatalView({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 56, color: c.err),
            const SizedBox(height: 12),
            Text('Core initialization failed', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.text)),
            const SizedBox(height: 8),
            SelectableText(
              state.fatalError ?? '',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: c.muted),
            ),
          ],
        ),
      ),
    );
  }
}

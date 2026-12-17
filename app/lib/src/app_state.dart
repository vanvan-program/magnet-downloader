import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core_api.dart';
import 'models.dart';
import 'ui/util.dart';

/// UI-facing application state. Polls the shared core for task progress and
/// forwards user actions (add / confirm / pause / resume / retry / remove / settings).
class AppState extends ChangeNotifier {
  AppState(this.api);

  final CoreApi api;

  List<TaskItem> tasks = [];
  AppConfig config = AppConfig.defaults();

  /// Recent 60-second global download speed samples (bytes/s) for the header sparkline.
  final List<int> globalDownloadHistory = [];

  /// Recent 60-second per-task speed samples (download rate, or upload rate while seeding).
  final Map<int, List<int>> taskSpeedHistory = {};

  /// Fires only when [config] actually changes so top-level widgets such as
  /// [MaterialApp] do not rebuild on every task-progress tick.
  final ValueNotifier<AppConfig> configNotifier = ValueNotifier<AppConfig>(AppConfig.defaults());

  bool ready = false;
  String? fatalError;
  String? clipboardCandidate;
  String coreVersion = '';
  String dataDir = '';

  /// Command-line arguments (Windows `magnet://` protocol launches arrive here).
  List<String> startupArgs = [];

  /// Android storage state: whether the app may write to the public Downloads
  /// folder, and the two candidate download directories.
  bool storageGranted = true;
  bool needsStoragePrompt = false;
  String publicDownloadDir = '';
  String appDownloadDir = '';

  /// Test hook: use this directory instead of the platform app-support dir and
  /// keep the core's default download folder (no user Downloads redirect).
  String? dataDirOverride;

  Timer? _timer;
  bool _tickBusy = false;
  int _tickCount = 0;
  bool _fgStarted = false;
  bool _shuttingDown = false;
  String _lastClipboard = '';
  String _lastTasksRaw = '';
  String _lastFgSummary = '';

  String get lang => config.language == 'en' ? 'en' : 'zh';
  bool get isAndroid => Platform.isAndroid;

  Future<void> bootstrap() async {
    try {
      if (dataDirOverride != null) {
        dataDir = dataDirOverride!;
      } else {
        final support = await getApplicationSupportDirectory();
        dataDir = support.path;
      }
      final initEnv = Envelope.parse(await api.init(dataDir));
      if (!initEnv.ok) {
        fatalError = initEnv.message ?? 'core init failed';
        ready = true;
        notifyListeners();
        return;
      }
      final v = Envelope.parse(await api.version());
      if (v.ok && v.data is Map) {
        coreVersion = (v.data as Map)['version'] as String? ?? '';
      }
      await reloadConfig();
      if (Platform.isAndroid) {
        await _setupAndroidStorage();
      } else if (dataDirOverride == null) {
        await _adjustDefaultDownloadDir();
      }
      await reloadTasks();
      ready = true;
      // Windows protocol handler: the installer registers magnet:// to launch
      // us with the URI as an argument.
      for (final arg in startupArgs) {
        final lower = arg.toLowerCase();
        if (lower.contains('magnet:?')) {
          clipboardCandidate = arg;
          break;
        }
        // Windows file association: `YukiDL.exe "C:\path\file.torrent"`.
        if (lower.endsWith('.torrent')) {
          try {
            final f = File(arg);
            if (f.existsSync()) {
              await addTorrentPath(f.path);
            }
          } catch (_) {
            // A bad/unreadable file must not push the app into the fatal screen.
          }
        }
      }
      notifyListeners();
      // Check clipboard once on launch instead of polling on a timer (which
      // triggers repeated Android 12+ clipboard access toasts).
      unawaited(checkClipboardOnResume());
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    } catch (e) {
      fatalError = '$e';
      ready = true;
      notifyListeners();
    }
  }

  /// Gracefully shuts down the Go core so pending progress is flushed to disk.
  Future<void> shutdown() async {
    if (_shuttingDown) return;
    _shuttingDown = true;
    _timer?.cancel();
    _timer = null;
    try {
      await api.shutdown();
    } catch (_) {}
  }

  /// First run: the core defaults to `<dataDir>/downloads`; move it somewhere
  /// users can actually find (Downloads/YukiDL on Windows).
  Future<void> _adjustDefaultDownloadDir() async {
    if (config.downloadDir != p.join(dataDir, 'downloads')) return;
    String? preferred;
    if (Platform.isWindows) {
      final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        preferred = p.join(home, 'Downloads', 'YukiDL');
      }
    }
    if (preferred != null && preferred.isNotEmpty) {
      await updateConfig({'downloadDir': preferred});
    }
  }

  /// Android: prefer the public `Download/YukiDL` folder (visible in every file
  /// manager). It requires "all files access" on Android 11+; until that is
  /// granted we fall back to the app-specific external folder so downloads
  /// still work, and ask the user to grant access.
  Future<void> _setupAndroidStorage() async {
    final info = await api.storageInfo();
    if (info == null) return;
    publicDownloadDir = info['publicDir'] as String? ?? '';
    appDownloadDir = info['appDir'] as String? ?? '';
    if (appDownloadDir.isEmpty) {
      try {
        appDownloadDir = (await getExternalStorageDirectory())?.path ?? '';
      } catch (_) {}
    }
    storageGranted = info['granted'] == true;
    final coreDefault = p.join(dataDir, 'downloads');
    final current = config.downloadDir;
    final isDefaultish = current == coreDefault ||
        current == appDownloadDir ||
        (publicDownloadDir.isNotEmpty && current == publicDownloadDir);
    if (storageGranted) {
      if (isDefaultish && publicDownloadDir.isNotEmpty && current != publicDownloadDir) {
        await updateConfig({'downloadDir': publicDownloadDir});
      }
    } else {
      if (appDownloadDir.isNotEmpty &&
          (current == coreDefault || (publicDownloadDir.isNotEmpty && current == publicDownloadDir))) {
        await updateConfig({'downloadDir': appDownloadDir});
      }
      needsStoragePrompt = true;
    }
  }

  /// Re-reads Android storage permission state. Called when returning from the
  /// system settings screen or periodically while permission is not yet granted.
  Future<void> refreshAndroidStorage() async {
    if (!isAndroid || !ready) return;
    final info = await api.storageInfo();
    if (info == null) return;
    final granted = info['granted'] == true;
    publicDownloadDir = info['publicDir'] as String? ?? publicDownloadDir;
    appDownloadDir = info['appDir'] as String? ?? appDownloadDir;
    if (granted && !storageGranted) {
      storageGranted = true;
      needsStoragePrompt = false;
      if (publicDownloadDir.isNotEmpty) {
        await updateConfig({'downloadDir': publicDownloadDir});
      } else {
        notifyListeners();
      }
    } else if (!granted && storageGranted) {
      storageGranted = false;
      notifyListeners();
    }
  }

  /// Opens the system screen where the user grants "all files access".
  Future<void> requestStorageAccess() async {
    needsStoragePrompt = false;
    notifyListeners();
    await api.requestStorageAccess();
  }

  void dismissStoragePrompt() {
    needsStoragePrompt = false;
    notifyListeners();
  }

  Future<void> dismissVpnTip() async {
    if (config.hideVpnTip) return;
    await updateConfig({'hideVpnTip': true});
  }

  Future<bool> openFolder(String path) => api.openFolder(path);

  Future<void> reloadConfig() async {
    final env = Envelope.parse(await api.getConfig());
    if (env.ok && env.data is Map<String, dynamic>) {
      config = AppConfig.fromJson(env.data as Map<String, dynamic>);
      configNotifier.value = config;
    }
  }

  /// Fetches the latest task snapshot from the core. Returns true if the
  /// serialized payload changed since the last fetch.
  Future<bool> reloadTasks() async {
    final raw = await api.listTasks();
    if (raw == _lastTasksRaw) return false;
    final env = Envelope.parse(raw);
    if (env.ok && env.data is List) {
      final list = <TaskItem>[];
      for (final item in env.data as List) {
        if (item is Map<String, dynamic>) list.add(TaskItem.fromJson(item));
      }
      _lastTasksRaw = raw;
      tasks = list;
      return true;
    }
    return false;
  }

  Future<void> _tick() async {
    if (_tickBusy || _shuttingDown || !ready || fatalError != null) return;
    _tickBusy = true;
    try {
      _tickCount++;
      var changed = false;

      final events = Envelope.parse(await api.pollEvents());
      final hasEvents = events.ok && events.data is List && (events.data as List).isNotEmpty;
      final hasActive = tasks.any((t) => t.isActive);

      // Poll every second while tasks are active or when core emitted an event;
      // back off to every 5 seconds when completely idle.
      if (hasActive || hasEvents || _tickCount % 5 == 0) {
        if (await reloadTasks()) {
          changed = true;
        }
      }

      if (_recordSpeedSamples()) {
        changed = true;
      }

      if (isAndroid) {
        if (!storageGranted && _tickCount % 4 == 0) {
          await refreshAndroidStorage();
        }
        final shared = await api.consumeSharedText();
        if (shared != null && shared.trim().isNotEmpty) {
          clipboardCandidate = shared;
          changed = true;
        }
      }

      await _syncForeground();
      if (changed) {
        notifyListeners();
      }
    } catch (_) {
      // Keep polling; transient bridge errors should not kill the UI.
    } finally {
      _tickBusy = false;
    }
  }

  /// Checks clipboard once when the app comes to the foreground (or launches).
  /// Avoids timer-based clipboard polling that triggers Android 12+ privacy toasts.
  Future<void> checkClipboardOnResume() async {
    if (!ready || fatalError != null || !config.clipboardWatch) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      if (text.isEmpty || text == _lastClipboard) return;
      _lastClipboard = text;
      if (text.toLowerCase().contains('magnet:?')) {
        clipboardCandidate = text;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _syncForeground() async {
    if (!isAndroid) return;
    final activeTasks = tasks.where((t) => t.isActive).toList();
    final active = activeTasks.isNotEmpty;
    if (active && !_fgStarted) {
      _fgStarted = true;
      _lastFgSummary = '';
      await api.startForeground();
    } else if (!active && _fgStarted) {
      _fgStarted = false;
      _lastFgSummary = '';
      await api.stopForeground();
      return;
    }
    if (active && _fgStarted) {
      var totalDown = 0;
      var totalUp = 0;
      for (final t in activeTasks) {
        totalDown += t.downloadRate;
        totalUp += t.uploadRate;
      }
      final title = lang == 'en'
          ? 'YukiDL · ${activeTasks.length} active'
          : 'YukiDL · ${activeTasks.length} 个任务进行中';
      final text = totalDown > 0 || totalUp > 0
          ? '↓ ${formatSpeed(totalDown)}  ↑ ${formatSpeed(totalUp)}'
          : (lang == 'en' ? 'Running in background' : '后台运行中');
      final summary = '$title|$text';
      if (summary != _lastFgSummary) {
        _lastFgSummary = summary;
        await api.updateForegroundNotification(title, text);
      }
    }
  }

  String? takeClipboardCandidate() {
    final c = clipboardCandidate;
    clipboardCandidate = null;
    return c;
  }

  /// True when the magnet link contained in [text] already has a task. Used to
  /// stop clipboard/share intents from re-opening the add dialog for a link
  /// that was already added (e.g. after an Android activity recreation).
  Future<bool> hasTaskForText(String text) async {
    if (tasks.isEmpty) return false;
    try {
      var env = Envelope.parse(await api.extractMagnet(text));
      if (!env.ok) env = Envelope.parse(await api.parseMagnet(text));
      if (!env.ok || env.data is! Map) return false;
      final hash = ((env.data as Map)['infoHash'] as String? ?? '').toLowerCase();
      if (hash.isEmpty) return false;
      return tasks.any((t) => t.infoHash.toLowerCase() == hash);
    } catch (_) {
      return false;
    }
  }

  Future<Envelope> addMagnet(String raw) async {
    final env = Envelope.parse(await api.addMagnet(raw.trim(), config.downloadDir));
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
    return env;
  }

  /// Adds a task from raw .torrent bytes (used by tests or in-memory sources).
  Future<Envelope> addTorrentFile(Uint8List bytes) async {
    final env = Envelope.parse(await api.addTorrentFile(base64Encode(bytes), config.downloadDir));
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
    return env;
  }

  /// Adds a task by letting the Go core read a `.torrent` file directly from
  /// [filePath], avoiding base64 inflation and Android Binder 1MB limits.
  Future<Envelope> addTorrentPath(String filePath) async {
    final env = Envelope.parse(await api.addTorrentPath(filePath, config.downloadDir));
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
    return env;
  }

  Future<Envelope> confirmTask(int id, List<int> selected) async {
    final env = Envelope.parse(await api.confirmTask(id, jsonEncode(selected)));
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
    return env;
  }

  /// Changes the selected files of an existing task. Works while downloading,
  /// paused, seeding, or after completion (finished tasks are re-opened so
  /// additional files can be fetched).
  Future<Envelope> updateSelection(int id, List<int> selected) async {
    final env = Envelope.parse(await api.updateSelection(id, jsonEncode(selected)));
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
    return env;
  }

  bool _recordSpeedSamples() {
    var totalDown = 0;
    final activeIds = <int>{};
    var hasActive = false;
    for (final t in tasks) {
      activeIds.add(t.id);
      if (t.isActive) hasActive = true;
      totalDown += t.downloadRate;
      final hist = taskSpeedHistory.putIfAbsent(t.id, () => <int>[]);
      if (t.isActive || hist.isNotEmpty) {
        hist.add(t.status == 'seeding' ? t.uploadRate : t.downloadRate);
        if (hist.length > 60) hist.removeAt(0);
      }
    }
    taskSpeedHistory.removeWhere((id, _) => !activeIds.contains(id));
    if (hasActive || globalDownloadHistory.isNotEmpty) {
      globalDownloadHistory.add(totalDown);
      if (globalDownloadHistory.length > 60) globalDownloadHistory.removeAt(0);
    }
    return hasActive;
  }

  int get totalDownloadRate {
    var total = 0;
    for (final t in tasks) {
      total += t.downloadRate;
    }
    return total;
  }

  int get totalUploadRate {
    var total = 0;
    for (final t in tasks) {
      if (t.status == 'seeding' || t.status == 'downloading') {
        total += t.uploadRate;
      }
    }
    return total;
  }

  Future<void> pauseAllActive() async {
    final targets = tasks.where((t) => t.status == 'downloading' || t.status == 'parsing' || t.status == 'seeding').toList();
    if (targets.isEmpty) return;
    for (final t in targets) {
      await api.pauseTask(t.id);
    }
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
  }

  Future<void> resumeAllPaused() async {
    final targets = tasks.where((t) => t.status == 'paused').toList();
    if (targets.isEmpty) return;
    for (final t in targets) {
      await api.resumeTask(t.id);
    }
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
  }

  Future<void> pauseTask(int id) async {
    await api.pauseTask(id);
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
  }

  Future<void> resumeTask(int id) async {
    await api.resumeTask(id);
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
  }

  Future<void> removeTask(int id, bool deleteFiles) async {
    await api.removeTask(id, deleteFiles);
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
  }

  /// Restarts a failed or stuck-parsing task in place, preserving its ID and save path.
  Future<Envelope> retryTask(TaskItem task) async {
    final env = Envelope.parse(await api.retryTask(task.id));
    await reloadTasks();
    await _syncForeground();
    notifyListeners();
    return env;
  }

  Future<Envelope> updateConfig(Map<String, dynamic> patch) async {
    final env = Envelope.parse(await api.updateConfig(jsonEncode(patch)));
    if (env.ok) await reloadConfig();
    notifyListeners();
    return env;
  }

  @override
  void dispose() {
    _timer?.cancel();
    configNotifier.dispose();
    api.dispose();
    super.dispose();
  }
}

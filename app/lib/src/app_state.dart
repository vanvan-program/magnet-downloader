import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core_api.dart';
import 'models.dart';

/// UI-facing application state. Polls the shared core for task progress and
/// forwards user actions (add / confirm / pause / resume / remove / settings).
class AppState extends ChangeNotifier {
  AppState(this.api);

  final CoreApi api;

  List<TaskItem> tasks = [];
  AppConfig config = AppConfig.defaults();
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
  String _lastClipboard = '';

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
              await addTorrentFile(f.readAsBytesSync());
            }
          } catch (_) {
            // A bad/unreadable file must not push the app into the fatal screen.
          }
        }
      }
      notifyListeners();
      _timer = Timer.periodic(const Duration(milliseconds: 700), (_) => _tick());
    } catch (e) {
      fatalError = '$e';
      ready = true;
      notifyListeners();
    }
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
      if (appDownloadDir.isNotEmpty && (current == coreDefault || (publicDownloadDir.isNotEmpty && current == publicDownloadDir))) {
        await updateConfig({'downloadDir': appDownloadDir});
      }
      needsStoragePrompt = true;
    }
  }

  /// Re-reads Android storage permission state. Called periodically while a
  /// grant is pending (the user returns from the system settings screen).
  Future<void> refreshAndroidStorage() async {
    if (!isAndroid) return;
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

  Future<bool> openFolder(String path) => api.openFolder(path);

  Future<void> reloadConfig() async {
    final env = Envelope.parse(await api.getConfig());
    if (env.ok && env.data is Map<String, dynamic>) {
      config = AppConfig.fromJson(env.data as Map<String, dynamic>);
    }
  }

  Future<void> reloadTasks() async {
    final env = Envelope.parse(await api.listTasks());
    if (env.ok && env.data is List) {
      final list = <TaskItem>[];
      for (final item in env.data as List) {
        if (item is Map<String, dynamic>) list.add(TaskItem.fromJson(item));
      }
      tasks = list;
    }
  }

  Future<void> _tick() async {
    if (_tickBusy || !ready || fatalError != null) return;
    _tickBusy = true;
    try {
      await reloadTasks();
      final events = Envelope.parse(await api.pollEvents());
      if (events.ok && events.data is List && (events.data as List).isNotEmpty) {
        await reloadTasks();
      }
      _tickCount++;
      if (_tickCount % 3 == 0) await _checkClipboard();
      if (isAndroid && _tickCount % 4 == 0) await refreshAndroidStorage();
      if (isAndroid) {
        final shared = await api.consumeSharedText();
        if (shared != null && shared.trim().isNotEmpty) {
          clipboardCandidate = shared;
        }
      }
      await _syncForeground();
      notifyListeners();
    } catch (_) {
      // Keep polling; transient bridge errors should not kill the UI.
    } finally {
      _tickBusy = false;
    }
  }

  Future<void> _checkClipboard() async {
    if (!config.clipboardWatch) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      if (text.isEmpty || text == _lastClipboard) return;
      _lastClipboard = text;
      if (text.toLowerCase().contains('magnet:?')) {
        clipboardCandidate = text;
      }
    } catch (_) {}
  }

  Future<void> _syncForeground() async {
    if (!isAndroid) return;
    final active = tasks.any((t) => t.isActive);
    if (active && !_fgStarted) {
      _fgStarted = true;
      await api.startForeground();
    } else if (!active && _fgStarted) {
      _fgStarted = false;
      await api.stopForeground();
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

  /// Adds a task from raw .torrent bytes (file picker or file association).
  Future<Envelope> addTorrentFile(Uint8List bytes) async {
    final env = Envelope.parse(await api.addTorrentFile(base64Encode(bytes), config.downloadDir));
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

  Future<Envelope> retryTask(TaskItem task) async {
    await api.removeTask(task.id, false);
    return addMagnet(task.magnet);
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
    super.dispose();
  }
}

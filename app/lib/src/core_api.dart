import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// JSON-envelope API exposed by the shared Go core.
/// Windows talks to `mdcore.dll` via dart:ffi on a dedicated background worker
/// isolate so blocking Go/SQLite/disk calls never stall the Flutter UI thread.
/// Android talks to the Kotlin bridge (which forwards to the gomobile AAR) over
/// a MethodChannel.
abstract class CoreApi {
  factory CoreApi.create() {
    if (Platform.isWindows) return FfiCoreApi();
    return ChannelCoreApi();
  }

  Future<String> version();
  Future<String> init(String dataDir);
  Future<String> shutdown();
  Future<String> parseMagnet(String raw);
  Future<String> extractMagnet(String text);
  Future<String> addMagnet(String raw, String savePath);
  Future<String> addTorrentFile(String base64Data, String savePath);
  Future<String> addTorrentPath(String filePath, String savePath);
  Future<String> confirmTask(int id, String selectedJson);
  Future<String> updateSelection(int id, String selectedJson);
  Future<String> pauseTask(int id);
  Future<String> resumeTask(int id);
  Future<String> retryTask(int id);
  Future<String> removeTask(int id, bool deleteFiles);
  Future<String> listTasks();
  Future<String> pollEvents();
  Future<String> getConfig();
  Future<String> updateConfig(String patchJson);
  Future<String> defaultDownloadDir();

  /// Releases any background isolate / transport resources.
  void dispose();

  /// Android foreground service controls (no-ops on Windows).
  Future<void> startForeground();
  Future<void> stopForeground();
  Future<void> updateForegroundNotification(String title, String text);

  /// Returns text shared into the app (magnet link), then clears it.
  Future<String?> consumeSharedText();

  /// Android storage helpers. `storageInfo` returns null on platforms without
  /// a public-downloads concept (Windows).
  Future<Map<String, dynamic>?> storageInfo();
  Future<void> requestStorageAccess();

  /// Opens [path] in the system file manager. Returns true on success.
  Future<bool> openFolder(String path);
}

// ---------------------------------------------------------------------------
// Windows: dart:ffi -> mdcore.dll (offloaded to a dedicated worker isolate)
// ---------------------------------------------------------------------------

typedef _Native0 = Pointer<Utf8> Function();
typedef _Dart0 = Pointer<Utf8> Function();
typedef _Native1 = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _Dart1 = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _Native2 = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _Dart2 = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _NativeConfirm = Pointer<Utf8> Function(Int64, Pointer<Utf8>);
typedef _DartConfirm = Pointer<Utf8> Function(int, Pointer<Utf8>);
typedef _NativeId = Pointer<Utf8> Function(Int64);
typedef _DartId = Pointer<Utf8> Function(int);
typedef _NativeRemove = Pointer<Utf8> Function(Int64, Int32);
typedef _DartRemove = Pointer<Utf8> Function(int, int);
typedef _NativeFree = Void Function(Pointer<Utf8>);
typedef _DartFree = void Function(Pointer<Utf8>);

class _NativeCoreBindings {
  _NativeCoreBindings(String dllPath) {
    final lib = DynamicLibrary.open(dllPath);
    version = lib.lookupFunction<_Native0, _Dart0>('MDVersion');
    init = lib.lookupFunction<_Native1, _Dart1>('MDInit');
    shutdown = lib.lookupFunction<_Native0, _Dart0>('MDShutdown');
    parseMagnet = lib.lookupFunction<_Native1, _Dart1>('MDParseMagnet');
    extractMagnet = lib.lookupFunction<_Native1, _Dart1>('MDExtractMagnet');
    addMagnet = lib.lookupFunction<_Native2, _Dart2>('MDAddMagnet');
    addTorrentFile = lib.lookupFunction<_Native2, _Dart2>('MDAddTorrentFile');
    addTorrentPath = lib.lookupFunction<_Native2, _Dart2>('MDAddTorrentPath');
    confirmTask = lib.lookupFunction<_NativeConfirm, _DartConfirm>('MDConfirmTask');
    updateSelection = lib.lookupFunction<_NativeConfirm, _DartConfirm>('MDUpdateSelection');
    pauseTask = lib.lookupFunction<_NativeId, _DartId>('MDPauseTask');
    resumeTask = lib.lookupFunction<_NativeId, _DartId>('MDResumeTask');
    retryTask = lib.lookupFunction<_NativeId, _DartId>('MDRetryTask');
    removeTask = lib.lookupFunction<_NativeRemove, _DartRemove>('MDRemoveTask');
    listTasks = lib.lookupFunction<_Native0, _Dart0>('MDListTasks');
    pollEvents = lib.lookupFunction<_Native0, _Dart0>('MDPollEvents');
    getConfig = lib.lookupFunction<_Native0, _Dart0>('MDGetConfig');
    updateConfig = lib.lookupFunction<_Native1, _Dart1>('MDUpdateConfig');
    defaultDownloadDir = lib.lookupFunction<_Native0, _Dart0>('MDDefaultDownloadDir');
    free = lib.lookupFunction<_NativeFree, _DartFree>('MDFree');
  }

  late final _Dart0 version;
  late final _Dart1 init;
  late final _Dart0 shutdown;
  late final _Dart1 parseMagnet;
  late final _Dart1 extractMagnet;
  late final _Dart2 addMagnet;
  late final _Dart2 addTorrentFile;
  late final _Dart2 addTorrentPath;
  late final _DartConfirm confirmTask;
  late final _DartConfirm updateSelection;
  late final _DartId pauseTask;
  late final _DartId resumeTask;
  late final _DartId retryTask;
  late final _DartRemove removeTask;
  late final _Dart0 listTasks;
  late final _Dart0 pollEvents;
  late final _Dart0 getConfig;
  late final _Dart1 updateConfig;
  late final _Dart0 defaultDownloadDir;
  late final _DartFree free;

  String _take(Pointer<Utf8> ptr) {
    if (ptr == nullptr) {
      return '{"ok":false,"error":{"code":"NULL_RESPONSE","message":"core returned null"}}';
    }
    try {
      return ptr.toDartString();
    } finally {
      free(ptr);
    }
  }

  String _call1(_Dart1 fn, String a) {
    final pA = a.toNativeUtf8();
    try {
      return _take(fn(pA));
    } finally {
      calloc.free(pA);
    }
  }

  String _call2(_Dart2 fn, String a, String b) {
    final pA = a.toNativeUtf8();
    final pB = b.toNativeUtf8();
    try {
      return _take(fn(pA, pB));
    } finally {
      calloc.free(pA);
      calloc.free(pB);
    }
  }

  String _callIdStr(_DartConfirm fn, int id, String s) {
    final pS = s.toNativeUtf8();
    try {
      return _take(fn(id, pS));
    } finally {
      calloc.free(pS);
    }
  }

  String dispatch(String method, List<Object?> args) {
    switch (method) {
      case 'version':
        return _take(version());
      case 'init':
        return _call1(init, args[0] as String);
      case 'shutdown':
        return _take(shutdown());
      case 'parseMagnet':
        return _call1(parseMagnet, args[0] as String);
      case 'extractMagnet':
        return _call1(extractMagnet, args[0] as String);
      case 'addMagnet':
        return _call2(addMagnet, args[0] as String, args[1] as String);
      case 'addTorrentFile':
        return _call2(addTorrentFile, args[0] as String, args[1] as String);
      case 'addTorrentPath':
        return _call2(addTorrentPath, args[0] as String, args[1] as String);
      case 'confirmTask':
        return _callIdStr(confirmTask, args[0] as int, args[1] as String);
      case 'updateSelection':
        return _callIdStr(updateSelection, args[0] as int, args[1] as String);
      case 'pauseTask':
        return _take(pauseTask(args[0] as int));
      case 'resumeTask':
        return _take(resumeTask(args[0] as int));
      case 'retryTask':
        return _take(retryTask(args[0] as int));
      case 'removeTask':
        return _take(removeTask(args[0] as int, (args[1] as bool) ? 1 : 0));
      case 'listTasks':
        return _take(listTasks());
      case 'pollEvents':
        return _take(pollEvents());
      case 'getConfig':
        return _take(getConfig());
      case 'updateConfig':
        return _call1(updateConfig, args[0] as String);
      case 'defaultDownloadDir':
        return _take(defaultDownloadDir());
      default:
        return jsonEncode({
          'ok': false,
          'error': {'code': 'UNKNOWN_METHOD', 'message': method},
        });
    }
  }
}

void _ffiWorkerEntry(List<Object> initArgs) {
  final mainPort = initArgs[0] as SendPort;
  final dllPath = initArgs[1] as String;
  final receivePort = ReceivePort();
  _NativeCoreBindings bindings;
  try {
    bindings = _NativeCoreBindings(dllPath);
  } catch (e) {
    mainPort.send(['init_error', '$e']);
    receivePort.close();
    return;
  }
  mainPort.send(['ready', receivePort.sendPort]);
  receivePort.listen((message) {
    if (message == 'close') {
      receivePort.close();
      return;
    }
    if (message is List && message.length == 3) {
      final id = message[0] as int;
      final method = message[1] as String;
      final args = message[2] as List<Object?>;
      String res;
      try {
        res = bindings.dispatch(method, args);
      } catch (e) {
        res = jsonEncode({
          'ok': false,
          'error': {'code': 'FFI_ERROR', 'message': '$e'},
        });
      }
      mainPort.send([id, res]);
    }
  });
}

class FfiCoreApi implements CoreApi {
  FfiCoreApi() : _dllPath = _resolveLibraryPath();

  final String _dllPath;
  Isolate? _isolate;
  ReceivePort? _receivePort;
  SendPort? _workerPort;
  Future<SendPort>? _starting;
  final Map<int, Completer<String>> _pending = {};
  int _nextId = 1;
  bool _disposed = false;

  static String _resolveLibraryPath() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[
      p.join(exeDir, 'mdcore.dll'),
      p.join(Directory.current.path, 'mdcore.dll'),
      p.join(Directory.current.path, 'build', 'windows', 'mdcore.dll'),
      p.join(Directory.current.path, '..', 'build', 'windows', 'mdcore.dll'),
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        return path;
      }
    }
    throw StateError(
      'mdcore.dll not found. Build it with: go build -buildmode=c-shared -o build/windows/mdcore.dll ./cmd/windows-dll',
    );
  }

  Future<SendPort> _ensureWorker() {
    if (_workerPort != null) return Future.value(_workerPort!);
    if (_starting != null) return _starting!;
    final ready = Completer<SendPort>();
    _starting = ready.future;
    final rx = ReceivePort();
    _receivePort = rx;
    rx.listen((message) {
      if (message is List && message.length == 2) {
        if (message[0] == 'ready') {
          _workerPort = message[1] as SendPort;
          if (!ready.isCompleted) ready.complete(_workerPort!);
          return;
        }
        if (message[0] == 'init_error') {
          if (!ready.isCompleted) {
            ready.completeError(StateError('Failed to load mdcore.dll: ${message[1]}'));
          }
          return;
        }
        if (message[0] is int) {
          final id = message[0] as int;
          final c = _pending.remove(id);
          c?.complete(message[1] as String);
        }
      }
    });
    Isolate.spawn(_ffiWorkerEntry, [rx.sendPort, _dllPath]).then((iso) {
      _isolate = iso;
    }).catchError((Object err, StackTrace st) {
      if (!ready.isCompleted) ready.completeError(err, st);
    });
    return _starting!;
  }

  Future<String> _call(String method, [List<Object?> args = const []]) async {
    if (_disposed) {
      return jsonEncode({
        'ok': false,
        'error': {'code': 'DISPOSED', 'message': 'core API has been disposed'},
      });
    }
    final port = await _ensureWorker();
    final id = _nextId++;
    final c = Completer<String>();
    _pending[id] = c;
    port.send([id, method, args]);
    return c.future;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.complete(jsonEncode({
          'ok': false,
          'error': {'code': 'DISPOSED', 'message': 'core API disposed'},
        }));
      }
    }
    _pending.clear();
    _workerPort?.send('close');
    _receivePort?.close();
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _isolate = null;
    _receivePort = null;
    _workerPort = null;
  }

  @override
  Future<String> version() => _call('version');

  @override
  Future<String> init(String dataDir) => _call('init', [dataDir]);

  @override
  Future<String> shutdown() => _call('shutdown');

  @override
  Future<String> parseMagnet(String raw) => _call('parseMagnet', [raw]);

  @override
  Future<String> extractMagnet(String text) => _call('extractMagnet', [text]);

  @override
  Future<String> addMagnet(String raw, String savePath) => _call('addMagnet', [raw, savePath]);

  @override
  Future<String> addTorrentFile(String base64Data, String savePath) =>
      _call('addTorrentFile', [base64Data, savePath]);

  @override
  Future<String> addTorrentPath(String filePath, String savePath) =>
      _call('addTorrentPath', [filePath, savePath]);

  @override
  Future<String> confirmTask(int id, String selectedJson) => _call('confirmTask', [id, selectedJson]);

  @override
  Future<String> updateSelection(int id, String selectedJson) =>
      _call('updateSelection', [id, selectedJson]);

  @override
  Future<String> pauseTask(int id) => _call('pauseTask', [id]);

  @override
  Future<String> resumeTask(int id) => _call('resumeTask', [id]);

  @override
  Future<String> retryTask(int id) => _call('retryTask', [id]);

  @override
  Future<String> removeTask(int id, bool deleteFiles) => _call('removeTask', [id, deleteFiles]);

  @override
  Future<String> listTasks() => _call('listTasks');

  @override
  Future<String> pollEvents() => _call('pollEvents');

  @override
  Future<String> getConfig() => _call('getConfig');

  @override
  Future<String> updateConfig(String patchJson) => _call('updateConfig', [patchJson]);

  @override
  Future<String> defaultDownloadDir() => _call('defaultDownloadDir');

  @override
  Future<void> startForeground() async {}

  @override
  Future<void> stopForeground() async {}

  @override
  Future<void> updateForegroundNotification(String title, String text) async {}

  @override
  Future<String?> consumeSharedText() async => null;

  @override
  Future<Map<String, dynamic>?> storageInfo() async => null;

  @override
  Future<void> requestStorageAccess() async {}

  @override
  Future<bool> openFolder(String path) async {
    try {
      final dir = Directory(path);
      if (dir.existsSync()) {
        await Process.start('explorer.exe', [path]);
        return true;
      }
      // The folder is created on the first download: open the nearest
      // existing ancestor so the user still lands somewhere useful.
      var parent = Directory(p.dirname(path));
      while (!parent.existsSync()) {
        final next = Directory(p.dirname(parent.path));
        if (next.path == parent.path) break;
        parent = next;
      }
      if (parent.existsSync()) {
        await Process.start('explorer.exe', [parent.path]);
        return true;
      }
    } catch (_) {}
    return false;
  }
}

// ---------------------------------------------------------------------------
// Android: MethodChannel -> MainActivity -> gomobile AAR (mobile.Mobile)
// ---------------------------------------------------------------------------

class ChannelCoreApi implements CoreApi {
  static const MethodChannel _channel = MethodChannel('com.vanvanprogram.yukidl/core');

  Future<String> _call(String method, [List<Object?> args = const []]) async {
    try {
      final res = await _channel.invokeMethod<String>('call', {'method': method, 'args': args});
      return res ?? '{"ok":false,"error":{"code":"NULL_RESPONSE","message":"empty native response"}}';
    } on PlatformException catch (e) {
      return jsonEncode({
        'ok': false,
        'error': {'code': 'PLATFORM_ERROR', 'message': e.message ?? e.code},
      });
    } on MissingPluginException {
      return '{"ok":false,"error":{"code":"NO_BRIDGE","message":"native bridge is not available"}}';
    }
  }

  @override
  void dispose() {}

  @override
  Future<String> version() => _call('version');

  @override
  Future<String> init(String dataDir) => _call('init', [dataDir]);

  @override
  Future<String> shutdown() => _call('shutdown');

  @override
  Future<String> parseMagnet(String raw) => _call('parseMagnet', [raw]);

  @override
  Future<String> extractMagnet(String text) => _call('extractMagnet', [text]);

  @override
  Future<String> addMagnet(String raw, String savePath) => _call('addMagnet', [raw, savePath]);

  @override
  Future<String> addTorrentFile(String base64Data, String savePath) =>
      _call('addTorrentFile', [base64Data, savePath]);

  @override
  Future<String> addTorrentPath(String filePath, String savePath) =>
      _call('addTorrentPath', [filePath, savePath]);

  @override
  Future<String> confirmTask(int id, String selectedJson) => _call('confirmTask', [id, selectedJson]);

  @override
  Future<String> updateSelection(int id, String selectedJson) =>
      _call('updateSelection', [id, selectedJson]);

  @override
  Future<String> pauseTask(int id) => _call('pauseTask', [id]);

  @override
  Future<String> resumeTask(int id) => _call('resumeTask', [id]);

  @override
  Future<String> retryTask(int id) => _call('retryTask', [id]);

  @override
  Future<String> removeTask(int id, bool deleteFiles) => _call('removeTask', [id, deleteFiles]);

  @override
  Future<String> listTasks() => _call('listTasks');

  @override
  Future<String> pollEvents() => _call('pollEvents');

  @override
  Future<String> getConfig() => _call('getConfig');

  @override
  Future<String> updateConfig(String patchJson) => _call('updateConfig', [patchJson]);

  @override
  Future<String> defaultDownloadDir() => _call('defaultDownloadDir');

  @override
  Future<void> startForeground() async {
    try {
      await _channel.invokeMethod('startForeground');
    } catch (_) {}
  }

  @override
  Future<void> stopForeground() async {
    try {
      await _channel.invokeMethod('stopForeground');
    } catch (_) {}
  }

  @override
  Future<void> updateForegroundNotification(String title, String text) async {
    try {
      await _channel.invokeMethod('updateForegroundNotification', {'title': title, 'text': text});
    } catch (_) {}
  }

  @override
  Future<String?> consumeSharedText() async {
    try {
      return await _channel.invokeMethod<String>('consumeSharedText');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Map<String, dynamic>?> storageInfo() async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('storageInfo');
      if (res == null) return null;
      return res.map((k, v) => MapEntry('$k', v));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> requestStorageAccess() async {
    try {
      await _channel.invokeMethod('requestStorageAccess');
    } catch (_) {}
  }

  @override
  Future<bool> openFolder(String path) async {
    try {
      final res = await _channel.invokeMethod<bool>('openFolder', {'path': path});
      return res == true;
    } catch (_) {
      return false;
    }
  }
}

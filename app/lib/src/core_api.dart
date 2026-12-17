import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// JSON-envelope API exposed by the shared Go core.
/// Windows talks to `mdcore.dll` via dart:ffi, Android talks to the Kotlin
/// bridge (which forwards to the gomobile AAR) over a MethodChannel.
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
  Future<String> confirmTask(int id, String selectedJson);
  Future<String> updateSelection(int id, String selectedJson);
  Future<String> pauseTask(int id);
  Future<String> resumeTask(int id);
  Future<String> removeTask(int id, bool deleteFiles);
  Future<String> listTasks();
  Future<String> pollEvents();
  Future<String> getConfig();
  Future<String> updateConfig(String patchJson);
  Future<String> defaultDownloadDir();

  /// Android foreground service controls (no-ops on Windows).
  Future<void> startForeground();
  Future<void> stopForeground();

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
// Windows: dart:ffi -> mdcore.dll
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

class FfiCoreApi implements CoreApi {
  FfiCoreApi() {
    final lib = _openLibrary();
    _version = lib.lookupFunction<_Native0, _Dart0>('MDVersion');
    _init = lib.lookupFunction<_Native1, _Dart1>('MDInit');
    _shutdown = lib.lookupFunction<_Native0, _Dart0>('MDShutdown');
    _parseMagnet = lib.lookupFunction<_Native1, _Dart1>('MDParseMagnet');
    _extractMagnet = lib.lookupFunction<_Native1, _Dart1>('MDExtractMagnet');
    _addMagnet = lib.lookupFunction<_Native2, _Dart2>('MDAddMagnet');
    _addTorrentFile = lib.lookupFunction<_Native2, _Dart2>('MDAddTorrentFile');
    _confirmTask = lib.lookupFunction<_NativeConfirm, _DartConfirm>('MDConfirmTask');
    _updateSelection = lib.lookupFunction<_NativeConfirm, _DartConfirm>('MDUpdateSelection');
    _pauseTask = lib.lookupFunction<_NativeId, _DartId>('MDPauseTask');
    _resumeTask = lib.lookupFunction<_NativeId, _DartId>('MDResumeTask');
    _removeTask = lib.lookupFunction<_NativeRemove, _DartRemove>('MDRemoveTask');
    _listTasks = lib.lookupFunction<_Native0, _Dart0>('MDListTasks');
    _pollEvents = lib.lookupFunction<_Native0, _Dart0>('MDPollEvents');
    _getConfig = lib.lookupFunction<_Native0, _Dart0>('MDGetConfig');
    _updateConfig = lib.lookupFunction<_Native1, _Dart1>('MDUpdateConfig');
    _defaultDownloadDir = lib.lookupFunction<_Native0, _Dart0>('MDDefaultDownloadDir');
    _free = lib.lookupFunction<_NativeFree, _DartFree>('MDFree');
  }

  late final _Dart0 _version;
  late final _Dart1 _init;
  late final _Dart0 _shutdown;
  late final _Dart1 _parseMagnet;
  late final _Dart1 _extractMagnet;
  late final _Dart2 _addMagnet;
  late final _Dart2 _addTorrentFile;
  late final _DartConfirm _confirmTask;
  late final _DartConfirm _updateSelection;
  late final _DartId _pauseTask;
  late final _DartId _resumeTask;
  late final _DartRemove _removeTask;
  late final _Dart0 _listTasks;
  late final _Dart0 _pollEvents;
  late final _Dart0 _getConfig;
  late final _Dart1 _updateConfig;
  late final _Dart0 _defaultDownloadDir;
  late final _DartFree _free;

  static DynamicLibrary _openLibrary() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[
      p.join(exeDir, 'mdcore.dll'),
      p.join(Directory.current.path, 'mdcore.dll'),
      p.join(Directory.current.path, 'build', 'windows', 'mdcore.dll'),
      p.join(Directory.current.path, '..', 'build', 'windows', 'mdcore.dll'),
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        return DynamicLibrary.open(path);
      }
    }
    throw StateError('mdcore.dll not found. Build it with: go build -buildmode=c-shared -o build/windows/mdcore.dll ./cmd/windows-dll');
  }

  String _take(Pointer<Utf8> ptr) {
    if (ptr == nullptr) {
      return '{"ok":false,"error":{"code":"NULL_RESPONSE","message":"core returned null"}}';
    }
    try {
      return ptr.toDartString();
    } finally {
      _free(ptr);
    }
  }

  @override
  Future<String> version() async => _take(_version());

  @override
  Future<String> init(String dataDir) async {
    final a = dataDir.toNativeUtf8();
    try {
      return _take(_init(a));
    } finally {
      calloc.free(a);
    }
  }

  @override
  Future<String> shutdown() async => _take(_shutdown());

  @override
  Future<String> parseMagnet(String raw) async {
    final a = raw.toNativeUtf8();
    try {
      return _take(_parseMagnet(a));
    } finally {
      calloc.free(a);
    }
  }

  @override
  Future<String> extractMagnet(String text) async {
    final a = text.toNativeUtf8();
    try {
      return _take(_extractMagnet(a));
    } finally {
      calloc.free(a);
    }
  }

  @override
  Future<String> addMagnet(String raw, String savePath) async {
    final a = raw.toNativeUtf8();
    final b = savePath.toNativeUtf8();
    try {
      return _take(_addMagnet(a, b));
    } finally {
      calloc.free(a);
      calloc.free(b);
    }
  }

  @override
  Future<String> addTorrentFile(String base64Data, String savePath) async {
    final a = base64Data.toNativeUtf8();
    final b = savePath.toNativeUtf8();
    try {
      return _take(_addTorrentFile(a, b));
    } finally {
      calloc.free(a);
      calloc.free(b);
    }
  }

  @override
  Future<String> confirmTask(int id, String selectedJson) async {
    final a = selectedJson.toNativeUtf8();
    try {
      return _take(_confirmTask(id, a));
    } finally {
      calloc.free(a);
    }
  }

  @override
  Future<String> updateSelection(int id, String selectedJson) async {
    final a = selectedJson.toNativeUtf8();
    try {
      return _take(_updateSelection(id, a));
    } finally {
      calloc.free(a);
    }
  }

  @override
  Future<String> pauseTask(int id) async => _take(_pauseTask(id));

  @override
  Future<String> resumeTask(int id) async => _take(_resumeTask(id));

  @override
  Future<String> removeTask(int id, bool deleteFiles) async => _take(_removeTask(id, deleteFiles ? 1 : 0));

  @override
  Future<String> listTasks() async => _take(_listTasks());

  @override
  Future<String> pollEvents() async => _take(_pollEvents());

  @override
  Future<String> getConfig() async => _take(_getConfig());

  @override
  Future<String> updateConfig(String patchJson) async {
    final a = patchJson.toNativeUtf8();
    try {
      return _take(_updateConfig(a));
    } finally {
      calloc.free(a);
    }
  }

  @override
  Future<String> defaultDownloadDir() async => _take(_defaultDownloadDir());

  @override
  Future<void> startForeground() async {}

  @override
  Future<void> stopForeground() async {}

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
      final msg = (e.message ?? e.code).replaceAll('"', "'");
      return '{"ok":false,"error":{"code":"PLATFORM_ERROR","message":"$msg"}}';
    } on MissingPluginException {
      return '{"ok":false,"error":{"code":"NO_BRIDGE","message":"native bridge is not available"}}';
    }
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
  Future<String> addTorrentFile(String base64Data, String savePath) => _call('addTorrentFile', [base64Data, savePath]);

  @override
  Future<String> confirmTask(int id, String selectedJson) => _call('confirmTask', [id, selectedJson]);

  @override
  Future<String> updateSelection(int id, String selectedJson) => _call('updateSelection', [id, selectedJson]);

  @override
  Future<String> pauseTask(int id) => _call('pauseTask', [id]);

  @override
  Future<String> resumeTask(int id) => _call('resumeTask', [id]);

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

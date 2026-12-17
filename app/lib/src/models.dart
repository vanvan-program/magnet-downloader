import 'dart:convert';

/// Parsed JSON envelope returned by every core call.
class Envelope {
  Envelope({required this.ok, this.data, this.code, this.message});

  final bool ok;
  final dynamic data;
  final String? code;
  final String? message;

  static Envelope parse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final ok = decoded['ok'] == true;
        final err = decoded['error'];
        return Envelope(
          ok: ok,
          data: decoded['data'],
          code: err is Map ? err['code'] as String? : null,
          message: err is Map ? err['message'] as String? : null,
        );
      }
      return Envelope(ok: false, code: 'BAD_RESPONSE', message: 'unexpected response: $raw');
    } catch (e) {
      return Envelope(ok: false, code: 'BAD_RESPONSE', message: 'invalid JSON: $e');
    }
  }
}

class FileItem {
  FileItem({
    required this.index,
    required this.path,
    required this.size,
    required this.selected,
    required this.completed,
  });

  final int index;
  final String path;
  final int size;
  bool selected;
  int completed;

  factory FileItem.fromJson(Map<String, dynamic> json) => FileItem(
        index: (json['index'] as num?)?.toInt() ?? 0,
        path: json['path'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        selected: json['selected'] == true,
        completed: (json['completed'] as num?)?.toInt() ?? 0,
      );
}

class TaskItem {
  TaskItem({
    required this.id,
    required this.infoHash,
    required this.name,
    required this.magnet,
    required this.savePath,
    required this.status,
    required this.totalSize,
    required this.downloaded,
    required this.uploaded,
    required this.downloadRate,
    required this.uploadRate,
    required this.peers,
    required this.seeders,
    required this.progress,
    required this.addedAt,
    required this.completedAt,
    required this.errorCode,
    required this.errorMessage,
    required this.files,
    required this.selected,
  });

  final int id;
  final String infoHash;
  final String name;
  final String magnet;
  final String savePath;
  final String status;
  final int totalSize;
  final int downloaded;
  final int uploaded;
  final int downloadRate;
  final int uploadRate;
  final int peers;
  final int seeders;
  final double progress;
  final int addedAt;
  final int completedAt;
  final String errorCode;
  final String errorMessage;
  final List<FileItem> files;
  final List<int> selected;

  factory TaskItem.fromJson(Map<String, dynamic> json) {
    final files = <FileItem>[];
    final rawFiles = json['files'];
    if (rawFiles is List) {
      for (final f in rawFiles) {
        if (f is Map<String, dynamic>) files.add(FileItem.fromJson(f));
      }
    }
    final selected = <int>[];
    final rawSel = json['selected'];
    if (rawSel is List) {
      for (final s in rawSel) {
        if (s is num) selected.add(s.toInt());
      }
    }
    return TaskItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      infoHash: json['infoHash'] as String? ?? '',
      name: json['name'] as String? ?? '',
      magnet: json['magnet'] as String? ?? '',
      savePath: json['savePath'] as String? ?? '',
      status: json['status'] as String? ?? 'parsing',
      totalSize: (json['totalSize'] as num?)?.toInt() ?? 0,
      downloaded: (json['downloaded'] as num?)?.toInt() ?? 0,
      uploaded: (json['uploaded'] as num?)?.toInt() ?? 0,
      downloadRate: (json['downloadRate'] as num?)?.toInt() ?? 0,
      uploadRate: (json['uploadRate'] as num?)?.toInt() ?? 0,
      peers: (json['peers'] as num?)?.toInt() ?? 0,
      seeders: (json['seeders'] as num?)?.toInt() ?? 0,
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
      addedAt: (json['addedAt'] as num?)?.toInt() ?? 0,
      completedAt: (json['completedAt'] as num?)?.toInt() ?? 0,
      errorCode: json['errorCode'] as String? ?? '',
      errorMessage: json['errorMessage'] as String? ?? '',
      files: files,
      selected: selected,
    );
  }

  String get displayName => name.trim().isNotEmpty ? name.trim() : '${infoHash.substring(0, infoHash.length >= 8 ? 8 : infoHash.length)}…';

  bool get isActive => status == 'parsing' || status == 'downloading' || status == 'seeding';
  bool get isPaused => status == 'paused';
  bool get isPending => status == 'pending';
  bool get isError => status == 'error';
  bool get isDone => status == 'done';

  int get selectedSize {
    var total = 0;
    for (final f in files) {
      if (f.selected) total += f.size;
    }
    return total;
  }

  /// Bytes completed among the selected files only (used when the user picked
  /// a subset of the torrent, so the overall progress matches this number).
  int get selectedDone {
    var total = 0;
    for (final f in files) {
      if (f.selected) total += f.completed;
    }
    return total;
  }

  /// Estimated remaining seconds while downloading, or null when unknown.
  int? get etaSeconds {
    if (status != 'downloading' || downloadRate <= 0) return null;
    final partial = selectedSize > 0 && selectedSize < totalSize;
    final total = partial ? selectedSize : totalSize;
    final done = partial ? selectedDone : downloaded;
    final remaining = total - done;
    if (remaining <= 0) return 0;
    return (remaining / downloadRate).ceil();
  }
}

class AppConfig {
  AppConfig({
    required this.downloadDir,
    required this.downloadRateLimit,
    required this.uploadRateLimit,
    required this.seedRatioLimit,
    required this.seedTimeLimitMin,
    required this.enableDht,
    required this.enableUpnp,
    required this.proxyUrl,
    required this.metaTimeoutSec,
    required this.hideVpnTip,
    required this.trackers,
    required this.clipboardWatch,
    required this.theme,
    required this.language,
  });

  String downloadDir;
  int downloadRateLimit;
  int uploadRateLimit;
  double seedRatioLimit;
  int seedTimeLimitMin;
  bool enableDht;
  bool enableUpnp;
  String proxyUrl;
  int metaTimeoutSec;
  bool hideVpnTip;
  List<String> trackers;
  bool clipboardWatch;
  String theme;
  String language;

  factory AppConfig.defaults() => AppConfig(
        downloadDir: '',
        downloadRateLimit: 0,
        uploadRateLimit: 0,
        seedRatioLimit: 0,
        seedTimeLimitMin: 0,
        enableDht: true,
        enableUpnp: true,
        proxyUrl: '',
        metaTimeoutSec: 120,
        hideVpnTip: false,
        trackers: const [],
        clipboardWatch: true,
        theme: 'system',
        language: 'zh',
      );

  factory AppConfig.fromJson(Map<String, dynamic> json) {
    final trackers = <String>[];
    final raw = json['trackers'];
    if (raw is List) {
      for (final t in raw) {
        if (t is String) trackers.add(t);
      }
    }
    final rawTimeout = (json['metaTimeoutSec'] as num?)?.toInt() ?? 120;
    return AppConfig(
      downloadDir: json['downloadDir'] as String? ?? '',
      downloadRateLimit: (json['downloadRateLimit'] as num?)?.toInt() ?? 0,
      uploadRateLimit: (json['uploadRateLimit'] as num?)?.toInt() ?? 0,
      seedRatioLimit: (json['seedRatioLimit'] as num?)?.toDouble() ?? 0,
      seedTimeLimitMin: (json['seedTimeLimitMin'] as num?)?.toInt() ?? 0,
      enableDht: json['enableDht'] != false,
      enableUpnp: json['enableUpnp'] != false,
      proxyUrl: json['proxyUrl'] as String? ?? '',
      metaTimeoutSec: rawTimeout > 0 ? rawTimeout : 120,
      hideVpnTip: json['hideVpnTip'] == true,
      trackers: trackers,
      clipboardWatch: json['clipboardWatch'] != false,
      theme: json['theme'] as String? ?? 'system',
      language: json['language'] as String? ?? 'zh',
    );
  }
}

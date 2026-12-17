import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../l10n.dart';
import 'theme.dart';

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = unit == 0 ? 0 : (value >= 100 ? 0 : (value >= 10 ? 1 : 2));
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

String formatSpeed(int bytesPerSecond) => '${formatBytes(bytesPerSecond)}/s';

String formatEta(int seconds) {
  if (seconds <= 0) return '< 1s';
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  if (hours > 0) {
    return minutes > 0 ? '${hours}h ${minutes}m' : '${hours}h';
  }
  if (minutes > 0) {
    return secs > 0 ? '${minutes}m ${secs}s' : '${minutes}m';
  }
  return '${secs}s';
}

String formatClock(int seconds) {
  if (seconds < 0) seconds = 0;
  final m = seconds ~/ 60;
  final s = seconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

String formatTimestamp(int unixSec, String lang) {
  if (unixSec <= 0) return '—';
  final dt = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000).toLocal();
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  if (lang == 'en') {
    return '${dt.month}/${dt.day} $hh:$mm';
  }
  return '${dt.month}月${dt.day}日 $hh:$mm';
}

String statusLabel(String lang, String status) {
  switch (status) {
    case 'parsing':
      return L.t(lang, 'statusParsing');
    case 'pending':
      return L.t(lang, 'statusPending');
    case 'downloading':
      return L.t(lang, 'statusDownloading');
    case 'seeding':
      return L.t(lang, 'statusSeeding');
    case 'paused':
      return L.t(lang, 'statusPaused');
    case 'done':
      return L.t(lang, 'statusDone');
    case 'error':
      return L.t(lang, 'statusError');
    default:
      return status;
  }
}

Color statusColor(BuildContext context, String status) {
  return AppColors.of(context).statusPair(status).$1;
}

enum FileKind { video, subtitle, image, audio, archive, document }

FileKind detectFileKind(String path) {
  final dot = path.lastIndexOf('.');
  final ext = dot >= 0 ? path.substring(dot + 1).toLowerCase() : '';
  switch (ext) {
    case 'mkv':
    case 'mp4':
    case 'avi':
    case 'mov':
    case 'webm':
    case 'm4v':
    case 'ts':
      return FileKind.video;
    case 'srt':
    case 'ass':
    case 'ssa':
    case 'vtt':
    case 'sub':
      return FileKind.subtitle;
    case 'jpg':
    case 'jpeg':
    case 'png':
    case 'webp':
    case 'gif':
      return FileKind.image;
    case 'flac':
    case 'mp3':
    case 'wav':
    case 'ogg':
    case 'm4a':
      return FileKind.audio;
    case 'zip':
    case 'rar':
    case '7z':
    case 'iso':
    case 'img':
    case 'tar':
    case 'gz':
      return FileKind.archive;
    default:
      return FileKind.document;
  }
}

IconData fileKindIcon(FileKind kind) {
  switch (kind) {
    case FileKind.video:
      return Icons.movie_outlined;
    case FileKind.subtitle:
      return Icons.subtitles_outlined;
    case FileKind.image:
      return Icons.image_outlined;
    case FileKind.audio:
      return Icons.music_note_outlined;
    case FileKind.archive:
      return Icons.album_outlined;
    case FileKind.document:
      return Icons.description_outlined;
  }
}

Color fileKindColor(FileKind kind, AppColors c) {
  switch (kind) {
    case FileKind.video:
      return const Color(0xFFE0565B);
    case FileKind.subtitle:
      return const Color(0xFF0EA5A4);
    case FileKind.image:
      return const Color(0xFFD68A1A);
    case FileKind.audio:
      return const Color(0xFF8B5CF6);
    case FileKind.archive:
      return const Color(0xFF64748B);
    case FileKind.document:
      return c.accent;
  }
}

String fileKindLabel(String lang, FileKind kind) {
  switch (kind) {
    case FileKind.video:
      return L.t(lang, 'kindVideo');
    case FileKind.subtitle:
      return L.t(lang, 'kindSubtitle');
    case FileKind.image:
      return L.t(lang, 'kindImage');
    case FileKind.audio:
      return L.t(lang, 'kindAudio');
    case FileKind.archive:
      return L.t(lang, 'kindArchive');
    case FileKind.document:
      return L.t(lang, 'kindDoc');
  }
}

/// Instant client-side magnet link validator used by the top omni-bar.
class MagnetPreview {
  const MagnetPreview({
    this.empty = false,
    this.valid = false,
    this.errorCode,
    this.hash = '',
    this.displayName = '',
    this.trackerCount = 0,
    this.raw = '',
  });

  final bool empty;
  final bool valid;
  final String? errorCode;
  final String hash;
  final String displayName;
  final int trackerCount;
  final String raw;
}

final _magnetExtractRe = RegExp(r'''magnet:\?[^\s"'<>]+''', caseSensitive: false);
final _btmhRe = RegExp(r'xt=urn:btmh:', caseSensitive: false);
final _btihRe = RegExp(r'xt=urn:btih:([^&]+)', caseSensitive: false);
final _validHashRe = RegExp(r'^([0-9a-f]{40}|[a-z2-7]{32})$', caseSensitive: false);
final _dnRe = RegExp(r'[?&]dn=([^&]+)', caseSensitive: false);
final _trRe = RegExp(r'[?&]tr=', caseSensitive: false);

MagnetPreview parseMagnetPreview(String input) {
  final s = input.trim();
  if (s.isEmpty) return const MagnetPreview(empty: true);
  final match = _magnetExtractRe.firstMatch(s);
  if (match == null) return const MagnetPreview(errorCode: 'INVALID_SCHEME');
  final uri = match.group(0)!;
  final btih = _btihRe.firstMatch(uri);
  if (btih == null) {
    if (_btmhRe.hasMatch(uri)) {
      return const MagnetPreview(errorCode: 'UNSUPPORTED_HASH');
    }
    return const MagnetPreview(errorCode: 'MISSING_XT');
  }
  final hv = btih.group(1) ?? '';
  if (!_validHashRe.hasMatch(hv)) {
    return const MagnetPreview(errorCode: 'INVALID_HASH');
  }
  var name = '';
  final dn = _dnRe.firstMatch(uri)?.group(1);
  if (dn != null) {
    try {
      name = Uri.decodeQueryComponent(dn);
    } catch (_) {
      name = dn;
    }
  }
  final trCount = _trRe.allMatches(uri).length;
  return MagnetPreview(
    valid: true,
    hash: hv.toLowerCase(),
    displayName: name,
    trackerCount: trCount,
    raw: uri,
  );
}

/// Opens [path] in the system file manager. If no file manager accepts the
/// intent, shows a dialog with the path and a copy button instead of a dead end.
Future<void> openFolderOrShowDialog(BuildContext context, AppState state, String path) async {
  final ok = await state.openFolder(path);
  if (ok || !context.mounted) return;
  final lang = state.lang;
  final messenger = ScaffoldMessenger.of(context);
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(L.t(lang, 'openFolderTitle')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(L.t(lang, 'openFolderHint')),
            const SizedBox(height: 8),
            SelectableText(path, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: path));
            if (c.mounted) Navigator.of(c).pop();
            messenger.showSnackBar(SnackBar(content: Text(L.t(lang, 'pathCopied'))));
          },
          child: Text(L.t(lang, 'copyPath')),
        ),
        FilledButton(onPressed: () => Navigator.of(c).pop(), child: Text(L.t(lang, 'close'))),
      ],
    ),
  );
}

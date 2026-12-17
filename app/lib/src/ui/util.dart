import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../l10n.dart';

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
  final scheme = Theme.of(context).colorScheme;
  switch (status) {
    case 'downloading':
      return scheme.primary;
    case 'seeding':
      return scheme.tertiary;
    case 'pending':
      return Colors.amber.shade700;
    case 'done':
      return Colors.green.shade600;
    case 'error':
      return scheme.error;
    default:
      return scheme.outline;
  }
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

import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../l10n.dart';
import '../models.dart';

const XTypeGroup _torrentTypeGroup = XTypeGroup(
  label: 'BitTorrent',
  extensions: <String>['torrent'],
  mimeTypes: <String>['application/x-bittorrent'],
  uniformTypeIdentifiers: <String>['org.bittorrent.torrent'],
);

/// Opens the system file picker for a `.torrent` file, sends its bytes to the
/// shared core, and reports the result with a snack bar.
/// Returns true when a task was created.
Future<bool> pickAndAddTorrent(BuildContext context, AppState state) async {
  final lang = state.lang;
  final messenger = ScaffoldMessenger.of(context);

  XFile? file;
  try {
    file = await openFile(acceptedTypeGroups: const <XTypeGroup>[_torrentTypeGroup]);
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
    return false;
  }
  if (file == null) return false;

  Envelope env;
  if (file.path.isNotEmpty && File(file.path).existsSync()) {
    env = await state.addTorrentPath(file.path);
  } else {
    Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
      return false;
    }
    env = await state.addTorrentFile(bytes);
  }
  if (!env.ok) {
    messenger.showSnackBar(SnackBar(content: Text(L.error(lang, env.code, env.message))));
    return false;
  }
  messenger.showSnackBar(SnackBar(content: Text(L.t(lang, 'torrentAdded'))));
  return true;
}

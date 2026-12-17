import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:magnet_downloader/main.dart';
import 'package:magnet_downloader/src/app_state.dart';
import 'package:magnet_downloader/src/core_api.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// Real end-to-end test on Windows: the actual app binary + mdcore.dll are
/// driven through the UI against a local seeder that hands out a magnet link
/// with an x.pe peer hint (no DHT / tracker required).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Windows E2E: add magnet -> metadata -> select files -> download -> verify', (tester) async {
    final root = Directory.systemTemp.createTempSync('yukidl_e2e_');
    final seedDir = Directory(p.join(root.path, 'seed'))..createSync(recursive: true);
    final payload = List<int>.generate(900 * 1024, (i) => (i * 31 + 7) % 256);
    final payloadFile = File(p.join(seedDir.path, 'yuki_payload.bin'))..writeAsBytesSync(payload);

    final exeDir = File(Platform.resolvedExecutable).parent;
    final candidates = [
      p.join(exeDir.path, 'seedhelper.exe'),
      p.join(Directory.current.path, '..', 'build', 'tools', 'seedhelper.exe'),
      p.join(Directory.current.path, 'build', 'tools', 'seedhelper.exe'),
    ];
    final helperPath = candidates.firstWhere(
      (c) => File(c).existsSync(),
      orElse: () => throw StateError('seedhelper.exe not found in $candidates'),
    );

    final proc = await Process.start(helperPath, ['-file', payloadFile.path]);
    addTearDown(() => proc.kill());
    final firstLine = await proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 30));
    final info = jsonDecode(firstLine) as Map<String, dynamic>;
    final magnet = info['magnet'] as String;
    // ignore: avoid_print
    print('E2E magnet: $magnet');

    final dataDir = p.join(root.path, 'data');
    final api = CoreApi.create();
    final state = AppState(api)..dataDirOverride = dataDir;
    addTearDown(() async {
      await api.shutdown();
      state.dispose();
    });

    await tester.pumpWidget(MagnetApp(state: state));
    await state.bootstrap();
    await tester.pump(const Duration(milliseconds: 300));
    await state.updateConfig({
      'clipboardWatch': false,
      'trackers': <String>[],
      'seedRatioLimit': 0, // finish as "done" instead of seeding for a deterministic assertion
    });
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('还没有下载任务'), findsOneWidget);

    // 1. Add the magnet through the dialog.
    await tester.tap(find.text('添加磁链'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).first, magnet);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pump(const Duration(milliseconds: 500));

    Future<bool> waitFor(Finder finder, Duration timeout) async {
      final end = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 250));
        if (finder.evaluate().isNotEmpty) return true;
      }
      return false;
    }

    // 2. Wait for metadata (pending state shows the "选择文件" button).
    expect(
      await waitFor(find.text('选择文件'), const Duration(seconds: 30)),
      isTrue,
      reason: 'metadata was not received; tasks=${state.tasks.map((t) => t.status).toList()}',
    );

    // 3. Pick files and start downloading.
    await tester.tap(find.text('选择文件'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('开始下载'), findsOneWidget);
    await tester.tap(find.text('开始下载'));
    await tester.pump(const Duration(milliseconds: 500));

    // 4. Wait until the task reaches done/seeding.
    var finished = false;
    final end = DateTime.now().add(const Duration(seconds: 60));
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 300));
      if (state.tasks.isNotEmpty) {
        final status = state.tasks.first.status;
        if (status == 'done' || status == 'seeding') {
          finished = true;
          break;
        }
      }
    }
    expect(
      finished,
      isTrue,
      reason: 'download did not finish: ${state.tasks.map((t) => '${t.status}@${t.progress}').toList()}',
    );

    // 5. Verify the file on disk.
    final outFile = File(p.join(dataDir, 'downloads', 'yuki_payload.bin'));
    expect(outFile.existsSync(), isTrue, reason: 'downloaded file missing at ${outFile.path}');
    final got = outFile.readAsBytesSync();
    expect(got.length, payload.length);
    expect(listEquals(got, payload), isTrue, reason: 'downloaded content mismatch');

    // 6. UI should reflect completion (allow one more polling cycle to repaint).
    expect(
      await waitFor(find.text('已完成'), const Duration(seconds: 5)),
      isTrue,
      reason: 'status chip did not show 已完成; tasks=${state.tasks.map((t) => t.status).toList()}',
    );

    // 7. The file list stays reachable after download started/finished.
    await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('查看文件'), findsOneWidget);
    await tester.tap(find.text('查看文件'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('文件列表'), findsOneWidget);
    expect(find.text('yuki_payload.bin'), findsWidgets);
    await tester.tap(find.text('关闭'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('文件列表'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('Windows E2E: after completion pick additional files and download them', (tester) async {
    final root = Directory.systemTemp.createTempSync('yukidl_more_e2e_');
    final seedDir = Directory(p.join(root.path, 'seed'))..createSync(recursive: true);
    final packDir = Directory(p.join(seedDir.path, 'pack'))..createSync(recursive: true);
    final payloadA = List<int>.generate(260 * 1024, (i) => (i * 13 + 5) % 256);
    final payloadB = List<int>.generate(190 * 1024, (i) => (i * 29 + 11) % 256);
    File(p.join(packDir.path, 'a.bin')).writeAsBytesSync(payloadA);
    File(p.join(packDir.path, 'b.bin')).writeAsBytesSync(payloadB);

    final exeDir = File(Platform.resolvedExecutable).parent;
    final candidates = [
      p.join(exeDir.path, 'seedhelper.exe'),
      p.join(Directory.current.path, '..', 'build', 'tools', 'seedhelper.exe'),
      p.join(Directory.current.path, 'build', 'tools', 'seedhelper.exe'),
    ];
    final helperPath = candidates.firstWhere(
      (c) => File(c).existsSync(),
      orElse: () => throw StateError('seedhelper.exe not found in $candidates'),
    );

    final proc = await Process.start(helperPath, ['-file', packDir.path]);
    addTearDown(() => proc.kill());
    final firstLine = await proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 30));
    final info = jsonDecode(firstLine) as Map<String, dynamic>;
    final magnet = info['magnet'] as String;

    final dataDir = p.join(root.path, 'data');
    final api = CoreApi.create();
    final state = AppState(api)..dataDirOverride = dataDir;
    addTearDown(() async {
      await api.shutdown();
      state.dispose();
    });

    await tester.pumpWidget(MagnetApp(state: state));
    await state.bootstrap();
    await tester.pump(const Duration(milliseconds: 300));
    await state.updateConfig({
      'clipboardWatch': false,
      'trackers': <String>[],
      'seedRatioLimit': 0,
    });
    await tester.pump(const Duration(milliseconds: 300));

    Future<bool> waitFor(Finder finder, Duration timeout) async {
      final end = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 250));
        if (finder.evaluate().isNotEmpty) return true;
      }
      return false;
    }

    Future<bool> waitStatus(String status, Duration timeout) async {
      final end = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 300));
        if (state.tasks.isNotEmpty && state.tasks.first.status == status) return true;
      }
      return false;
    }

    // 1. Add the magnet via the dialog and wait for metadata.
    await tester.tap(find.text('添加磁链'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).first, magnet);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(await waitFor(find.text('选择文件'), const Duration(seconds: 30)), isTrue);

    // 2. Select only a.bin and download it.
    await tester.tap(find.text('选择文件'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('a.bin'), findsWidgets);
    expect(find.text('b.bin'), findsWidgets);
    // Uncheck b.bin (second row).
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('开始下载'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(await waitStatus('done', const Duration(seconds: 60)), isTrue, reason: 'first download did not finish');

    final outA = File(p.join(dataDir, 'downloads', 'pack', 'a.bin'));
    final outB = File(p.join(dataDir, 'downloads', 'pack', 'b.bin'));
    expect(outA.existsSync(), isTrue);
    expect(listEquals(outA.readAsBytesSync(), payloadA), isTrue);
    expect(outB.existsSync(), isFalse, reason: 'unselected b.bin must not be left behind');

    // 3. Open the file list of the finished task, tick b.bin and download it.
    await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('查看文件'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('文件列表'), findsOneWidget);
    expect(find.text('下载所选文件'), findsOneWidget);
    // Tick b.bin (second checkbox in the live file list).
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('下载所选文件'));
    final closeDeadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(closeDeadline)) {
      await tester.pump(const Duration(milliseconds: 250));
      if (find.text('文件列表').evaluate().isEmpty) break;
    }
    expect(find.text('文件列表'), findsNothing, reason: 'dialog should close after applying');

    // Wait until b.bin is complete (status goes downloading -> done).
    final end = DateTime.now().add(const Duration(seconds: 60));
    var gotB = false;
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 300));
      if (outB.existsSync() && outB.lengthSync() == payloadB.length) {
        gotB = true;
        break;
      }
    }
    expect(gotB, isTrue, reason: 'b.bin was not downloaded after re-selecting');
    expect(listEquals(outB.readAsBytesSync(), payloadB), isTrue);
    expect(listEquals(outA.readAsBytesSync(), payloadA), isTrue, reason: 'a.bin changed');

    await tester.pumpWidget(const SizedBox());
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('Windows E2E: open .torrent file -> pending -> choose files', (tester) async {
    final root = Directory.systemTemp.createTempSync('yukidl_torrent_e2e_');
    final seedDir = Directory(p.join(root.path, 'seed'))..createSync(recursive: true);
    final payloadFile = File(p.join(seedDir.path, 'yuki_torrent_payload.bin'))
      ..writeAsBytesSync(List<int>.generate(256 * 1024, (i) => (i * 17 + 3) % 256));

    final exeDir = File(Platform.resolvedExecutable).parent;
    final candidates = [
      p.join(exeDir.path, 'seedhelper.exe'),
      p.join(Directory.current.path, '..', 'build', 'tools', 'seedhelper.exe'),
      p.join(Directory.current.path, 'build', 'tools', 'seedhelper.exe'),
    ];
    final helperPath = candidates.firstWhere(
      (c) => File(c).existsSync(),
      orElse: () => throw StateError('seedhelper.exe not found in $candidates'),
    );

    final proc = await Process.start(helperPath, ['-file', payloadFile.path]);
    addTearDown(() => proc.kill());
    final firstLine = await proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 30));
    final info = jsonDecode(firstLine) as Map<String, dynamic>;
    final torrentPath = info['torrentPath'] as String;
    expect(File(torrentPath).existsSync(), isTrue, reason: 'seedhelper did not write $torrentPath');

    final dataDir = p.join(root.path, 'data');
    final api = CoreApi.create();
    final state = AppState(api)..dataDirOverride = dataDir;
    addTearDown(() async {
      await api.shutdown();
      state.dispose();
    });

    await tester.pumpWidget(MagnetApp(state: state));
    await state.bootstrap();
    await tester.pump(const Duration(milliseconds: 300));
    await state.updateConfig({'clipboardWatch': false, 'seedRatioLimit': 0});
    await tester.pump(const Duration(milliseconds: 300));

    // Empty state exposes the "choose .torrent" entry.
    expect(find.text('选择种子文件'), findsOneWidget);

    // Garbage bytes are rejected with INVALID_TORRENT.
    final bad = await state.addTorrentFile(Uint8List.fromList([1, 2, 3, 4]));
    expect(bad.ok, isFalse);
    expect(bad.code, 'INVALID_TORRENT');

    // Real .torrent bytes (same call the file picker makes).
    final env = await state.addTorrentFile(File(torrentPath).readAsBytesSync());
    expect(env.ok, isTrue, reason: 'addTorrentFile failed: ${env.code} ${env.message}');
    await tester.pump(const Duration(milliseconds: 400));

    expect(state.tasks.length, 1);
    expect(state.tasks.first.status, 'pending');
    expect(state.tasks.first.displayName, 'yuki_torrent_payload.bin');
    expect(state.tasks.first.totalSize, 256 * 1024);

    Future<bool> waitFor(Finder finder, Duration timeout) async {
      final end = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 250));
        if (finder.evaluate().isNotEmpty) return true;
      }
      return false;
    }

    expect(await waitFor(find.text('yuki_torrent_payload.bin'), const Duration(seconds: 5)), isTrue);
    expect(await waitFor(find.text('选择文件'), const Duration(seconds: 5)), isTrue);

    await tester.tap(find.text('选择文件'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('开始下载'), findsOneWidget);
    expect(find.text('yuki_torrent_payload.bin'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
    try {
      File(torrentPath).deleteSync();
    } catch (_) {}
  });
}

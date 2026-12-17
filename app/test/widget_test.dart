import 'package:flutter_test/flutter_test.dart';
import 'package:magnet_downloader/src/models.dart';
import 'package:magnet_downloader/src/ui/file_tree.dart';
import 'package:magnet_downloader/src/ui/util.dart';

void main() {
  test('formatBytes renders human readable sizes', () {
    expect(formatBytes(0), '0 B');
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1024), '1.00 KB');
    expect(formatBytes(1024 * 1024 * 5), '5.00 MB');
  });

  test('Envelope parses success and error shapes', () {
    final ok = Envelope.parse('{"ok":true,"data":{"id":1}}');
    expect(ok.ok, isTrue);
    expect(ok.data, isA<Map>());

    final bad = Envelope.parse('{"ok":false,"error":{"code":"INVALID_HASH","message":"bad"}}');
    expect(bad.ok, isFalse);
    expect(bad.code, 'INVALID_HASH');
    expect(bad.message, 'bad');
  });

  test('TaskItem parses core JSON', () {
    final task = TaskItem.fromJson({
      'id': 3,
      'infoHash': '0123456789abcdef0123456789abcdef01234567',
      'name': 'demo.bin',
      'magnet': 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
      'savePath': '/tmp',
      'status': 'downloading',
      'totalSize': 2048,
      'downloaded': 1024,
      'progress': 0.5,
      'files': [
        {'index': 0, 'path': 'demo.bin', 'size': 2048, 'selected': true, 'completed': 1024}
      ],
      'selected': [0],
    });
    expect(task.id, 3);
    expect(task.progress, 0.5);
    expect(task.files.single.path, 'demo.bin');
    expect(task.selectedSize, 2048);
  });

  test('formatEta and TaskItem.etaSeconds compute remaining time', () {
    expect(formatEta(0), '< 1s');
    expect(formatEta(45), '45s');
    expect(formatEta(125), '2m 5s');
    expect(formatEta(3660), '1h 1m');

    final task = TaskItem.fromJson({
      'id': 1,
      'infoHash': '0123456789abcdef0123456789abcdef01234567',
      'name': 'eta.bin',
      'magnet': 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
      'savePath': '/tmp',
      'status': 'downloading',
      'totalSize': 10000,
      'downloaded': 4000,
      'downloadRate': 1000,
      'progress': 0.4,
      'files': [
        {'index': 0, 'path': 'eta.bin', 'size': 10000, 'selected': true, 'completed': 4000}
      ],
      'selected': [0],
    });
    expect(task.etaSeconds, 6);
  });

  test('AppConfig parses proxyUrl, metaTimeoutSec, and hideVpnTip', () {
    final cfg = AppConfig.fromJson({
      'downloadDir': '/dl',
      'proxyUrl': 'socks5://127.0.0.1:7890',
      'metaTimeoutSec': 180,
      'hideVpnTip': true,
    });
    expect(cfg.proxyUrl, 'socks5://127.0.0.1:7890');
    expect(cfg.metaTimeoutSec, 180);
    expect(cfg.hideVpnTip, isTrue);
  });

  test('parseMagnetPreview validates hex, base32, and invalid links', () {
    expect(parseMagnetPreview('').empty, isTrue);
    expect(parseMagnetPreview('https://example.com').errorCode, 'INVALID_SCHEME');
    expect(
      parseMagnetPreview('magnet:?xt=urn:btmh:1220abcdef').errorCode,
      'UNSUPPORTED_HASH',
    );
    final ok = parseMagnetPreview(
      'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Demo+Movie&tr=udp://a&tr=udp://b',
    );
    expect(ok.valid, isTrue);
    expect(ok.displayName, 'Demo Movie');
    expect(ok.trackerCount, 2);
  });

  test('buildFileTree groups nested paths into folders', () {
    final files = [
      FileItem(index: 0, path: 'pack/movie.mkv', size: 1000, selected: true, completed: 0),
      FileItem(index: 1, path: 'pack/Subs/zh.srt', size: 10, selected: true, completed: 0),
      FileItem(index: 2, path: 'pack/Subs/en.srt', size: 10, selected: false, completed: 0),
    ];
    final root = buildFileTree(files);
    expect(root.children.containsKey('pack'), isTrue);
    final pack = root.children['pack']!;
    expect(pack.fileIndices, [0]);
    expect(pack.children['Subs']!.fileIndices, [1, 2]);
    expect(pack.allIndices(), [0, 1, 2]);
  });
}

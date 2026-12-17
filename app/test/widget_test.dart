import 'package:flutter_test/flutter_test.dart';
import 'package:magnet_downloader/src/models.dart';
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
}

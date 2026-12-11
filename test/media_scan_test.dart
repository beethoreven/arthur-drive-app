import 'package:arthur_drive/arthur_drive.dart';
import 'package:arthur_drive_app/services/media_scan.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TransferJob job(String id, JobKind kind, JobState state) => TransferJob(
      id: id,
      kind: kind,
      space: 's',
      spaceName: '分享',
      remotePath: '/$id.jpg',
      localPath: '/storage/emulated/0/Download/阿舍雲/$id.jpg',
      state: state,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('arthur_drive/media');
  late List<List<String>> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'scan');
      calls.add(List<String>.from((call.arguments as Map)['paths'] as List));
      return null;
    });
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  test('只掃描完成的下載，每個只掃一次', () async {
    final scan = MediaScan(enabled: true);
    await scan.onTransfers([
      job('a', JobKind.download, JobState.done),
      job('b', JobKind.download, JobState.running),
      job('c', JobKind.upload, JobState.done),
    ]);
    expect(calls, [
      ['/storage/emulated/0/Download/阿舍雲/a.jpg'],
    ]);
    await scan.onTransfers([job('a', JobKind.download, JobState.done), job('b', JobKind.download, JobState.done)]);
    expect(calls.last, ['/storage/emulated/0/Download/阿舍雲/b.jpg']);
    await scan.onTransfers([job('a', JobKind.download, JobState.done), job('b', JobKind.download, JobState.done)]);
    expect(calls, hasLength(2), reason: '沒有新完成的就不呼叫');
  });

  test('不是 Android 就不呼叫', () async {
    await MediaScan(enabled: false).onTransfers([job('a', JobKind.download, JobState.done)]);
    expect(calls, isEmpty);
  });

  test('系統那邊出錯不影響下載', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => throw PlatformException(code: 'x'));
    await MediaScan(enabled: true).onTransfers([job('a', JobKind.download, JobState.done)]);
  });
}

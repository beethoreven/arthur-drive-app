import 'package:arthur_drive/arthur_drive.dart';
import 'package:arthur_drive_app/services/download_notices.dart';
import 'package:flutter_test/flutter_test.dart';

TransferJob job(String id, JobState state, {String? batch, String? message, JobKind kind = JobKind.download}) => TransferJob(
      id: id,
      kind: kind,
      space: 's',
      spaceName: '分享',
      remotePath: '/遠端/$id.jpg',
      localPath: '/storage/emulated/0/Download/阿舍雲/$id.jpg',
      state: state,
      batchId: batch,
      batchRoot: batch == null ? null : '/遠端',
      message: message,
    );

void main() {
  late List<(String, bool)> said;
  late DownloadNotices notices;
  setUp(() {
    said = [];
    notices = DownloadNotices((message, {error = false}) => said.add((message, error)));
  });

  test('單一檔案：下載好了說一次', () {
    notices.onTransfers([job('a', JobState.queued)]);
    notices.onTransfers([job('a', JobState.running)]);
    expect(said, isEmpty);
    notices.onTransfers([job('a', JobState.done)]);
    notices.onTransfers([job('a', JobState.done)]);
    expect(said, [('下載好了：a.jpg', false)]);
  });

  test('失敗時說原因；取消的不說', () {
    notices.onTransfers([job('a', JobState.running), job('b', JobState.running)]);
    notices.onTransfers([job('a', JobState.failed, message: '檔案不見了'), job('b', JobState.running)]);
    notices.onTransfers([job('a', JobState.failed, message: '檔案不見了'), job('b', JobState.cancelled)]);
    expect(said, [('下載失敗：a.jpg（檔案不見了）', true)]);
  });

  test('同一批：全部結束才說一次', () {
    notices.onTransfers([job('a', JobState.running, batch: 'x'), job('b', JobState.queued, batch: 'x')]);
    notices.onTransfers([job('a', JobState.done, batch: 'x'), job('b', JobState.running, batch: 'x')]);
    expect(said, isEmpty);
    notices.onTransfers([job('a', JobState.done, batch: 'x'), job('b', JobState.done, batch: 'x')]);
    expect(said, [('下載好了：2 個檔案', false)]);
  });

  test('同一批有失敗的：說幾個成功、幾個沒成功', () {
    notices.onTransfers([job('a', JobState.running, batch: 'x'), job('b', JobState.running, batch: 'x')]);
    notices.onTransfers([job('a', JobState.done, batch: 'x'), job('b', JobState.failed, batch: 'x')]);
    expect(said, [('下載好了 1 個，1 個沒有下載成功，原因見「傳輸」', true)]);
  });

  test('開 App 時已經結束的、上傳、清掉的都不說', () {
    notices.onTransfers([job('old', JobState.done), job('up', JobState.running, kind: JobKind.upload)]);
    notices.onTransfers([job('old', JobState.done), job('up', JobState.done, kind: JobKind.upload), job('c', JobState.running)]);
    notices.onTransfers([job('old', JobState.done)]);
    expect(said, isEmpty);
  });
}

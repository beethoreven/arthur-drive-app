/// 下載結束時告訴使用者：按下載只會先顯示「已加入下載」，下載好了（或失敗）要再說一聲。
///
/// - 單一檔案：「下載好了：檔名」。
/// - 一次勾好幾個（同一批）：整批都結束才說一次，不會每個檔案跳一次。
/// - 同時結束好幾個不同的下載：合成一句。
/// - 取消的不說；開 App 時已經結束的（上次留下來的）也不說。
library;

import 'package:arthur_drive/arthur_drive.dart';

typedef Notify = void Function(String message, {bool error});

class DownloadNotices {
  DownloadNotices(this._notify);

  final Notify _notify;

  /// 這次開 App 以來看過還沒結束的下載。
  final _watching = <String>{};

  /// 同一批裡已經結束、等其他檔案的。
  final _batchFinished = <String, List<TransferJob>>{};

  void onTransfers(List<TransferJob> jobs) {
    final downloads = {for (final job in jobs) if (job.kind == JobKind.download) job.id: job};
    for (final job in downloads.values) {
      if (!job.state.finished) _watching.add(job.id);
    }
    final ended = <TransferJob>[];
    _watching.removeWhere((id) {
      final job = downloads[id];
      if (job == null) return true; // 從清單拿掉了（例如清除），不說
      if (!job.state.finished) return false;
      if (job.state != JobState.cancelled) ended.add(job);
      return true;
    });

    final ready = <TransferJob>[];
    for (final job in ended) {
      final batch = job.batchId;
      if (batch == null) {
        ready.add(job);
      } else {
        _batchFinished.putIfAbsent(batch, () => []).add(job);
      }
    }
    for (final batch in _batchFinished.keys.toList()) {
      final stillRunning = downloads.values.any((j) => j.batchId == batch && !j.state.finished);
      if (!stillRunning) ready.addAll(_batchFinished.remove(batch)!);
    }
    if (ready.isEmpty) return;

    final done = ready.where((j) => j.state == JobState.done).toList();
    final failed = ready.where((j) => j.state == JobState.failed).toList();
    if (failed.isEmpty) {
      _notify(done.length == 1 ? '下載好了：${_name(done.single)}' : '下載好了：${done.length} 個檔案');
    } else if (done.isEmpty && failed.length == 1) {
      final reason = failed.single.message;
      _notify('下載失敗：${_name(failed.single)}${reason == null || reason.isEmpty ? '' : '（$reason）'}', error: true);
    } else {
      _notify('${done.isEmpty ? '' : '下載好了 ${done.length} 個，'}${failed.length} 個沒有下載成功，原因見「傳輸」', error: true);
    }
  }

  static String _name(TransferJob job) {
    final path = job.localPath.replaceAll('\\', '/');
    return path.substring(path.lastIndexOf('/') + 1);
  }
}

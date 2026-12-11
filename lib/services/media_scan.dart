/// Android：下載好的檔案請系統掃描，相簿與其他 App 才看得到。
///
/// App 用 Dart 直接把檔案寫進「下載/阿舍雲」，Android 的媒體資料庫不會自己發現，
/// 圖片、影片要等系統哪天重新掃描才會出現在相簿。下載一完成就請系統掃描（MainActivity.kt）。
library;

import 'dart:io';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:flutter/services.dart';

class MediaScan {
  MediaScan({MethodChannel? channel, bool? enabled})
      : _channel = channel ?? const MethodChannel('arthur_drive/media'),
        _enabled = enabled ?? Platform.isAndroid;

  final MethodChannel _channel;
  final bool _enabled;

  /// 已經請系統掃描過的下載（這次開 App 以來）。
  final _scanned = <String>{};

  /// 每次佇列有變化時呼叫：找出新完成的下載，一次交給系統掃描。
  /// 開 App 後的第一次也會把之前下載好的掃一遍，以前的版本下載的圖片也會進相簿。
  Future<void> onTransfers(List<TransferJob> jobs) async {
    if (!_enabled) return;
    final paths = [
      for (final job in jobs)
        if (job.kind == JobKind.download && job.state == JobState.done && _scanned.add(job.id)) job.localPath,
    ];
    if (paths.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('scan', {'paths': paths});
    } on PlatformException {
      // 掃描失敗不影響下載本身：檔案還在「下載/阿舍雲」，系統之後重新掃描時就會出現。
    } on MissingPluginException {
      // 同上
    }
  }
}

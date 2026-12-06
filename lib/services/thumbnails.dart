/// 大圖示模式的縮圖：向服務要（服務縮好的 WebP），記在記憶體裡。
///
/// - 同時最多 [maxConcurrent] 個請求；排著還沒送的，畫面捲走了（[ThumbnailRequest.cancel]）就不送。
/// - 最多記 [capacity] 張，最久沒用的先丟。沒有縮圖（服務回 415）也記下來，不再問。
/// - 鍵含身分、空間、路徑、大小、修改時間：檔案改過就是新的一張，換帳號或連結也不會拿到別人的。
library;

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:arthur_drive/arthur_drive.dart';

/// 沒有縮圖（不是圖片、做不出來）。
final Uint8List noThumbnail = Uint8List(0);

class ThumbnailRequest {
  ThumbnailRequest._(this.future, this._cancel);

  /// 縮圖的內容；沒有縮圖是 [noThumbnail]；取消了或出錯是 null。
  final Future<Uint8List?> future;
  final void Function() _cancel;

  /// 畫面上已經看不到了：還沒送出就不送。已經送出的照樣收（之後捲回來就有）。
  void cancel() => _cancel();
}

class ThumbnailCache {
  ThumbnailCache({this.capacity = 200, this.maxConcurrent = 4});

  final int capacity;
  final int maxConcurrent;

  // 插入順序＝最近用過的在後面（Dart 的 Map 字面值就是 LinkedHashMap）。
  final _cache = <String, Uint8List>{};
  final _inFlight = <String, Future<Uint8List?>>{};
  final _waiting = Queue<_Pending>();
  int _running = 0;

  static String keyOf(String identity, String space, Entry entry) =>
      '$identity\n$space\n${entry.path}\n${entry.size}\n${entry.mtime?.microsecondsSinceEpoch}';

  /// 已經有的（用過的移到最新）；沒有回 null。
  Uint8List? peek(String key) {
    final hit = _cache.remove(key);
    if (hit != null) _cache[key] = hit;
    return hit;
  }

  /// 要一張縮圖。fetch 回 null＝沒有縮圖。
  ThumbnailRequest request(String key, Future<Uint8List?> Function() fetch) {
    final hit = peek(key);
    if (hit != null) return ThumbnailRequest._(Future.value(hit), () {});
    final running = _inFlight[key];
    if (running != null) return ThumbnailRequest._(running, () {});
    final pending = _Pending(key, fetch);
    _waiting.add(pending);
    _pump();
    return ThumbnailRequest._(pending.completer.future, () {
      if (!pending.started && _waiting.remove(pending)) pending.completer.complete(null);
    });
  }

  void clear() {
    _cache.clear();
    for (final pending in _waiting) {
      pending.completer.complete(null);
    }
    _waiting.clear();
  }

  void _pump() {
    while (_running < maxConcurrent && _waiting.isNotEmpty) {
      final pending = _waiting.removeFirst();
      pending.started = true;
      _running++;
      final future = _fetch(pending);
      _inFlight[pending.key] = future;
      unawaited(future.whenComplete(() {
        _inFlight.remove(pending.key);
        _running--;
        _pump();
      }));
    }
  }

  Future<Uint8List?> _fetch(_Pending pending) async {
    try {
      final bytes = await pending.fetch() ?? noThumbnail;
      _put(pending.key, bytes);
      pending.completer.complete(bytes);
      return bytes;
    } on Object {
      // 連不上、沒有權限等：這次顯示一般圖示，下次畫到時再問。
      pending.completer.complete(null);
      return null;
    }
  }

  void _put(String key, Uint8List bytes) {
    _cache.remove(key);
    _cache[key] = bytes;
    while (_cache.length > capacity) {
      _cache.remove(_cache.keys.first);
    }
  }
}

class _Pending {
  _Pending(this.key, this.fetch);
  final String key;
  final Future<Uint8List?> Function() fetch;
  final completer = Completer<Uint8List?>();
  bool started = false;
}

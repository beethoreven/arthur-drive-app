import 'dart:async';
import 'dart:typed_data';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:arthur_drive_app/services/thumbnails.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List bytes(int n) => Uint8List.fromList([n]);

void main() {
  test('同時最多 4 個請求，其他排著；好了一個才送下一個', () async {
    final cache = ThumbnailCache();
    final gates = <Completer<Uint8List?>>[];
    var started = 0;
    final requests = [
      for (var i = 0; i < 6; i++)
        cache.request('k$i', () {
          started++;
          final gate = Completer<Uint8List?>();
          gates.add(gate);
          return gate.future;
        }),
    ];
    await Future<void>.delayed(Duration.zero);
    expect(started, 4);
    gates.first.complete(bytes(0));
    await requests.first.future;
    await Future<void>.delayed(Duration.zero);
    expect(started, 5);
  });

  test('排著還沒送的被取消（捲走了）就不送，回 null', () async {
    final cache = ThumbnailCache(maxConcurrent: 1);
    final gate = Completer<Uint8List?>();
    var secondSent = false;
    cache.request('a', () => gate.future);
    final second = cache.request('b', () async {
      secondSent = true;
      return bytes(2);
    });
    second.cancel();
    gate.complete(bytes(1));
    expect(await second.future, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(secondSent, isFalse);
  });

  test('拿過的記著（同一張只問一次）；沒有縮圖也記著；同時要同一張共用一個請求', () async {
    final cache = ThumbnailCache();
    var calls = 0;
    Future<Uint8List?> fetch() async {
      calls++;
      return bytes(7);
    }

    final a = cache.request('k', fetch), b = cache.request('k', fetch);
    expect(await a.future, bytes(7));
    expect(await b.future, bytes(7));
    expect(await cache.request('k', fetch).future, bytes(7));
    expect(calls, 1);

    expect(await cache.request('heic', () async => null).future, same(noThumbnail));
    expect(cache.peek('heic'), same(noThumbnail));
  });

  test('出錯的不記，下次再問', () async {
    final cache = ThumbnailCache();
    expect(await cache.request('k', () async => throw OfflineException(OfflineReason.network)).future, isNull);
    expect(cache.peek('k'), isNull);
  });

  test('超過上限時最久沒用的先丟；用過的算新的', () async {
    final cache = ThumbnailCache(capacity: 2);
    await cache.request('a', () async => bytes(1)).future;
    await cache.request('b', () async => bytes(2)).future;
    cache.peek('a'); // a 變成最近用過的
    await cache.request('c', () async => bytes(3)).future;
    expect(cache.peek('b'), isNull);
    expect(cache.peek('a'), isNotNull);
    expect(cache.peek('c'), isNotNull);
  });

  test('鍵含身分、大小與修改時間：換帳號或檔案改過就是另一張', () {
    final e1 = Entry(name: 'a.jpg', path: 'p/a.jpg', isDir: false, typeName: 'JPG', size: 10, mtime: DateTime.utc(2026, 1, 1));
    final e2 = Entry(name: 'a.jpg', path: 'p/a.jpg', isDir: false, typeName: 'JPG', size: 11, mtime: DateTime.utc(2026, 1, 1));
    expect(ThumbnailCache.keyOf('x', 'drive', e1), isNot(ThumbnailCache.keyOf('y', 'drive', e1)));
    expect(ThumbnailCache.keyOf('x', 'drive', e1), isNot(ThumbnailCache.keyOf('x', 'drive', e2)));
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arthur_drive_app/services/installer.dart';
import 'package:arthur_drive_app/services/updates.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _url = 'https://github.com/beethoreven/arthur-drive-app/releases/download/v1.5.0/ArthurDrive-App-1.5.0.apk';
final _content = utf8.encode('這是新版的安裝檔' * 1000);
final _hash = sha256.convert(_content).toString();

/// 假的下載來源：把內容切成幾段送出，可以在中途丟錯或少送。
InstallerFetch fakeFetch(List<int> content, {int? length, Object? errorAfterFirst, void Function()? onFirst}) {
  return (url, cancel) async {
    final half = content.length ~/ 2;
    Stream<List<int>> bytes() async* {
      yield content.sublist(0, half);
      onFirst?.call();
      if (errorAfterFirst != null) throw errorAfterFirst;
      yield content.sublist(half);
    }

    return InstallerBody(bytes(), length ?? content.length);
  };
}

void main() {
  group('version.json 的 sha256', () {
    test('64 個十六進位才算（大寫轉小寫），其他都當成沒有', () {
      expect(parseSha256(_hash), _hash);
      expect(parseSha256(_hash.toUpperCase()), _hash);
      for (final bad in [null, 42, '', 'abc', '${_hash}0', _hash.substring(1), 'g${_hash.substring(1)}']) {
        expect(parseSha256(bad), isNull, reason: '$bad');
      }
    });

    test('有 sha256 而且網址可信：App 自己下載驗證', () {
      final update = newerUpdate({'version': '1.5.0', 'url': _url, 'min': '0.4.0', 'sha256': _hash}, '1.4.0')!;
      expect(update.direct, isTrue);
      expect(update.sha256, _hash);
      expect(update.verified, isTrue);
      expect(update.required, isFalse);
    });

    test('沒有 sha256（舊的網頁）：照舊交給瀏覽器', () {
      final update = newerUpdate({'version': '1.5.0', 'url': _url}, '1.4.0')!;
      expect(update.direct, isTrue);
      expect(update.verified, isFalse);
    });

    test('網址不可信：打開網站下載頁，sha256 不用', () {
      final update = newerUpdate({'version': '1.5.0', 'url': 'https://example.com/x.apk', 'sha256': _hash}, '1.4.0')!;
      expect(update.direct, isFalse);
      expect(update.url, downloadPage);
      expect(update.sha256, isNull);
      expect(update.verified, isFalse);
    });

    test('沒有比較新就是 null；比 min 舊就是一定要更新', () {
      expect(newerUpdate({'version': '1.4.0', 'url': _url}, '1.4.0'), isNull);
      expect(newerUpdate(null, '1.4.0'), isNull);
      expect(newerUpdate({'version': '1.5.0', 'url': _url, 'min': '1.5.0'}, '1.4.0')!.required, isTrue);
    });

    test('服務要求更新時：查不到 version.json 就是網站下載頁', () {
      final target = updateTarget(null, required: true);
      expect(target.url, downloadPage);
      expect(target.verified, isFalse);
      final ok = updateTarget({'version': '1.5.0', 'url': _url, 'sha256': _hash}, required: true);
      expect(ok.verified, isTrue);
    });
  });

  group('下載並驗證安裝檔', () {
    late Directory dir;
    late Directory folder;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('arthur-drive-installer');
      folder = Directory('${dir.path}/update');
    });
    tearDown(() async {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // 系統會清
      }
    });

    List<String> leftovers() => folder.existsSync()
        ? [for (final f in folder.listSync(recursive: true)) if (f is File) f.path.split(Platform.pathSeparator).last]
        : const [];

    test('相符：檔名是網址最後一段，沒有 .part；進度報到最後', () async {
      final progress = <int>[];
      final file = await downloadVerifiedInstaller(
        url: Uri.parse(_url),
        sha256Hex: _hash,
        folder: folder,
        fileName: installerFileName(Uri.parse(_url), 'x.apk'),
        fetch: fakeFetch(_content),
        onProgress: (done, total) => progress.add(done),
      );
      expect(file.path.endsWith('ArthurDrive-App-1.5.0.apk'), isTrue);
      expect(await file.readAsBytes(), _content);
      expect(leftovers(), ['ArthurDrive-App-1.5.0.apk']);
      expect(progress.last, _content.length);
    });

    test('不符：丟 InstallerMismatch，檔案刪掉', () async {
      final tampered = [..._content]..[0] ^= 1;
      await expectLater(
        downloadVerifiedInstaller(
            url: Uri.parse(_url), sha256Hex: _hash, folder: folder, fileName: 'a.apk', fetch: fakeFetch(tampered)),
        throwsA(isA<InstallerMismatch>()),
      );
      expect(leftovers(), isEmpty);
    });

    test('下載到一半斷線：是可以重試的失敗（不是「不一樣」），.part 刪掉', () async {
      var partSeen = false;
      await expectLater(
        downloadVerifiedInstaller(
          url: Uri.parse(_url),
          sha256Hex: _hash,
          folder: folder,
          fileName: 'a.apk',
          fetch: fakeFetch(_content,
              errorAfterFirst: const SocketException('連線被重設'), onFirst: () => partSeen = leftovers().contains('a.apk.part')),
        ),
        throwsA(isA<InstallerDownloadFailed>()),
      );
      expect(partSeen, isTrue, reason: '下載中先寫 .part');
      expect(leftovers(), isEmpty);
    });

    test('收到的比伺服器說的少：失敗可重試，不算「不一樣」', () async {
      await expectLater(
        downloadVerifiedInstaller(
            url: Uri.parse(_url),
            sha256Hex: _hash,
            folder: folder,
            fileName: 'a.apk',
            fetch: fakeFetch(_content.sublist(0, 100), length: _content.length)),
        throwsA(isA<InstallerDownloadFailed>()),
      );
      expect(leftovers(), isEmpty);
    });

    test('連不上：失敗可重試', () async {
      await expectLater(
        downloadVerifiedInstaller(
            url: Uri.parse(_url),
            sha256Hex: _hash,
            folder: folder,
            fileName: 'a.apk',
            fetch: (url, cancel) async => throw const SocketException('沒有網路')),
        throwsA(isA<InstallerDownloadFailed>()),
      );
    });

    test('取消：丟 InstallerCancelled，.part 刪掉', () async {
      final cancel = InstallerCancel();
      await expectLater(
        downloadVerifiedInstaller(
          url: Uri.parse(_url),
          sha256Hex: _hash,
          folder: folder,
          fileName: 'a.apk',
          cancel: cancel,
          fetch: fakeFetch(_content, onFirst: cancel.cancel),
        ),
        throwsA(isA<InstallerCancelled>()),
      );
      expect(leftovers(), isEmpty);
    });

    test('下一次下載開始時清掉上一次留下的', () async {
      final first = await downloadVerifiedInstaller(
          url: Uri.parse(_url), sha256Hex: _hash, folder: folder, fileName: 'old.apk', fetch: fakeFetch(_content));
      final second = await downloadVerifiedInstaller(
          url: Uri.parse(_url), sha256Hex: _hash, folder: folder, fileName: 'new.apk', fetch: fakeFetch(_content));
      expect(first.existsSync(), isFalse);
      expect(second.existsSync(), isTrue);
      expect(first.parent.path, isNot(second.parent.path), reason: '每一次用自己的資料夾');
    });

    group('真的 HTTP（本機的假伺服器）', () {
      late HttpServer server;
      setUp(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          final response = request.response;
          switch (request.uri.path) {
            case '/redirect':
              // GitHub 的下載網址會轉址到存檔案的主機。
              response
                ..statusCode = HttpStatus.found
                ..headers.set(HttpHeaders.locationHeader, '/file');
              await response.close();
            case '/file':
              response.contentLength = _content.length;
              response.add(_content);
              await response.close();
            case '/drop':
              // 說好的長度送到一半就斷線。
              response.contentLength = _content.length;
              final socket = await response.detachSocket();
              socket.add(_content.sublist(0, _content.length ~/ 2));
              await socket.flush();
              socket.destroy();
            default:
              response.statusCode = HttpStatus.notFound;
              await response.close();
          }
        });
      });
      tearDown(() => server.close(force: true));

      Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

      test('跟著轉址下載、驗過', () async {
        final file = await downloadVerifiedInstaller(url: at('/redirect'), sha256Hex: _hash, folder: folder, fileName: 'a.apk');
        expect(await file.readAsBytes(), _content);
      });

      test('送到一半斷線：失敗可重試，不是「不一樣」', () async {
        await expectLater(
          downloadVerifiedInstaller(url: at('/drop'), sha256Hex: _hash, folder: folder, fileName: 'a.apk'),
          throwsA(isA<InstallerDownloadFailed>()),
        );
        expect(leftovers(), isEmpty);
      });

      test('HTTP 404：失敗可重試', () async {
        await expectLater(
          downloadVerifiedInstaller(url: at('/missing'), sha256Hex: _hash, folder: folder, fileName: 'a.apk'),
          throwsA(isA<InstallerDownloadFailed>()),
        );
        expect(leftovers(), isEmpty);
      });
    });

    test('檔名只留安全的字元', () {
      expect(installerFileName(Uri.parse(_url), 'x.apk'), 'ArthurDrive-App-1.5.0.apk');
      expect(installerFileName(Uri.parse('https://github.com/a/b/releases/download/v1/'), 'x.apk'), 'x.apk');
      expect(installerFileName(Uri.parse('https://github.com/a/b/releases/download/v1/%2E%2Eevil'), 'x.apk'), 'x.apk');
      expect(installerFileName(Uri.parse('https://github.com/a/b/releases/download/v1/a%20b.exe'), 'x.exe'), 'a_b.exe');
    });
  });
}

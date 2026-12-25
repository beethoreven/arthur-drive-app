import 'dart:io';

import 'package:arthur_drive_app/services/files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  final sep = Platform.pathSeparator;

  setUp(() async => dir = await Directory.systemTemp.createTemp('files_test'));
  tearDown(() async => dir.delete(recursive: true));

  group('uniquePath', () {
    test('沒有同名的就用原本的名稱', () {
      expect(uniquePath(dir.path, 'a.txt'), '${dir.path}${sep}a.txt');
    });

    test('磁碟上已經有、或正在下載（.part）的，加上 (2)', () {
      File('${dir.path}${sep}a.txt').writeAsStringSync('x');
      File('${dir.path}${sep}b.txt.part').writeAsStringSync('x');
      expect(uniquePath(dir.path, 'a.txt'), '${dir.path}${sep}a (2).txt');
      expect(uniquePath(dir.path, 'b.txt'), '${dir.path}${sep}b (2).txt');
    });

    test('佇列裡還沒下載完的也算占用：連按兩次拿到不同的名稱', () {
      final first = uniquePath(dir.path, 'a.txt');
      final second = uniquePath(dir.path, 'a.txt', taken: [first]);
      final third = uniquePath(dir.path, 'a.txt', taken: [first, second]);
      expect(first, '${dir.path}${sep}a.txt');
      expect(second, '${dir.path}${sep}a (2).txt');
      expect(third, '${dir.path}${sep}a (3).txt');
    });

    test('占用的名稱不分大小寫（Linux 以外）', () {
      final taken = '${dir.path}${sep}A.TXT';
      final got = uniquePath(dir.path, 'a.txt', taken: [taken]);
      expect(got, Platform.isLinux ? '${dir.path}${sep}a.txt' : '${dir.path}${sep}a (2).txt');
    });
  });

  group('collectLocal', () {
    test('保留資料夾結構，沒有檔案的資料夾另外列（上層先）', () async {
      final root = Directory('${dir.path}$sep相簿')..createSync();
      File('${root.path}${sep}1.jpg').writeAsStringSync('x');
      Directory('${root.path}$sep空的$sep更空').createSync(recursive: true);
      final batch = await collectLocal([root.path]);
      expect(batch.files.map((f) => f.relativePath), ['相簿/1.jpg']);
      expect(batch.emptyDirs, ['相簿/空的', '相簿/空的/更空']);
      expect(batch.unreadable, 0);
    });

    test('讀不到的資料夾跳過並記下來，其他照樣收', () async {
      final root = Directory('${dir.path}${sep}r')..createSync();
      File('${root.path}${sep}ok.txt').writeAsStringSync('x');
      final locked = Directory('${root.path}${sep}locked')..createSync();
      File('${locked.path}${sep}secret.txt').writeAsStringSync('x');
      if (Platform.isWindows) {
        final user = Platform.environment['USERNAME']!;
        final r = Process.runSync('icacls', [locked.path, '/deny', '$user:(RX)']);
        if (r.exitCode != 0) markTestSkipped('icacls 失敗：${r.stderr}');
        addTearDown(() => Process.runSync('icacls', [locked.path, '/remove:d', user]));
      } else {
        Process.runSync('chmod', ['000', locked.path]);
        addTearDown(() => Process.runSync('chmod', ['755', locked.path]));
      }
      final batch = await collectLocal([root.path]);
      expect(batch.files.map((f) => f.relativePath), ['r/ok.txt']);
      expect(batch.unreadable, 1);
      expect(batch.emptyDirs, isEmpty);
    });
  });

  group('批次下載的資料夾名稱', () {
    test('本機已經有同名的資料夾或檔案，或這一批已經要用那個名稱：加上 (2)', () {
      Directory('${dir.path}$sep相簿').createSync();
      File('${dir.path}$sep文件').writeAsStringSync('x');
      expect(uniqueFolderPath(dir.path, '相簿'), '${dir.path}$sep相簿 (2)');
      expect(uniqueFolderPath(dir.path, '文件'), '${dir.path}$sep文件 (2)');
      expect(uniqueFolderPath(dir.path, '新的'), '${dir.path}$sep新的');
      expect(uniqueFolderPath(dir.path, '新的', taken: ['${dir.path}$sep新的${sep}a.jpg']), '${dir.path}$sep新的 (2)',
          reason: '佇列裡有檔案要存進那個資料夾');
      expect(uniqueFolderPath(dir.path, '新的', taken: ['${dir.path}$sep新的資料${sep}a.jpg']), '${dir.path}$sep新的',
          reason: '名稱開頭一樣的別的資料夾不算');
    });
  });

  test('上傳一批時檔案屬於哪個選到的資料夾：直接選的檔案沒有', () {
    expect(topFolderOf('相簿/2026/1.jpg'), '相簿');
    expect(topFolderOf('相簿/1.jpg'), '相簿');
    expect(topFolderOf('1.jpg'), isNull);
  });

  test('拖進來的資料夾裡的檔案用那個資料夾的存取資料', () {
    final root = '${dir.path}$sep相簿';
    final access = {root: 'B1', '${dir.path}$sep單一.txt': 'B2'};
    expect(accessForPath(access, '$root${sep}2026${sep}1.jpg'), 'B1');
    expect(accessForPath(access, '${dir.path}$sep單一.txt'), 'B2');
    expect(accessForPath(access, '${root}2${sep}x.jpg'), isNull, reason: '名稱開頭一樣的別的資料夾不算');
  });

  group('打開下載好的檔案', () {
    test('Android 不直接打開安裝檔，並說明要去哪裡打開', () async {
      for (final name in ['app.apk', 'APP.APK', 'bundle.xapk']) {
        final problem = await openLocal('/storage/emulated/0/Download/阿舍雲/$name', android: true);
        expect(problem, contains('安裝檔'), reason: name);
      }
    });

    test('只有安裝檔會被擋下', () {
      expect(isAndroidInstaller('/x/照片.jpg'), isFalse);
      expect(isAndroidInstaller('/x/app.apk.zip'), isFalse);
      expect(isAndroidInstaller('/x/apk'), isFalse);
    });
  });
}

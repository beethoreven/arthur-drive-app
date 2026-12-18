import 'dart:convert';
import 'dart:io';

import 'package:arthur_drive_app/services/installer.dart';
import 'package:arthur_drive_app/services/updates.dart';
import 'package:arthur_drive_app/widgets/update_download.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 「下載新版」的對話框：下載的內容不符時不打開，告訴使用者並提供網站下載頁；斷線時可以重試。
void main() {
  final content = utf8.encode('新版的安裝檔' * 500);
  final hash = sha256.convert(content).toString();
  final update = UpdateInfo(
    version: '1.5.0',
    url: Uri.parse('https://github.com/beethoreven/arthur-drive-app/releases/download/v1.5.0/ArthurDrive-App-1.5.0.apk'),
    required: false,
    sha256: hash,
  );

  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('arthur-drive-update-dialog'));
  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // 系統會清
    }
  });

  InstallerFetch serve(List<int> bytes) => (url, cancel) async => InstallerBody(Stream.value(bytes), bytes.length);

  Future<void> settle(WidgetTester tester) async {
    // 下載寫的是真的檔案：讓真的 IO 跑完再重畫。
    // 每一步檔案操作都要一輪「真的事件迴圈＋重畫」才往下走。
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
  }

  testWidgets('不符：不打開，說明並提供網站下載頁', (tester) async {
    final opened = <File>[];
    final tampered = [...content]..[0] ^= 1;
    await tester.pumpWidget(MaterialApp(
      home: UpdateDownloadDialog(
        update: update,
        fetch: serve(tampered),
        folder: Directory('${dir.path}/update'),
        open: (file) async {
          opened.add(file);
          return null;
        },
      ),
    ));
    await settle(tester);
    expect(find.textContaining('下載的安裝檔跟公布的不一樣，沒有打開'), findsOneWidget);
    expect(find.text('打開網站下載頁'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('相符：打開下載好的安裝檔', (tester) async {
    final opened = <File>[];
    await tester.pumpWidget(MaterialApp(
      home: Navigator(
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => UpdateDownloadDialog(
            update: update,
            fetch: serve(content),
            folder: Directory('${dir.path}/update'),
            open: (file) async {
              opened.add(file);
              return null;
            },
            quitAfterOpen: false,
          ),
        ),
      ),
    ));
    await settle(tester);
    expect(opened, hasLength(1));
    expect(opened.single.path.endsWith('ArthurDrive-App-1.5.0.apk'), isTrue);
  });

  testWidgets('相符（Windows）：打開安裝程式後 App 自己結束，安裝程式才換得掉檔案', (tester) async {
    var quits = 0;
    await tester.pumpWidget(MaterialApp(
      home: UpdateDownloadDialog(
        update: update,
        fetch: serve(content),
        folder: Directory('${dir.path}/update'),
        open: (file) async => null,
        quitAfterOpen: true,
        quit: () => quits++,
      ),
    ));
    await settle(tester);
    expect(quits, 1);
  });

  testWidgets('斷線：顯示下載失敗，按重試再下載一次', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: UpdateDownloadDialog(
        update: update,
        fetch: (url, cancel) async {
          calls++;
          if (calls == 1) throw const SocketException('沒有網路');
          return InstallerBody(Stream.value(content), content.length);
        },
        folder: Directory('${dir.path}/update'),
        open: (file) async => '測試不真的打開',
      ),
    ));
    await settle(tester);
    expect(find.text('下載失敗'), findsOneWidget);
    await tester.tap(find.text('重試'));
    await settle(tester);
    expect(calls, 2);
    expect(find.text('打不開安裝檔'), findsOneWidget, reason: '第二次下載成功，進到打開（這裡假裝打不開）');
  });
}

import 'dart:io';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:arthur_drive_app/app_state.dart';
import 'package:arthur_drive_app/screens/browser_screen.dart';
import 'package:arthur_drive_app/widgets/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 不連網路的用戶端：offline 時每個請求都丟 OfflineException；資料夾記在 folders。
class FakeClient extends UserClient {
  FakeClient() : super(baseUrl: Uri.parse('http://127.0.0.1:9'), userAgent: 'test');

  bool offline = false;
  final folders = <String>[];
  final mkdirCalls = <String>[];
  int lists = 0;

  @override
  Future<Listing> list(String space, String path) async {
    lists++;
    if (offline) throw OfflineException(OfflineReason.network);
    return Listing.fromJson({
      'name': '',
      'path': path,
      'role': 'owner',
      'type': 'dir',
      'entries': [
        for (final f in folders) {'name': f, 'path': f, 'type': 'dir'},
      ],
    });
  }

  @override
  Future<bool> mkdir(String space, String path) async {
    mkdirCalls.add(path);
    if (offline) throw OfflineException(OfflineReason.network);
    if (folders.contains(path)) return false;
    folders.add(path);
    return true;
  }
}

class TestState extends AppState {
  TestState() {
    queue = TransferQueue(
        store: File('${Directory.systemTemp.createTempSync('arthur-drive-app-test').path}/queue.json'),
        clientFor: (link, account) => client);
  }

  final FakeClient fake = FakeClient();

  @override
  FakeClient get client => fake;
}

void main() {
  const space = Space(id: 'drive', name: '阿舍雲端硬碟', kind: 'dir', role: Role.owner);

  Future<TestState> open(WidgetTester tester) async {
    final state = TestState();
    await tester.pumpWidget(AppScope(
      state: state,
      child: const MaterialApp(home: BrowserScreen(space: space, path: '')),
    ));
    await tester.pumpAndSettle();
    return state;
  }

  Future<void> newFolder(WidgetTester tester, String name) async {
    // 照使用者的操作：按「新增」→「新增資料夾」→ 輸入名稱 → 確定。
    await tester.tap(find.text('新增'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增資料夾'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, name);
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();
  }

  testWidgets('斷線時建的資料夾，按「重試」重新連上就自動補建，畫面上出現', (tester) async {
    final state = await open(tester);
    state.client.offline = true;
    await newFolder(tester, '相簿');
    expect(state.client.folders, isEmpty);
    expect(find.textContaining('重新連上（或按「重試」）時會自動再建一次'), findsOneWidget);
    expect(find.text('阿舍雲現在不在線上'), findsOneWidget);

    state.client.offline = false;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(state.client.folders, ['相簿']);
    expect(find.text('相簿'), findsOneWidget, reason: '補建之後重新讀清單，畫面上看得到');
    expect(find.text('阿舍雲現在不在線上'), findsNothing);
  });

  testWidgets('別處的請求成功（重新連上）時，這一層也重新讀清單並補建', (tester) async {
    final state = await open(tester);
    state.client.offline = true;
    await newFolder(tester, '文件');
    final before = state.client.lists;

    state.client.offline = false;
    state.clearOffline(); // 例如傳輸佇列或別的畫面的請求成功
    await tester.pumpAndSettle();
    expect(state.client.lists, greaterThan(before), reason: '重新連上就重新讀');
    expect(state.client.folders, ['文件']);
    expect(find.text('文件'), findsOneWidget);
  });

  testWidgets('補建時又連不上：留著，下次連上再建；不會重複建', (tester) async {
    final state = await open(tester);
    state.client.offline = true;
    await newFolder(tester, '影片');
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(state.client.folders, isEmpty);

    state.client.offline = false;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(state.client.folders, ['影片']);
    final calls = state.client.mkdirCalls.length;
    state.reportOffline(OfflineException(OfflineReason.network));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(state.client.mkdirCalls.length, calls, reason: '建好了就不再送');
  });
}

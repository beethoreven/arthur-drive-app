import 'package:arthur_drive/arthur_drive.dart';
import 'package:arthur_drive_app/app_state.dart';
import 'package:arthur_drive_app/screens/browser_screen.dart';
import 'package:arthur_drive_app/screens/spaces_screen.dart';
import 'package:arthur_drive_app/widgets/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'offline_folder_test.dart' show TestState;

class SharedState extends TestState {
  List<Space> shared = const [Space(id: 'a', name: '文件', kind: 'dir', role: Role.viewer)];
  List<Space> onServer = const [];

  @override
  List<Space> get spaces => shared;

  @override
  Future<void> refreshSpaces() async {
    shared = onServer;
    notifyListeners();
  }
}

void main() {
  Future<void> pump(WidgetTester tester, AppState state, Widget home) async {
    await tester.pumpWidget(AppScope(state: state, child: MaterialApp(home: home)));
    await tester.pumpAndSettle();
  }

  testWidgets('雲端硬碟最上層：按「重新整理」就看得到別處新增的項目，按鍵在「資料夾資訊」右邊', (tester) async {
    final state = TestState();
    const space = Space(id: 'drive', name: '阿舍雲端硬碟', kind: 'dir', role: Role.owner);
    await pump(tester, state, const BrowserScreen(space: space, path: '', isRoot: true));
    state.fake.folders.add('相簿');
    expect(find.text('相簿'), findsNothing);

    final button = find.byTooltip('重新整理');
    expect(tester.getCenter(button).dx, greaterThan(tester.getCenter(find.text('資料夾資訊')).dx));
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('相簿'), findsOneWidget);
  });

  testWidgets('被分享的人的最上層：按「重新整理」就看得到剛分享給他的項目', (tester) async {
    final state = SharedState();
    await pump(tester, state, const SpacesScreen());
    expect(find.text('文件'), findsOneWidget);
    state.onServer = [...state.shared, const Space(id: 'b', name: '相片', kind: 'dir', role: Role.viewer)];

    await tester.tap(find.byTooltip('重新整理'));
    await tester.pumpAndSettle();
    expect(find.text('相片'), findsOneWidget);
  });
}

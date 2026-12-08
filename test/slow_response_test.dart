import 'package:arthur_drive/arthur_drive.dart';
import 'package:arthur_drive_app/app_state.dart';
import 'package:arthur_drive_app/widgets/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 正在傳檔案時等不到回應：多半是連線被傳輸佔滿，不要說阿舍雲不在線上。
void main() {
  Future<void> showBanner(WidgetTester tester, AppState state) => tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(home: Scaffold(body: OfflineBanner(onRetry: () {}))),
      ));

  testWidgets('傳輸中等不到回應：橫幅說回應太慢', (tester) async {
    final state = AppState()..transferring = true;
    final timeout = OfflineException(OfflineReason.timeout);
    expect(state.describe(timeout), AppState.slowMessage);
    state.reportOffline(timeout);
    await showBanner(tester, state);
    expect(find.text('阿舍雲現在回應太慢'), findsOneWidget);
    expect(find.text('阿舍雲現在不在線上'), findsNothing);
  });

  testWidgets('沒在傳檔案時等不到回應：照樣說不在線上', (tester) async {
    final state = AppState();
    final timeout = OfflineException(OfflineReason.timeout);
    expect(state.describe(timeout), describeError(timeout));
    state.reportOffline(timeout);
    await showBanner(tester, state);
    expect(find.text('阿舍雲現在不在線上'), findsOneWidget);
  });

  testWidgets('傳輸中但連不上（不是等太久）：照樣說不在線上', (tester) async {
    final state = AppState()..transferring = true;
    for (final reason in [OfflineReason.network, OfflineReason.notArthurDrive]) {
      final e = OfflineException(reason);
      expect(state.describe(e), describeError(e), reason: reason.name);
      state.reportOffline(e);
      await showBanner(tester, state);
      expect(find.text('阿舍雲現在不在線上'), findsOneWidget, reason: reason.name);
    }
  });

  testWidgets('橫幅照回報當時的情況：傳完之後不會改口', (tester) async {
    final state = AppState()..transferring = true;
    state.reportOffline(OfflineException(OfflineReason.timeout));
    state.transferring = false;
    await showBanner(tester, state);
    expect(find.text('阿舍雲現在回應太慢'), findsOneWidget);
    state.reportOffline(OfflineException(OfflineReason.timeout));
    await tester.pump();
    expect(find.text('阿舍雲現在不在線上'), findsOneWidget, reason: '新的一次沒在傳檔案，就說不在線上');
  });
}

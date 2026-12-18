import 'package:arthur_drive/arthur_drive.dart';
import 'package:arthur_drive_app/app_state.dart';
import 'package:arthur_drive_app/screens/status_screen.dart';
import 'package:arthur_drive_app/widgets/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 不連網路：ping 回傳設定好的最低版本（測試裡 App 的版本是 0.0.0）。
class MinClient extends UserClient {
  MinClient() : super(baseUrl: Uri.parse('http://127.0.0.1:9'), userAgent: 'test');
  String? min = '9.9.9';
  bool offline = false;
  int pings = 0;

  @override
  Future<ServiceInfo> ping() async {
    pings++;
    if (offline) throw OfflineException(OfflineReason.network);
    return ServiceInfo(version: '1.4.0', googleClientId: null, loginReady: true, minAppVersion: min);
  }
}

class MinState extends AppState {
  final MinClient fake = MinClient();
  DateTime now = DateTime.utc(2026, 12, 18, 3);
  MinState() {
    clock = () => now;
  }

  @override
  MinClient get client => fake;
}

void main() {
  testWidgets('「需要更新」的畫面按返回鍵關不掉', (tester) async {
    final state = AppState()..requireUpdate('9.9.9');
    expect(state.phase, Phase.updateRequired);
    await tester.pumpWidget(AppScope(state: state, child: const MaterialApp(home: UpdateRequiredScreen())));
    expect(find.text('需要更新'), findsOneWidget);
    expect(find.textContaining('9.9.9 以上'), findsOneWidget);

    final handled = await tester.binding.handlePopRoute();
    await tester.pump();
    expect(handled, isTrue, reason: '返回鍵被這一頁接住，不會關掉 App');
    expect(find.text('需要更新'), findsOneWidget);
  });

  test('要求更新之後不再回到其他畫面（重新連線、登入失效都不換掉）', () async {
    final state = AppState()..requireUpdate('9.9.9');
    await state.boot();
    expect(state.phase, Phase.updateRequired);
  });

  test('擁有者把最低版本降下來：再問一次就離開「需要更新」，重新連線', () async {
    final state = MinState()..requireUpdate('9.9.9');
    await state.recheckUpdate();
    expect(state.phase, Phase.updateRequired, reason: '最低版本還是 9.9.9');

    state.fake.offline = true;
    await state.recheckUpdate(force: true);
    expect(state.phase, Phase.updateRequired, reason: '連不上就留在原地');

    state.fake
      ..offline = false
      ..min = '0.0.0';
    await state.recheckUpdate();
    expect(state.phase, Phase.updateRequired, reason: '30 秒內回到前景不重問');
    state.now = state.now.add(AppState.updateRecheckMinGap);
    await state.recheckUpdate();
    expect(state.phase, Phase.locked, reason: '夠新了：重新 boot（這裡沒登入過，所以到登入畫面）');
    expect(state.requiredVersion, isNull);
  });

  test('在背景時不問；回到前景就問', () async {
    final state = MinState()..requireUpdate('9.9.9');
    state.fake.min = null;
    state.setForeground(false);
    await state.recheckUpdate(force: true);
    expect(state.fake.pings, 0);
    state.setForeground(true);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(state.phase, isNot(Phase.updateRequired));
  });

  testWidgets('停在「需要更新」的畫面：每 5 分鐘自己問一次', (tester) async {
    final state = MinState()..requireUpdate('9.9.9');
    await tester.pumpWidget(AppScope(state: state, child: const MaterialApp(home: UpdateRequiredScreen())));
    expect(state.fake.pings, 0, reason: '一進來不馬上問');
    await tester.pump(AppState.updateRecheckInterval);
    expect(state.fake.pings, 1);
    await tester.pump(AppState.updateRecheckInterval);
    expect(state.fake.pings, 2);
    expect(state.phase, Phase.updateRequired);
  });
}

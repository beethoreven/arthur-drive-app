import 'package:arthur_drive/arthur_drive.dart';
import 'package:arthur_drive_app/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

/// 不連網路的用戶端：offline 時 ping 丟 OfflineException，否則回一個正常的服務。
class PingClient extends UserClient {
  PingClient() : super(baseUrl: Uri.parse('http://127.0.0.1:9'), userAgent: 'test');

  bool offline = true;
  int pings = 0;

  @override
  Future<ServiceInfo> ping() async {
    pings++;
    if (offline) throw OfflineException(OfflineReason.network);
    return const ServiceInfo(version: '1.4.0', googleClientId: null, loginReady: true);
  }
}

class TestState extends AppState {
  final PingClient fake = PingClient();
  DateTime now = DateTime.utc(2026, 12, 17, 3);

  TestState() {
    clock = () => now;
  }

  @override
  PingClient get client => fake;
}

/// 停在離線畫面時，跟網頁一樣隔一段時間自己再試；App 在背景時不試。
void main() {
  final now = DateTime.utc(2026, 12, 17, 3);

  test('退避：15 秒、30 秒、1 分、2 分，之後每 5 分鐘', () {
    expect([for (var i = 0; i < 7; i++) AppState.offlineRetryDelay(i, null, now).inSeconds],
        [15, 30, 60, 120, 300, 300, 300]);
  });

  test('下一個清醒時段比退避早開始：等到開始後 45 秒；太近也至少等 15 秒', () {
    Span window(Duration after) => Span(now.add(after), now.add(after + const Duration(hours: 1)));
    expect(AppState.offlineRetryDelay(4, [window(const Duration(minutes: 2))], now), const Duration(minutes: 2, seconds: 45));
    expect(AppState.offlineRetryDelay(0, [window(const Duration(minutes: 2))], now), const Duration(seconds: 15),
        reason: '退避比較早就照退避');
    expect(AppState.offlineRetryDelay(4, [window(const Duration(seconds: -100))], now), const Duration(minutes: 5),
        reason: '已經在時段裡：照退避');
    expect(AppState.offlineRetryDelay(4, [window(const Duration(seconds: 1))], now), const Duration(seconds: 46));
  });

  testWidgets('離線畫面：時間到自己試，連上了就繼續（這裡沒登入過，所以到登入畫面）', (tester) async {
    final state = TestState();
    await state.boot();
    expect(state.phase, Phase.offline);
    expect(state.fake.pings, 1);
    expect(state.offlineRetryAt, now.add(const Duration(seconds: 15)));

    await tester.pump(const Duration(seconds: 15));
    expect(state.fake.pings, 2, reason: '15 秒後自己試一次');
    expect(state.phase, Phase.offline, reason: '試的時候不會閃成「連線中」');

    state.fake.offline = false;
    await tester.pump(const Duration(seconds: 30));
    expect(state.phase, Phase.locked);
    expect(state.offlineRetryAt, isNull, reason: '連上了就不再排重試');
    await tester.pump(const Duration(minutes: 10));
    expect(state.fake.pings, 4, reason: '重試的 ping 加上 boot 的 ping，之後不再試');
  });

  testWidgets('在背景時不試；回到前景時到期了就馬上試', (tester) async {
    final state = TestState();
    await state.boot();
    state.setForeground(false);
    await tester.pump(const Duration(seconds: 20));
    expect(state.fake.pings, 1, reason: '背景時時間到了也不試');

    state.setForeground(true);
    expect(state.fake.pings, 1, reason: '還沒到期（時鐘沒動）就不試');
    state.now = state.now.add(const Duration(seconds: 20));
    state.setForeground(false);
    state.fake.offline = false;
    state.setForeground(true);
    await tester.pump();
    expect(state.fake.pings, greaterThan(1));
    expect(state.phase, Phase.locked);
  });

  testWidgets('按「重試」連上了：排好的自動重試取消', (tester) async {
    final state = TestState();
    await state.boot();
    expect(state.offlineRetryAt, isNotNull);
    state.fake.offline = false;
    await state.boot();
    expect(state.phase, Phase.locked);
    expect(state.offlineRetryAt, isNull);
    final before = state.fake.pings;
    await tester.pump(const Duration(minutes: 10));
    expect(state.fake.pings, before);
  });
}

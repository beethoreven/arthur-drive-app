import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:arthur_drive/arthur_drive.dart';
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'config.dart';
import 'screens/browser_screen.dart';
import 'screens/login_screen.dart';
import 'screens/spaces_screen.dart';
import 'screens/status_screen.dart';
import 'services/background.dart';
import 'services/updates.dart';
import 'widgets/common.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadAppVersion();
  await Background.instance.init();
  final state = AppState();
  runApp(ArthurDriveApp(state: state));
  unawaited(state.init());
}

class ArthurDriveApp extends StatelessWidget {
  const ArthurDriveApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2F6FB5);
    return AppScope(
      state: state,
      child: MaterialApp(
        title: '阿舍雲端硬碟',
        navigatorKey: rootNavigatorKey,
        scaffoldMessengerKey: rootMessengerKey,
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'TW'),
        supportedLocales: const [Locale('zh', 'TW'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
        darkTheme: ThemeData(colorSchemeSeed: seed, useMaterial3: true, brightness: Brightness.dark),
        home: const RootScreen(),
      ),
    );
  }
}

/// 照 App 的狀態切換畫面：連線中、要登入、問題、可以用了（首頁）。
class RootScreen extends StatefulWidget {
  const RootScreen({super.key});

  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> with WidgetsBindingObserver {
  StreamSubscription<DriveRoute>? _routes;
  StreamSubscription<Uri>? _links;
  bool _checkedUpdate = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _listen());
  }

  void _listen() {
    final state = AppScope.of(context, listen: false);
    _routes = state.routes.listen(_openRoute);
    if (isAndroid) {
      // 在手機上點了阿舍雲的網址（App Links）：打開那個位置。
      final appLinks = AppLinks();
      _links = appLinks.uriLinkStream.listen((uri) => state.openRoute(DriveRoute.fromUri(uri)));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    final state = AppScope.of(context, listen: false);
    if (lifecycle == AppLifecycleState.resumed) {
      // 回到前景：排隊等著的傳輸現在就試一次；停在離線畫面時，到了重試的時間也馬上試。
      if (state.hasQueue) state.queue.retryNow();
      state.setForeground(true);
    } else if (lifecycle == AppLifecycleState.hidden || lifecycle == AppLifecycleState.paused) {
      // 看不到了（Android 退到背景、桌面版縮小或收起來）：離線重試先停。只是失去焦點（inactive）不算，
      // 桌面版開在旁邊的視窗照樣要自己連上。
      state.setForeground(false);
    }
  }

  Future<void> _openRoute(DriveRoute route) async {
    final state = AppScope.of(context, listen: false);
    final navigator = Navigator.of(context);
    navigator.popUntil((r) => r.isFirst);
    var target = route;
    if (!route.isLink && (route.item != null || (route.space != null && !state.spaces.any((s) => s.id == route.space)))) {
      try {
        final resolved = await state.resolve(route);
        if (resolved == null) {
          if (mounted) showSnack(context, AppState.itemNotFound, error: true);
          return;
        }
        target = resolved;
      } on Object catch (e) {
        if (mounted) showSnack(context, state.describe(e), error: true);
        return;
      }
    }
    Space? spaceOf() => state.spaces.where((s) => s.id == (target.isLink ? 'link' : target.space)).firstOrNull;
    var space = spaceOf();
    if (space == null && !target.isLink) {
      // App 開著之後才分享給這個人的：空間清單是登入時拿的，先重新拿一次。
      try {
        await state.refreshSpaces();
      } on Object catch (e) {
        if (mounted) showSnack(context, state.describe(e), error: true);
        return;
      }
      space = spaceOf();
    }
    if (!mounted) return;
    if (space == null) {
      showSnack(context, AppState.itemNotFound, error: true);
      return;
    }
    final opened = space;
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => BrowserScreen(space: opened, path: target.path))));
  }

  Future<void> _checkUpdate() async {
    if (_checkedUpdate) return;
    _checkedUpdate = true;
    final update = await checkForUpdate();
    if (update == null || !mounted) return;
    await showUpdateDialog(context, update);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _routes?.cancel();
    _links?.cancel();
    super.dispose();
  }

  Phase? _shownPhase;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.phase == Phase.ready) WidgetsBinding.instance.addPostFrameCallback((_) => _checkUpdate());
    if ((state.phase == Phase.locked || state.phase == Phase.updateRequired) && _shownPhase != state.phase) {
      // 登入失效或要更新：那個畫面是這一頁本身，疊在上面的資料夾與對話框（例如「正在刪除」）要收掉，不然會蓋住它。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      });
    }
    _shownPhase = state.phase;
    return switch (state.phase) {
      Phase.starting => const StatusScreen.loading(),
      Phase.locked => const LoginScreen(),
      Phase.offline => const StatusScreen.offline(),
      Phase.problem => const StatusScreen.problem(),
      Phase.ready => const SpacesScreen(),
      Phase.updateRequired => const UpdateRequiredScreen(),
    };
  }
}

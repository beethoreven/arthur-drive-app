import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../config.dart';
import '../services/updates.dart';
import '../widgets/common.dart';
import '../widgets/update_download.dart';

/// 連線中、不在線上、有問題（連結失效、沒有權限、公開入口關閉）時的整頁畫面。
class StatusScreen extends StatelessWidget {
  const StatusScreen.loading({super.key}) : kind = Phase.starting;
  const StatusScreen.offline({super.key}) : kind = Phase.offline;
  const StatusScreen.problem({super.key}) : kind = Phase.problem;

  final Phase kind;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    Widget body;
    switch (kind) {
      case Phase.starting:
        body = const Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('連線中…'),
        ]);
      case Phase.offline:
        body = Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.cloud_off, size: 64, color: theme.colorScheme.outline),
          const SizedBox(height: 16),
          Text('阿舍雲現在不在線上', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(offlineHint(state), textAlign: TextAlign.center),
          const SizedBox(height: 4),
          const Text('會自己隔一段時間再試；連上了就會繼續。', textAlign: TextAlign.center),
          const SizedBox(height: 24),
          FilledButton.icon(onPressed: state.boot, icon: const Icon(Icons.refresh), label: const Text('重試')),
        ]);
      default:
        body = Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.error_outline, size: 64, color: theme.colorScheme.error),
          const SizedBox(height: 16),
          Text(state.problem ?? '發生了問題', textAlign: TextAlign.center),
          const SizedBox(height: 24),
          Wrap(spacing: 12, children: [
            FilledButton.icon(onPressed: state.boot, icon: const Icon(Icons.refresh), label: const Text('重試')),
            if (state.linkCode != null)
              OutlinedButton(onPressed: state.leaveLink, child: const Text('回到我的帳號')),
            if (state.session != null)
              OutlinedButton(onPressed: state.signOut, child: const Text('換一個帳號登入')),
          ]),
        ]);
    }
    return Scaffold(body: SafeArea(child: Center(child: Padding(padding: const EdgeInsets.all(24), child: body))));
  }
}

/// 服務要求的最低版本比這個 App 新：只能下載新版，不能返回、不能繼續用。
class UpdateRequiredScreen extends StatefulWidget {
  const UpdateRequiredScreen({super.key});

  @override
  State<UpdateRequiredScreen> createState() => _UpdateRequiredScreenState();
}

class _UpdateRequiredScreenState extends State<UpdateRequiredScreen> {
  bool _opening = false;

  /// 每隔一段時間問一次服務的最低版本（擁有者降下來了就自己恢復；App 在背景時 recheckUpdate 不問）。
  Timer? _recheck;

  @override
  void initState() {
    super.initState();
    _recheck = Timer.periodic(AppState.updateRecheckInterval, (_) {
      if (mounted) unawaited(AppScope.of(context, listen: false).recheckUpdate(force: true));
    });
  }

  @override
  void dispose() {
    _recheck?.cancel();
    super.dispose();
  }

  Future<void> _download() async {
    setState(() => _opening = true);
    try {
      final update = await requiredUpdate();
      if (mounted) await installUpdate(context, update);
    } on Object catch (e) {
      if (mounted) showSnack(context, '打不開下載頁：$e', error: true);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final min = state.requiredVersion;
    return PopScope(
      // 返回鍵（Android）也不能離開這一頁回到清單。
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.system_update, size: 64, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
                Text('需要更新', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  '這個 App 是 $appVersion 版，阿舍雲要求${min == null ? '更新的版本' : ' $min 以上'}才能使用。\n請下載新版安裝，裝好後再打開。',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _opening ? null : _download,
                  icon: const Icon(Icons.download),
                  label: const Text('下載新版'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

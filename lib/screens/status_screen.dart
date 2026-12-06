import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../widgets/common.dart';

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

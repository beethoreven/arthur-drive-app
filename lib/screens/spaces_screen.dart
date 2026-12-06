import 'package:material_ui/material_ui.dart';

import '../widgets/common.dart';
import 'account_screen.dart';
import 'browser_screen.dart';
import 'transfers_screen.dart';

/// 首頁：跟網頁一樣，列出看得到的東西（擁有者是整個雲端硬碟；被分享的人是每一筆分享；經由連結是那個連結）。
/// 只有一個時直接打開它。
class SpacesScreen extends StatelessWidget {
  const SpacesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final spaces = state.spaces;
    if (spaces.length == 1) return BrowserScreen(space: spaces.single, path: '', isRoot: true);
    return Scaffold(
      appBar: AppBar(
        title: const Text('阿舍雲端硬碟'),
        actions: const [TransfersButton(), AccountButton()],
      ),
      body: Column(
        children: [
          OfflineBanner(onRetry: state.boot),
          Expanded(
            child: spaces.isEmpty
                ? const Center(child: Text('目前沒有分享給你的東西'))
                : RefreshIndicator(
                    onRefresh: state.boot,
                    child: ListView(
                      children: [
                        for (final space in spaces)
                          ListTile(
                            leading: Icon(space.isFile ? Icons.insert_drive_file_outlined : Icons.folder_shared_outlined),
                            title: Text(space.name),
                            subtitle: Text('權限：${space.role.label}'),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(builder: (_) => BrowserScreen(space: space, path: '')),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

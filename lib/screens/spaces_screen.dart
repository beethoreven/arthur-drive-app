import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../widgets/common.dart';
import 'account_screen.dart';
import 'browser_screen.dart';
import 'transfers_screen.dart';

/// 首頁「阿舍雲端硬碟」：擁有者直接是整個雲端硬碟；經由連結打開的直接是那一項（不能往上）；
/// 被分享的人一律先看到這一層，分享給他的項目列在底下（路徑顯示成「阿舍雲端硬碟 / 遺囑」）。
class SpacesScreen extends StatelessWidget {
  const SpacesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final spaces = state.spaces;
    if (spaces.length == 1 && (spaces.single.id == 'drive' || spaces.single.id == 'link')) {
      return BrowserScreen(space: spaces.single, path: '', isRoot: true);
    }
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text(driveRootName),
        actions: const [TransfersButton(), AccountButton(), SizedBox(width: 8)],
      ),
      body: Column(
        children: [
          OfflineBanner(onRetry: state.boot),
          const UploadProgressStrip(),
          Expanded(
            child: spaces.isEmpty
                ? const Center(child: Text('目前沒有分享給你的東西'))
                : Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120 + 32),
                      child: RefreshIndicator(
                        onRefresh: state.boot,
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                          children: [
                            Container(
                              decoration: BoxDecoration(
                                border: Border.all(color: theme.colorScheme.outlineVariant),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(children: [
                                for (var i = 0; i < spaces.length; i++) ...[
                                  if (i > 0) Divider(height: 1, thickness: 1, color: theme.colorScheme.outlineVariant),
                                  _SpaceRow(
                                    icon: spaces[i].isFile ? Icons.insert_drive_file_outlined : Icons.folder_shared_outlined,
                                    name: spaces[i].name,
                                    detail: '權限：${spaces[i].role.label}',
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute<void>(builder: (_) => BrowserScreen(space: spaces[i], path: '')),
                                    ),
                                  ),
                                ],
                              ]),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _SpaceRow extends StatelessWidget {
  const _SpaceRow({required this.icon, required this.name, required this.detail, required this.onTap});
  final IconData icon;
  final String name;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 50),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(children: [
            Icon(icon, size: 24, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, overflow: TextOverflow.ellipsis),
                Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
      ),
    );
  }
}

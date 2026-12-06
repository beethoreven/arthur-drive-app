import 'dart:io';

import 'package:arthur_drive/arthur_drive.dart' show describeError;
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../services/files.dart';
import '../services/updates.dart';
import '../widgets/common.dart';

class AccountButton extends StatelessWidget {
  const AccountButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: '帳號',
        icon: const Icon(Icons.account_circle_outlined),
        onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AccountScreen())),
      );
}

/// 帳號與 App 的資訊：登入的帳號、登出、版本、檢查新版、網頁與隱私權政策。
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('帳號')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(state.email ?? (state.link != null ? '經由公開連結（沒有登入）' : '沒有登入')),
            subtitle: Text(state.isOwner ? '擁有者' : (state.link != null ? '經由連結' : '被分享的人')),
          ),
          if (state.linkCode != null)
            ListTile(
              leading: const Icon(Icons.link_off),
              title: const Text('離開這個連結'),
              onTap: () {
                Navigator.popUntil(context, (r) => r.isFirst);
                state.leaveLink();
              },
            ),
          if (state.session != null)
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('登出'),
              onTap: () async {
                if (!await confirm(context, '登出', '要登出 ${state.session!.email} 嗎？')) return;
                if (context.mounted) Navigator.popUntil(context, (r) => r.isFirst);
                await state.signOut();
              },
            ),
          if (state.session != null)
            ListTile(
              leading: const Icon(Icons.devices_other),
              title: const Text('登出所有裝置'),
              subtitle: const Text('手機掉了、在別人的電腦登入過時用'),
              onTap: () async {
                if (!await confirm(
                  context,
                  '登出所有裝置',
                  '這個帳號在每一台電腦、手機、App 上的登入都會失效，包括這裡；之後要用時再登入一次就好。',
                  ok: '全部登出',
                  destructive: true,
                )) {
                  return;
                }
                try {
                  await state.signOutEverywhere();
                } on Object catch (e) {
                  if (context.mounted) showSnack(context, '沒有登出：${describeError(e)}', error: true);
                  return;
                }
                if (context.mounted) Navigator.popUntil(context, (r) => r.isFirst);
              },
            ),
          const Divider(),
          if (Platform.isMacOS)
            // 沙盒回傳的是容器裡的路徑（指向真正的「下載項目」的捷徑），直接寫名稱比較看得懂。
            const ListTile(leading: Icon(Icons.folder_outlined), title: Text('下載到'), subtitle: Text('「下載項目」資料夾'))
          else if (isDesktop)
            FutureBuilder<String>(
              future: downloadFolder(chosen: state.downloadDir),
              builder: (context, snapshot) => ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: const Text('下載到'),
                subtitle: Text(snapshot.data ?? ''),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (state.downloadDir != null)
                    TextButton(onPressed: () => state.setDownloadDir(null), child: const Text('改回「下載」')),
                  TextButton(
                    onPressed: () async {
                      final chosen = await chooseDownloadFolder();
                      if (chosen != null) await state.setDownloadDir(chosen);
                    },
                    child: const Text('更換…'),
                  ),
                ]),
              ),
            )
          else
            const ListTile(leading: Icon(Icons.folder_outlined), title: Text('下載到'), subtitle: Text('「下載」裡的「阿舍雲」資料夾')),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('版本'),
            subtitle: Text('阿舍雲端硬碟 $appVersion（$platformKey）${state.info == null ? '' : '・阿舍雲服務 ${state.info!.version}'}'),
          ),
          ListTile(
            leading: const Icon(Icons.system_update_outlined),
            title: const Text('檢查新版'),
            onTap: () async {
              final update = await checkForUpdate();
              if (!context.mounted) return;
              if (update == null) {
                showSnack(context, '已經是最新版');
              } else {
                await showUpdateDialog(context, update);
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.public),
            title: const Text('打開阿舍雲網頁'),
            onTap: () => openWebPage(Uri.parse(webUrl)),
          ),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('隱私權政策'),
            onTap: () => openWebPage(Uri.parse('${webUrl}privacy.html')),
          ),
        ],
      ),
    );
  }
}

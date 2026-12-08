/// 上傳的批次：建空資料夾、逐檔問服務有沒有同名的、問使用者要不要覆蓋、排進傳輸佇列。
///
/// 不綁在畫面上：檢查到一半離開那一頁，整批照樣排完（詢問與提示用 App 最上層的導覽）。
library;

import 'dart:async';
import 'dart:io';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../widgets/common.dart';
import 'files.dart';

/// 正在檢查同名檔案的那一批：檢查了幾個／總共幾個。
class UploadCheckProgress {
  const UploadCheckProgress(this.done, this.total);
  final int done;
  final int total;
}

class Uploads extends ChangeNotifier {
  Uploads(this.state);
  final AppState state;

  /// 不是 null＝有一批正在檢查同名檔案（這時不收新的一批）。
  UploadCheckProgress? checking;

  /// 上方進度條算的這一批：還有上傳沒結束時，看過的上傳都算進分母；全部結束後清掉。
  /// 放在這裡而不是各頁自己記，換頁、回上一頁看到的都是同一批。
  final Set<String> stripBatch = {};

  bool get busy => checking != null;

  /// 上傳一批到 space 的 folder。onFoldersMade：建了空資料夾（那一頁可以重新讀清單）；
  /// onQueued：排進佇列的上傳（那一頁等它們傳完再重新讀）。那一頁已經關了也沒關係。
  Future<void> run({
    required Space space,
    required String folder,
    required UploadBatch batch,
    VoidCallback? onFoldersMade,
    void Function(Set<String> ids)? onQueued,
    String? Function(String localPath)? accessFor,
  }) async {
    if (busy) {
      showRootSnack('上一批還在檢查同名的檔案，等它好了再加。', error: true);
      return;
    }
    // 開始時就記下身分：檢查與詢問要花一段時間，中途換了帳號或打開了別的連結，
    // 剩下的不能排成新的身分（也不能用新身分的連結）。
    final client = state.client;
    final identity = state.identity;
    final link = state.linkCode;
    final account = state.transferAccount;
    bool identityChanged() => state.identity != identity;
    void reportIdentityChanged(int queued) => showRootSnack(
          '中途登入失效、換了帳號或打開了別的連結，這一批沒有排完${queued > 0 ? '（已排 $queued 個，照傳）' : ''}：要上傳請重新加入。',
          error: true,
        );
    checking = UploadCheckProgress(0, batch.files.length);
    notifyListeners();
    try {
      var foldersMade = 0;
      for (final dir in batch.emptyDirs) {
        if (identityChanged()) {
          reportIdentityChanged(0);
          return;
        }
        try {
          await client.mkdir(space.id, joinPath(folder, dir));
          foldersMade++;
        } on Object catch (e) {
          if (e is OfflineException) state.reportOffline(e);
          showRootSnack('建不了資料夾「$dir」：${state.describe(e)}', error: true);
          return;
        }
      }
      if (foldersMade > 0) onFoldersMade?.call();

      // 同名的檢查：幾個一起問，不要一個等一個；畫面上顯示檢查到第幾個。
      final exists = List<bool>.filled(batch.files.length, false);
      var next = 0, done = 0;
      Future<void> worker() async {
        while (next < batch.files.length && !identityChanged()) {
          final i = next++;
          final item = batch.files[i];
          try {
            final size = await File(item.localPath).length();
            exists[i] = await client.uploadCheck(space.id, joinPath(folder, item.relativePath), size);
          } on ArthurDriveException catch (e) {
            // 權限、大小、類型被拒絕的：照樣排進去，傳的時候會顯示原因；同名的資料夾也一樣。
            if (e.code == 'exists') exists[i] = true;
          } on Object {
            // 連不上或讀不到本機檔案：排進去，由傳輸佇列處理（連不上會等，讀不到會顯示原因）。
          }
          done++;
          checking = UploadCheckProgress(done, batch.files.length);
          notifyListeners();
        }
      }

      await Future.wait([for (var w = 0; w < 6; w++) worker()]);
      // 沒檢查完（中途身分不對，例如登入失效時）也停：沒檢查過的不知道有沒有同名的。
      if (identityChanged() || done < batch.files.length) {
        reportIdentityChanged(0);
        return;
      }

      bool? rememberOverwrite;
      final added = <String>{};
      // 選到（或拖進來）的每個資料夾一個批次：服務把那個資料夾的上傳記成一筆。
      final batches = <String, Batch>{};
      Batch? batchOf(String relativePath) {
        final top = topFolderOf(relativePath);
        return top == null ? null : batches.putIfAbsent(top, () => Batch.create(joinPath(folder, top)));
      }
      var skipped = 0, cancelledFrom = -1;
      final clashCount = exists.where((e) => e).length;
      var asked = 0;
      for (var i = 0; i < batch.files.length; i++) {
        final item = batch.files[i];
        var overwrite = false;
        String? skip;
        bool? choice;
        if (exists[i]) {
          asked++;
          choice = rememberOverwrite;
          if (choice == null) {
            final answer = await _askOverwrite(item.relativePath, more: clashCount - asked);
            if (answer == null) {
              // 取消：已經排進去的照傳，剩下的不排。
              cancelledFrom = i;
              break;
            }
            choice = answer.overwrite;
            if (answer.remember) rememberOverwrite = choice;
          }
        }
        if (identityChanged()) {
          reportIdentityChanged(added.length);
          if (added.isNotEmpty) onQueued?.call(added);
          return;
        }
        if (choice != null) {
          if (choice) {
            overwrite = true;
          } else {
            skip = '已略過（有同名的檔案）';
            skipped++;
          }
        }
        final job = state.queue.addUpload(
          space: space.id,
          spaceName: space.name,
          remotePath: joinPath(folder, item.relativePath),
          localPath: item.localPath,
          link: link,
          account: account,
          overwrite: overwrite,
          skipped: skip,
          localAccess: accessFor?.call(item.localPath),
          batch: batchOf(item.relativePath),
        );
        if (skip == null) added.add(job.id);
      }
      final parts = <String>[
        if (cancelledFrom >= 0) '已排 ${added.length} 個，其餘 ${batch.files.length - cancelledFrom} 個取消'
        else if (added.isNotEmpty) '已加入上傳：${added.length} 個檔案',
        if (skipped > 0) '略過 $skipped 個同名的檔案',
        if (foldersMade > 0) '建了 $foldersMade 個資料夾',
        if (batch.unreadable > 0) '有 ${batch.unreadable} 個資料夾讀不到，已跳過',
      ];
      if (parts.isNotEmpty) showRootSnack(parts.join('・'), error: batch.unreadable > 0);
      if (added.isNotEmpty) onQueued?.call(added);
    } finally {
      checking = null;
      notifyListeners();
    }
  }

  Future<({bool overwrite, bool remember})?> _askOverwrite(String path, {required int more}) async {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return null;
    var remember = false;
    return showDialog<({bool overwrite, bool remember})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('已經有同名的檔案'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('「$path」已經在了。要覆蓋嗎？（舊的會進垃圾桶，擁有者可以救回）'),
            if (more > 0)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: remember,
                onChanged: (v) => setLocal(() => remember = v ?? false),
                title: Text('之後同名的檔案都這樣處理（還有 $more 個）'),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消（已排的照傳）')),
            TextButton(onPressed: () => Navigator.pop(context, (overwrite: false, remember: remember)), child: const Text('略過')),
            FilledButton(onPressed: () => Navigator.pop(context, (overwrite: true, remember: remember)), child: const Text('覆蓋')),
          ],
        ),
      ),
    );
  }
}

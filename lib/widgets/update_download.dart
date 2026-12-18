/// 「下載新版」：version.json 有 SHA-256 而且網址可信時，App 自己下載、驗過才打開安裝檔；
/// 否則（舊的網頁、網址不是我們的 GitHub Release）照舊交給瀏覽器。
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../services/background.dart';
import '../services/installer.dart';
import '../services/updates.dart';
import 'common.dart';

/// 下載並安裝 [update]。
Future<void> installUpdate(BuildContext context, UpdateInfo update) async {
  if (!update.verified) {
    await openWebPage(update.url);
    return;
  }
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => UpdateDownloadDialog(update: update),
  );
}

enum _Stage { downloading, opening, failed, mismatch, cannotOpen }

class UpdateDownloadDialog extends StatefulWidget {
  const UpdateDownloadDialog({
    super.key,
    required this.update,
    this.fetch = httpFetch,
    this.folder,
    this.open,
    this.quitAfterOpen,
    this.quit,
  });
  final UpdateInfo update;

  /// 測試換成假的來源、資料夾與「打開」。
  final InstallerFetch fetch;
  final Directory? folder;
  final Future<String?> Function(File file)? open;

  /// 打開安裝程式後要不要結束 App（預設只有 Windows 要），以及怎麼結束（預設 [Background.quit]）。
  /// 測試要換掉：真的結束的話，整個測試行程也跟著結束（Windows 上 flutter test 曾因此跑不完）。
  final bool? quitAfterOpen;
  final void Function()? quit;

  @override
  State<UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

class _UpdateDownloadDialogState extends State<UpdateDownloadDialog> {
  _Stage _stage = _Stage.downloading;
  InstallerCancel? _cancel;
  int _done = 0;
  int? _total;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    final cancel = _cancel = InstallerCancel();
    setState(() {
      _stage = _Stage.downloading;
      _done = 0;
      _total = null;
      _error = null;
    });
    final update = widget.update;
    var lastShown = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      final file = await downloadVerifiedInstaller(
        url: update.url,
        sha256Hex: update.sha256!,
        folder: widget.folder ?? await installerFolder(),
        fileName: installerFileName(update.url, _fallbackName()),
        fetch: widget.fetch,
        cancel: cancel,
        onProgress: (done, total) {
          // 最多每 100 毫秒重畫一次。
          final now = DateTime.now();
          if (done != total && now.difference(lastShown) < const Duration(milliseconds: 100)) return;
          lastShown = now;
          if (mounted) {
            setState(() {
              _done = done;
              _total = total;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() => _stage = _Stage.opening);
      final problem = await (widget.open ?? openInstaller)(file);
      if (!mounted) return;
      if (problem != null) {
        setState(() {
          _stage = _Stage.cannotOpen;
          _error = problem;
        });
        return;
      }
      if (widget.quitAfterOpen ?? Platform.isWindows) {
        // 安裝程式要換掉 App 的檔案：App 自己結束（按 X 只會收到系統匣，安裝程式關不掉它）。
        // 先把傳輸佇列存好，更新後的 App 接著傳。
        try {
          final state = AppScope.of(context, listen: false);
          if (state.hasQueue) await state.queue.stop();
        } on Object {
          // 存不了也照樣結束：佇列平常就隨時在存。
        }
        (widget.quit ?? Background.instance.quit)();
        return;
      }
      Navigator.of(context).pop();
      if (Platform.isMacOS) {
        showRootSnack('安裝檔已經打開：結束阿舍雲端硬碟後，把新版拖進「應用程式」取代舊版。');
      }
    } on InstallerCancelled {
      // 按了取消：對話框已經關了。
    } on InstallerMismatch {
      if (mounted) setState(() => _stage = _Stage.mismatch);
    } on InstallerDownloadFailed catch (e) {
      if (mounted) {
        setState(() {
          _stage = _Stage.failed;
          _error = e.message;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _stage = _Stage.failed;
          _error = '$e';
        });
      }
    }
  }

  String _fallbackName() => 'ArthurDrive-App-${widget.update.version}$_platformExtension';

  static String get _platformExtension => Platform.isAndroid
      ? '.apk'
      : Platform.isWindows
          ? '.exe'
          : Platform.isMacOS
              ? '.dmg'
              : '';

  void _close() {
    _cancel?.cancel();
    Navigator.of(context).pop();
  }

  void _openPage(Uri url) {
    Navigator.of(context).pop();
    unawaited(openWebPage(url));
  }

  String _size(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final version = widget.update.version.isEmpty ? '新版' : '新版 ${widget.update.version}';
    switch (_stage) {
      case _Stage.downloading:
      case _Stage.opening:
        final total = _total;
        final fraction = total != null && total > 0 ? (_done / total).clamp(0.0, 1.0) : null;
        return AlertDialog(
          title: Text('正在下載$version'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            LinearProgressIndicator(value: _stage == _Stage.opening ? null : fraction),
            const SizedBox(height: 12),
            Text(_stage == _Stage.opening
                ? '下載好了，檢查過跟公布的一樣，正在打開安裝檔…'
                : total == null
                    ? _size(_done)
                    : '${_size(_done)}／${_size(total)}（${((fraction ?? 0) * 100).floor()}%）'),
          ]),
          actions: [
            if (_stage == _Stage.downloading) TextButton(onPressed: _close, child: const Text('取消')),
          ],
        );
      case _Stage.mismatch:
        return AlertDialog(
          title: const Text('沒有打開安裝檔'),
          content: const Text('下載的安裝檔跟公布的不一樣，沒有打開。\n\n檔案已經刪掉。請到網站的下載頁確認，或稍後再試。'),
          actions: [
            TextButton(onPressed: _close, child: const Text('關閉')),
            FilledButton(onPressed: () => _openPage(downloadPage), child: const Text('打開網站下載頁')),
          ],
        );
      case _Stage.failed:
        return AlertDialog(
          title: const Text('下載失敗'),
          content: Text('${_error ?? '下載失敗'}。\n可以再試一次，或改用瀏覽器下載。'),
          actions: [
            TextButton(onPressed: _close, child: const Text('關閉')),
            TextButton(onPressed: () => _openPage(widget.update.url), child: const Text('用瀏覽器下載')),
            FilledButton(onPressed: _start, child: const Text('重試')),
          ],
        );
      case _Stage.cannotOpen:
        return AlertDialog(
          title: const Text('打不開安裝檔'),
          content: Text('${_error ?? '打不開安裝檔'}。\n請改用網站的下載頁下載安裝。'),
          actions: [
            TextButton(onPressed: _close, child: const Text('關閉')),
            FilledButton(onPressed: () => _openPage(downloadPage), child: const Text('打開網站下載頁')),
          ],
        );
    }
  }
}

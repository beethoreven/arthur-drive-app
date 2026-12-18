import 'dart:async';
import 'dart:io';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../services/updates.dart';
import 'update_download.dart';

/// 讓畫面拿到 [AppState]（狀態改變時重畫）。
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context, {bool listen = true}) {
    final scope = listen
        ? context.dependOnInheritedWidgetOfExactType<AppScope>()
        : context.getInheritedWidgetOfExactType<AppScope>();
    return scope!.notifier!;
  }
}

/// App 唯一的導覽與提示：不綁在某一頁的動作（例如離開那一頁之後才問同名、才說結果）用這兩個。
final rootNavigatorKey = GlobalKey<NavigatorState>();
final rootMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// 不靠某一頁的 context 顯示提示（那一頁可能已經關了）。
void showRootSnack(String message, {bool error = false}) {
  final messenger = rootMessengerKey.currentState;
  final context = rootNavigatorKey.currentContext;
  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(SnackBar(
    content: Text(message),
    backgroundColor: error && context != null ? Theme.of(context).colorScheme.error : null,
    behavior: SnackBarBehavior.floating,
  ));
}

void showSnack(BuildContext context, String message, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(SnackBar(
    content: Text(message),
    backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    behavior: SnackBarBehavior.floating,
  ));
}

/// 執行一個會連到阿舍雲的動作：連不上時顯示「不在線上」的橫幅，其他錯誤顯示服務給的原因。
Future<T?> guarded<T>(BuildContext context, Future<T> Function() action) async {
  final state = AppScope.of(context, listen: false);
  try {
    final result = await action();
    state.clearOffline();
    return result;
  } on OfflineException catch (e) {
    state.reportOffline(e);
    if (context.mounted) showSnack(context, state.describe(e), error: true);
  } on ArthurDriveException catch (e) {
    if (context.mounted) showSnack(context, describeError(e), error: true);
  } on ArgumentError catch (e) {
    if (context.mounted) showSnack(context, '${e.message}', error: true);
  }
  return null;
}

Future<bool> confirm(BuildContext context, String title, String message,
    {String ok = '確定', bool destructive = false}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
        FilledButton(
          style: destructive ? FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error) : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return result ?? false;
}

Future<String?> askText(BuildContext context, String title,
    {String initial = '', String hint = '', String? Function(String)? validate}) async {
  final controller = TextEditingController(text: initial);
  String? error;
  final dot = initial.lastIndexOf('.');
  controller.selection = TextSelection(baseOffset: 0, extentOffset: dot > 0 ? dot : initial.length);
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        void submit() {
          final value = controller.text.trim();
          final problem = validate?.call(value);
          if (problem != null) {
            setState(() => error = problem);
            return;
          }
          Navigator.pop(context, value);
        }

        return AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(hintText: hint, errorText: error),
            onSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
            FilledButton(onPressed: submit, child: const Text('確定')),
          ],
        );
      },
    ),
  );
}

Future<void> showUpdateDialog(BuildContext context, UpdateInfo update) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: !update.required,
    builder: (context) => AlertDialog(
      title: Text(update.required ? '要更新才能繼續使用' : '有新版 ${update.version}'),
      content: Text(!update.direct
          ? '${update.required ? '這一版太舊了。' : ''}請到網站下載新版。'
          : update.verified
              ? '${update.required ? '這一版太舊了。' : ''}按「下載新版」，App 會下載新版 ${update.version}、檢查過跟公布的一樣再打開安裝。'
              : update.required
                  ? '這一版太舊了，請下載新版 ${update.version}。'
                  : '可以到網頁下載新版。這一版沒有自動更新，下載後照網頁上的說明安裝就好。'),
      actions: [
        if (!update.required) TextButton(onPressed: () => Navigator.pop(context), child: const Text('之後再說')),
        FilledButton(
          onPressed: () => installUpdate(context, update),
          child: Text(!update.direct ? '打開下載頁' : update.verified ? '下載新版' : '去下載'),
        ),
      ],
    ),
  );
}

/// 不在線上的橫幅：下一次什麼時候再試、現在重試。正在傳檔案時等不到回應，改說回應太慢。
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key, required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.offline == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.errorContainer,
      child: ListTile(
        dense: true,
        leading: Icon(state.offlineSlow ? Icons.hourglass_top : Icons.cloud_off, color: scheme.onErrorContainer),
        title: Text(state.offlineSlow ? '阿舍雲現在回應太慢' : '阿舍雲現在不在線上',
            style: TextStyle(color: scheme.onErrorContainer)),
        subtitle: Text(state.offlineSlow ? '可能正在傳大檔案，佔滿了連線；等一下再試。' : offlineHint(state),
            style: TextStyle(color: scheme.onErrorContainer)),
        trailing: TextButton(onPressed: onRetry, child: const Text('重試')),
      ),
    );
  }
}

String offlineHint(AppState state) {
  final next = nextWindow(DateTime.now().toUtc(), state.schedule?.windows);
  if (next != null && next.start.isAfter(DateTime.now().toUtc())) {
    return '電腦可能在睡覺；下一個清醒時段 ${formatTime(next.start.toLocal())} 開始。';
  }
  return '電腦可能睡著了或沒有連上網路，等一下再試。';
}

String formatTime(DateTime t) {
  final now = DateTime.now();
  final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return '今天 $hm';
  final tomorrow = now.add(const Duration(days: 1));
  if (t.year == tomorrow.year && t.month == tomorrow.month && t.day == tomorrow.day) return '明天 $hm';
  return '${t.month}/${t.day} $hm';
}

String formatDate(DateTime? t) {
  if (t == null) return '';
  final local = t.toLocal();
  final now = DateTime.now();
  final hm = '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  if (local.year == now.year && local.month == now.month && local.day == now.day) return '今天 $hm';
  if (local.year == now.year) return '${local.month}/${local.day} $hm';
  return '${local.year}/${local.month}/${local.day}';
}

IconData iconFor(Entry entry) {
  if (entry.isDir) return Icons.folder;
  switch (entry.preview) {
    case PreviewKind.image:
      return Icons.image_outlined;
    case PreviewKind.pdf:
      return Icons.picture_as_pdf_outlined;
    case PreviewKind.audio:
      return Icons.audiotrack_outlined;
    case PreviewKind.video:
      return Icons.movie_outlined;
    case PreviewKind.text:
      return Icons.description_outlined;
    case null:
      return Icons.insert_drive_file_outlined;
  }
}

/// 打開阿舍雲網站的頁面。Android 上首頁本身是 App Links 攔的網址，交給外部瀏覽器又會被送回 App，
/// 所以 Android 一律在 App 裡的瀏覽器分頁（Custom Tabs）開；桌面用系統瀏覽器。
Future<void> openWebPage(Uri url) =>
    launchUrl(url, mode: Platform.isAndroid ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication);

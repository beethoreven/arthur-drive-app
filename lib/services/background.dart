/// 傳輸在背景繼續：
/// - Android：有東西在傳時開一個前景服務（通知列顯示「正在傳輸」），App 切到背景也不會被系統停掉。
/// - Windows／Mac：關掉視窗時如果還在傳，縮到系統匣（Mac 是選單列）繼續傳，傳完才真的結束。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:tray_manager/tray_manager.dart' as tray;
import 'package:window_manager/window_manager.dart' as win;

class Background {
  Background._();
  static final instance = Background._();

  bool _active = false;
  bool _hidden = false;
  bool _quitWhenDone = false;
  bool _serviceRunning = false;
  bool _allowClose = false;
  win.Window? _window;
  tray.TrayIcon? _tray;

  /// 視窗被縮到系統匣、還在傳時，畫面上要顯示的事（例如「傳完會自動結束」）。
  final ValueNotifier<bool> inTray = ValueNotifier(false);

  bool get active => _active;

  Future<void> init() async {
    if (Platform.isAndroid) {
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'transfers',
          channelName: '傳輸',
          channelDescription: '上傳與下載進行中',
          onlyAlertOnce: true,
        ),
        iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
    }
    if (Platform.isWindows || Platform.isMacOS) {
      final window = win.WindowManager.instance.getCurrent();
      _window = window;
      window?.addListener((event) {
        if (event is win.WindowCloseRequestedEvent && !_allowClose) {
          event.request.cancel();
          unawaited(_onCloseRequested());
        }
      });
    }
  }

  /// 佇列每次變化時呼叫。
  void setActive(bool active, {int count = 0}) {
    if (_active == active && !active) return;
    _active = active;
    if (Platform.isAndroid && (active != _androidActive || count != _androidCount)) {
      // 進度每 200 毫秒就會呼叫一次：件數沒變就不更新通知；前一次還沒做完時接在它後面，不重複啟動服務。
      _androidActive = active;
      _androidCount = count;
      _androidChain = _androidChain.then((_) => _android(active, count));
    }
    if (!active && _quitWhenDone) _quit();
  }

  bool _androidActive = false;
  int _androidCount = -1;
  Future<void> _androidChain = Future<void>.value();

  Future<void> _android(bool active, int count) async {
    try {
      if (active && !_serviceRunning) {
        final permission = await FlutterForegroundTask.checkNotificationPermission();
        if (permission != NotificationPermission.granted) {
          await FlutterForegroundTask.requestNotificationPermission();
        }
        await FlutterForegroundTask.startService(
          serviceId: 7421,
          serviceTypes: [ForegroundServiceTypes.dataSync],
          notificationTitle: '阿舍雲端硬碟',
          notificationText: '正在傳輸 $count 個檔案',
          callback: startTransferTask,
        );
        _serviceRunning = true;
      } else if (active && _serviceRunning) {
        await FlutterForegroundTask.updateService(notificationText: '正在傳輸 $count 個檔案');
      } else if (!active && _serviceRunning) {
        await FlutterForegroundTask.stopService();
        _serviceRunning = false;
      }
    } on Object catch (e) {
      debugPrint('前景服務：$e');
    }
  }

  // ------------------------------------------------------------ 桌面

  Future<void> _onCloseRequested() async {
    if (!_active) {
      _quit();
      return;
    }
    // 還在傳：縮到系統匣，傳完自動結束。
    _quitWhenDone = true;
    _hidden = true;
    inTray.value = true;
    _showTray();
    _window?.hide();
  }

  void _showTray() {
    if (_tray != null) return;
    final icon = tray.TrayIcon.create();
    if (icon == null) return;
    icon.icon = tray.ImageAsset.fromAsset('assets/tray.png');
    icon.setTooltip('阿舍雲端硬碟：正在傳輸，傳完會自動結束');
    final menu = tray.Menu.create();
    if (menu != null) {
      final show = tray.MenuItem.createWithLabelAndType('打開阿舍雲端硬碟', tray.MenuItemType.normal);
      final quit = tray.MenuItem.createWithLabelAndType('停止傳輸並結束', tray.MenuItemType.normal);
      show?.addListener((e) {
        if (e is tray.MenuItemClickedEvent) _show();
      });
      quit?.addListener((e) {
        if (e is tray.MenuItemClickedEvent) _quit();
      });
      if (show != null) menu.addItem(show);
      menu.addSeparator();
      if (quit != null) menu.addItem(quit);
      icon.setContextMenu(menu);
      icon.setContextMenuTrigger(tray.ContextMenuTrigger.rightClicked);
    }
    icon.addListener((e) {
      if (e is tray.TrayIconClickedEvent) _show();
    });
    icon.setVisible(true);
    _tray = icon;
  }

  void _hideTray() {
    _tray?.setVisible(false);
    _tray?.dispose();
    _tray = null;
  }

  void _show() {
    if (!_hidden) return;
    _hidden = false;
    _quitWhenDone = false;
    inTray.value = false;
    _window?.show();
    _window?.focus();
    _hideTray();
  }

  void _quit() {
    if (!(Platform.isWindows || Platform.isMacOS)) return;
    _hideTray();
    _allowClose = true;
    if (_window?.close() != true) exit(0);
  }
}

/// 前景服務本身不做事（傳輸由 App 的佇列做），只是讓系統知道 App 正在傳輸、不要停掉它。
@pragma('vm:entry-point')
void startTransferTask() {
  FlutterForegroundTask.setTaskHandler(_IdleHandler());
}

class _IdleHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

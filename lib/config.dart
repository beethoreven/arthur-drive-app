/// 建置時決定的設定（可以用 --dart-define 換掉）。
library;

import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';

/// 阿舍雲公開入口的網址（跟網頁的 config.js 同一個）。
const apiBase = String.fromEnvironment('API_BASE', defaultValue: 'https://arthur-drive.tail8461b4.ts.net');

/// 網頁的網址：分享與連結的網址都是它加上 #…；也是下載頁與版本資訊的位置。
const webUrl = String.fromEnvironment('WEB_URL', defaultValue: 'https://arthur-drive.github.io/arthur-drive-web/');

/// Windows 與 Mac 版登入用的 Google OAuth 用戶端（「桌面應用程式」類型）。
/// 桌面用戶端的 client secret 本來就放在程式裡，不算秘密（Google 的說明：桌面程式是公開用戶端）。
const desktopClientId = String.fromEnvironment('DESKTOP_CLIENT_ID');
const desktopClientSecret = String.fromEnvironment('DESKTOP_CLIENT_SECRET');

/// App 的版本：啟動時從安裝好的 App 讀（來源是 pubspec.yaml 的 version），只有一份。
String appVersion = '0.0.0';

Future<void> loadAppVersion() async {
  try {
    appVersion = (await PackageInfo.fromPlatform()).version;
  } on Object {
    // 讀不到時維持 0.0.0：檢查新版會一直提示更新，不會讓人卡在舊版。
  }
}

bool get isDesktop => Platform.isWindows || Platform.isMacOS || Platform.isLinux;
bool get isAndroid => Platform.isAndroid;

/// 版本資訊與下載頁用的平台名稱（一開始就照平台分，見網頁的 version.json）。
String get platformKey {
  if (Platform.isAndroid) return 'android';
  if (Platform.isWindows) return 'windows';
  if (Platform.isMacOS) return 'macos';
  if (Platform.isIOS) return 'ios';
  return 'other';
}

/// 送給服務的 User-Agent：服務照它在活動紀錄標出「App（Android）」等。
String get userAgent {
  final os = switch (platformKey) {
    'android' => 'Android',
    'windows' => 'Windows',
    'macos' => 'macOS',
    'ios' => 'iOS',
    _ => 'Other',
  };
  final version = Platform.operatingSystemVersion.replaceAll(RegExp(r'[()\r\n]'), ' ').trim();
  return 'ArthurDriveApp/$appVersion ($os ${version.length > 60 ? version.substring(0, 60) : version})';
}

/// 最上面一層的名稱：擁有者的雲端硬碟、被分享的人的首頁、連結的路徑都從這裡開始。
const driveRootName = '阿舍雲端硬碟';

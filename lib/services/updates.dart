/// 檢查有沒有新版：讀網頁上的 version.json（照平台分開寫）。沒簽章的 App 不能靜默更新，只提示去下載。
///
/// version.json 的格式：
/// {"android": {"version": "1.4.0", "url": "…/releases/download/v1.4.0/ArthurDrive-App-1.4.0.apk", "min": "0.4.0",
///   "sha256": "<安裝檔的 SHA-256，64 個小寫十六進位>"}, "windows": {…}, "macos": {…}}
/// min：比它舊的版本提示一定要更新。
/// sha256：有它而且網址可信時，App 自己下載安裝檔、比對 SHA-256 相符才打開（見 installer.dart 與
/// widgets/update_download.dart）；沒有（舊的網頁）就照舊交給瀏覽器下載。真正擋住舊版的是服務設的最低版本（ping 的 min_app_version、其他請求回 426），
/// 見 [AppState] 的 updateRequired。
library;

import 'dart:convert';
import 'dart:io';

import '../config.dart';

/// 只接受從這裡下載的安裝檔（version.json 被改掉也不會帶使用者去下載別處的檔案）。
const trustedReleasePrefix = 'https://github.com/beethoreven/arthur-drive-app/releases/';

/// version.json 給的下載網址可以直接下載嗎：要是 [trustedReleasePrefix] 開頭的 https 網址（沒有帳號密碼、沒有別的埠）。
Uri? trustedDownload(Object? value) {
  if (value is! String || !value.startsWith(trustedReleasePrefix)) return null;
  final url = Uri.tryParse(value);
  if (url == null || url.scheme != 'https' || url.host != 'github.com' || url.userInfo.isNotEmpty || url.hasPort) return null;
  if (!url.path.startsWith('/beethoreven/arthur-drive-app/releases/') || url.path.contains('..')) return null;
  return url;
}

/// version.json 的 sha256：64 個十六進位（大寫也接受，一律轉成小寫）；格式不對回 null（當成沒有）。
String? parseSha256(Object? value) {
  if (value is! String || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) return null;
  return value.toLowerCase();
}

/// 網站的下載頁（網址不可信、下載的檔案不對時改打開它）。
Uri get downloadPage => Uri.parse('${webUrl}download.html');

class UpdateInfo {
  const UpdateInfo({required this.version, required this.url, required this.required, this.direct = true, this.sha256});
  final String version;

  /// direct：安裝檔的下載網址；不是的話是網站的下載頁。
  final Uri url;

  /// version.json 的下載網址不是我們的 GitHub Release：不直接下載，改打開網站的下載頁。
  final bool direct;

  /// 目前的版本太舊，一定要更新。
  final bool required;

  /// 安裝檔的 SHA-256（只有 [direct] 時才有）。有的話 App 自己下載、驗過才打開；null＝交給瀏覽器。
  final String? sha256;

  /// App 自己下載並驗證（否則交給瀏覽器）。
  bool get verified => direct && sha256 != null;
}

/// 從 version.json 這個平台的那一段整理出下載的目標（[required] 由呼叫的人決定）。查不到下載網址就是網站的下載頁。
UpdateInfo updateTarget(Map? entry, {required bool required}) {
  final download = trustedDownload(entry?['url']);
  final version = entry?['version'];
  return UpdateInfo(
    version: version is String ? version : '',
    url: download ?? downloadPage,
    direct: download != null,
    required: required,
    sha256: download == null ? null : parseSha256(entry?['sha256']),
  );
}

/// 有沒有比 [current] 新的版本：有回傳 [UpdateInfo]，沒有或格式不對回 null。
UpdateInfo? newerUpdate(Map? entry, String current) {
  if (entry == null || entry['version'] is! String) return null;
  final latest = entry['version'] as String;
  if (compareVersions(latest, current) <= 0) return null;
  final min = entry['min'] is String ? entry['min'] as String : null;
  return updateTarget(entry, required: min != null && compareVersions(current, min) < 0);
}

/// version.json 裡這個平台的那一段；查不到回 null。
Future<Map?> _platformEntry() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client.getUrl(Uri.parse('${webUrl}version.json'));
    final response = await request.close().timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;
    final data = jsonDecode(await response.transform(utf8.decoder).join()) as Map;
    final entry = data[platformKey];
    return entry is Map ? entry : null;
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// 服務要求更新時（版本低於最低版本）按「下載新版」要下載什麼：version.json 這個平台的安裝檔，
/// 查不到或不是我們的 GitHub Release 就打開網站的下載頁。
Future<UpdateInfo> requiredUpdate() async => updateTarget(await _platformEntry(), required: true);

/// 有新版回傳 [UpdateInfo]，沒有或查不到回 null（查不到不打擾使用者）。
Future<UpdateInfo?> checkForUpdate() async {
  try {
    return newerUpdate(await _platformEntry(), appVersion);
  } on Object {
    return null;
  }
}

/// 比較 1.2.3 這種版本號（忽略 + 後面的建置編號）。
int compareVersions(String a, String b) {
  List<int> parts(String v) => v.split('+').first.split('.').map((p) => int.tryParse(p) ?? 0).toList();
  final x = parts(a);
  final y = parts(b);
  for (var i = 0; i < 3; i++) {
    final p = i < x.length ? x[i] : 0;
    final q = i < y.length ? y[i] : 0;
    if (p != q) return p.compareTo(q);
  }
  return 0;
}

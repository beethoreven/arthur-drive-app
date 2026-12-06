/// 檢查有沒有新版：讀網頁上的 version.json（照平台分開寫）。沒簽章的 App 不能靜默更新，只提示去下載。
///
/// version.json 的格式：
/// {"android": {"version": "0.4.0", "url": "…/releases/latest/download/ArthurDrive-App.apk", "min": "0.4.0"}, "windows": {…}, "macos": {…}}
/// min：比它舊的版本一定要更新（例如服務的 API 改了）。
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

class UpdateInfo {
  const UpdateInfo({required this.version, required this.url, required this.required, this.direct = true});
  final String version;

  /// direct：安裝檔的下載網址；不是的話是網站的下載頁。
  final Uri url;

  /// version.json 的下載網址不是我們的 GitHub Release：不直接下載，改打開網站的下載頁。
  final bool direct;

  /// 目前的版本太舊，一定要更新。
  final bool required;
}

/// 有新版回傳 [UpdateInfo]，沒有或查不到回 null（查不到不打擾使用者）。
Future<UpdateInfo?> checkForUpdate() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client.getUrl(Uri.parse('${webUrl}version.json'));
    final response = await request.close().timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;
    final data = jsonDecode(await response.transform(utf8.decoder).join()) as Map;
    final entry = data[platformKey];
    if (entry is! Map || entry['version'] is! String) return null;
    final latest = entry['version'] as String;
    if (compareVersions(latest, appVersion) <= 0) return null;
    final min = entry['min'] is String ? entry['min'] as String : null;
    final download = trustedDownload(entry['url']);
    return UpdateInfo(
      version: latest,
      url: download ?? Uri.parse('${webUrl}download.html'),
      direct: download != null,
      required: min != null && compareVersions(appVersion, min) < 0,
    );
  } on Object {
    return null;
  } finally {
    client.close(force: true);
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

/// 更新時 App 自己下載安裝檔、比對 version.json 公布的 SHA-256，相符才打開。
///
/// 為什麼：交給瀏覽器下載的話 App 拿不到檔案、沒辦法驗；GitHub Release 上的安裝檔萬一被換掉（例如 token 外流），
/// 使用者照樣會裝。SHA-256 公布在網頁的 version.json：只有在網頁的 repo 跟 App 的 Release 用不同的憑證保護時，
/// 才擋得住「只有其中一邊被改」；兩邊都被改還是騙得過。
///
/// - 下載到暫存資料夾裡這一次專用的子資料夾（Android 是 App 自己的快取，不放進「下載」），先寫 `.part`，
///   寫完、長度對、SHA-256 相符才改成正式的檔名；失敗、取消、不符都刪掉。
/// - 上一次留下的（安裝程式還在讀所以沒刪的）在下一次下載開始時清掉。
/// - 連線有逾時，下載中每一段資料之間也有逾時（大檔案不設總時間上限）；可以取消。
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

/// 下載中斷、連不上、逾時（可以重試）。
class InstallerDownloadFailed implements Exception {
  InstallerDownloadFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 下載完整，但 SHA-256 跟 version.json 公布的不一樣：不打開。
class InstallerMismatch implements Exception {
  InstallerMismatch(this.expected, this.actual);
  final String expected;
  final String actual;
  @override
  String toString() => '下載的安裝檔跟公布的不一樣（$actual，公布的是 $expected）';
}

/// 使用者按了取消。
class InstallerCancelled implements Exception {
  const InstallerCancelled();
}

/// 下載的內容：資料與長度（伺服器沒說長度是 null）。
class InstallerBody {
  InstallerBody(this.bytes, this.length);
  final Stream<List<int>> bytes;
  final int? length;
}

/// 取消用：[cancel] 之後下載停下來（[onCancel] 由下載來源設定，例如強制關掉連線）。
class InstallerCancel {
  bool _cancelled = false;
  void Function()? onCancel;
  bool get isCancelled => _cancelled;
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    onCancel?.call();
  }
}

/// 從 [url] 取得安裝檔的來源（測試換成假的，不連網路）。
typedef InstallerFetch = Future<InstallerBody> Function(Uri url, InstallerCancel cancel);

/// 連線的逾時、兩段資料之間最多等多久。
const installerConnectTimeout = Duration(seconds: 15);
const installerIdleTimeout = Duration(seconds: 30);

/// 真正的下載：HttpClient（GitHub 的下載網址會轉址到存檔案的主機，HttpClient 會跟著走）。
Future<InstallerBody> httpFetch(Uri url, InstallerCancel cancel) async {
  final client = HttpClient()
    ..connectionTimeout = installerConnectTimeout
    ..idleTimeout = installerIdleTimeout;
  cancel.onCancel = () => client.close(force: true);
  try {
    final request = await client.getUrl(url).timeout(installerConnectTimeout);
    final response = await request.close().timeout(installerConnectTimeout);
    if (response.statusCode != 200) {
      throw InstallerDownloadFailed('下載失敗（HTTP ${response.statusCode}）');
    }
    final length = response.contentLength >= 0 ? response.contentLength : null;
    final bytes = response.timeout(installerIdleTimeout).transform(
          StreamTransformer<List<int>, List<int>>.fromHandlers(handleError: (error, stack, sink) {
            client.close(force: true);
            sink.addError(error, stack);
          }, handleDone: (sink) {
            client.close();
            sink.close();
          }),
        );
    return InstallerBody(bytes, length);
  } on Object {
    client.close(force: true);
    rethrow;
  }
}

/// 下載並驗證。成功回傳驗過的安裝檔（檔名是 [fileName]）；失敗丟 [InstallerDownloadFailed]、
/// [InstallerMismatch] 或 [InstallerCancelled]，`.part` 一定刪掉。
///
/// [folder] 是放更新檔的資料夾（整個屬於這個功能：開始時會清掉上次留下的）。
Future<File> downloadVerifiedInstaller({
  required Uri url,
  required String sha256Hex,
  required Directory folder,
  required String fileName,
  InstallerFetch fetch = httpFetch,
  InstallerCancel? cancel,
  void Function(int done, int? total)? onProgress,
}) async {
  final token = cancel ?? InstallerCancel();
  await _sweep(folder);
  final attempt = Directory('${folder.path}${Platform.pathSeparator}${_attemptName()}');
  await attempt.create(recursive: true);
  final part = File('${attempt.path}${Platform.pathSeparator}$fileName.part');
  final digestSink = _DigestSink();
  final hasher = sha256.startChunkedConversion(digestSink);
  IOSink? out;
  var done = 0;
  int? total;
  try {
    if (token.isCancelled) throw const InstallerCancelled();
    final InstallerBody body;
    try {
      body = await fetch(url, token);
    } on InstallerDownloadFailed {
      rethrow;
    } on Object catch (e) {
      if (token.isCancelled) throw const InstallerCancelled();
      throw InstallerDownloadFailed(_describe(e));
    }
    total = body.length;
    out = part.openWrite();
    onProgress?.call(0, total);
    try {
      await for (final chunk in body.bytes) {
        if (token.isCancelled) throw const InstallerCancelled();
        out.add(chunk);
        hasher.add(chunk);
        done += chunk.length;
        onProgress?.call(done, total);
      }
      await out.flush();
    } on InstallerCancelled {
      rethrow;
    } on Object catch (e) {
      if (token.isCancelled) throw const InstallerCancelled();
      throw InstallerDownloadFailed(_describe(e));
    } finally {
      await out.close();
      out = null;
    }
    if (token.isCancelled) throw const InstallerCancelled();
    if (total != null && done != total) {
      // 少了一段（連線斷掉）：是網路的問題，不是檔案被換掉，可以重試。
      throw InstallerDownloadFailed('下載不完整（收到 $done／$total 位元組）');
    }
    hasher.close();
    final actual = digestSink.value.toString();
    if (actual != sha256Hex.toLowerCase()) throw InstallerMismatch(sha256Hex.toLowerCase(), actual);
    return await part.rename('${attempt.path}${Platform.pathSeparator}$fileName');
  } on Object {
    try {
      await out?.close();
    } on Object {
      // 已經關了
    }
    await _deleteQuietly(attempt);
    rethrow;
  }
}

/// 打開驗過的安裝檔。成功回 null，打不開回原因（呼叫的人改打開網站的下載頁）。
/// Windows 成功後呼叫的人要讓 App 自己結束，安裝程式才換得掉 App 的檔案。
Future<String?> openInstaller(File file) async {
  try {
    if (Platform.isAndroid) {
      // open_filex 用自己的 FileProvider 把 App 快取裡的檔案交給系統的安裝程式；
      // 要 AndroidManifest 的 REQUEST_INSTALL_PACKAGES（第一次會請使用者允許「安裝不明應用程式」）。
      final result = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
      return result.type == ResultType.done ? null : result.message;
    }
    if (Platform.isWindows) {
      // 不等它結束：安裝程式要等 App 關掉才換得了檔案。
      await Process.start(file.path, const [], mode: ProcessStartMode.detached);
      return null;
    }
    if (Platform.isMacOS) {
      // 沙盒裡的 App 也能用 open 交給 Finder 掛載 dmg（下載好的檔案也是這樣打開，見 files.dart 的 openLocal）。
      final result = await Process.run('open', [file.path]);
      return result.exitCode == 0 ? null : '打不開安裝檔（${result.stderr.toString().trim()}）';
    }
    return '這個平台不能自動安裝';
  } on Object catch (e) {
    return '打不開安裝檔：$e';
  }
}

/// 放更新檔的資料夾：系統的暫存資料夾（Android 是 App 自己的快取；Mac 是沙盒容器裡的）。
Future<Directory> installerFolder() async {
  final temp = await getTemporaryDirectory();
  return Directory('${temp.path}${Platform.pathSeparator}ArthurDriveApp-update');
}

/// 網址最後一段當檔名（只留安全的字元）：Windows 的安裝程式、Mac 掛上來的磁碟都看得到它。
String installerFileName(Uri url, String fallback) {
  final last = url.pathSegments.isEmpty ? '' : url.pathSegments.last;
  final safe = last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return safe.isEmpty || safe.startsWith('.') ? fallback : safe;
}

final _random = Random();

String _attemptName() =>
    'attempt-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_random.nextInt(1 << 32).toRadixString(36)}';

/// 清掉上一次留下的（安裝程式還在用的刪不掉，下次再清）。
Future<void> _sweep(Directory folder) async {
  if (!await folder.exists()) return;
  try {
    await for (final entity in folder.list()) {
      await _deleteQuietly(entity);
    }
  } on FileSystemException {
    // 列不出來就算了
  }
}

Future<void> _deleteQuietly(FileSystemEntity entity) async {
  try {
    await entity.delete(recursive: true);
  } on FileSystemException {
    // 刪不掉（Windows 上安裝程式還開著）：下次再清。
  }
}

String _describe(Object e) => switch (e) {
      TimeoutException() => '下載逾時，網路可能不穩',
      SocketException() => '連不上下載的網站（${e.message}）',
      HttpException() => '下載中斷（${e.message}）',
      _ => '下載失敗：$e',
    };

class _DigestSink implements Sink<Digest> {
  Digest? _value;
  Digest get value => _value!;
  @override
  void add(Digest data) => _value = data;
  @override
  void close() {}
}

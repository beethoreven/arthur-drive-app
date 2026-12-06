/// 本機的檔案：選要上傳的檔案與資料夾、決定下載存到哪裡、打開下載好的檔案。
library;

import 'dart:io';

import 'package:arthur_drive/arthur_drive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

/// 要上傳的一個檔案：本機的位置與要放在空間裡的位置（相對於目前的資料夾）。
class PickedUpload {
  const PickedUpload(this.localPath, this.relativePath);
  final String localPath;
  final String relativePath;
}

/// 選檔案（可以多選）。Android 選到的是 content:// 的檔案：先複製到 App 自己的暫存區，
/// 上傳時才能從斷點接著讀（續傳要能重新打開同一個檔案）。
Future<List<PickedUpload>> pickFiles() async {
  final files = await FilePicker.pickFiles(dialogTitle: '選擇要上傳的檔案');
  final picked = <PickedUpload>[];
  for (final file in files) {
    final path = file.path ?? await _copyToCache(file);
    picked.add(PickedUpload(path, normalizeName(file.name)));
  }
  return picked;
}

/// 要上傳的一批：檔案，加上沒有任何檔案的資料夾（這些要另外建，跟網頁一樣）。
class UploadBatch {
  const UploadBatch(this.files, [this.emptyDirs = const []]);
  final List<PickedUpload> files;

  /// 相對於目前資料夾的路徑，上層一定排在下層前面。
  final List<String> emptyDirs;

  bool get isEmpty => files.isEmpty && emptyDirs.isEmpty;
}

/// 選一個資料夾，連同裡面所有的檔案一起上傳（保留資料夾結構）。只有桌面版（Android 讀不到選到的資料夾的路徑）。
Future<UploadBatch> pickFolder() async {
  final uri = await FilePicker.pickDirectory(dialogTitle: '選擇要上傳的資料夾');
  if (uri == null || uri.scheme != 'file') return const UploadBatch([]);
  return collectLocal([uri.toFilePath()]);
}

/// 本機的檔案與資料夾（拖進視窗的、選到的資料夾）整理成一批：檔案放在目前的資料夾，
/// 資料夾保留結構（「資料夾名稱/子資料夾/檔名」）。阿舍雲放不下的名稱跳過。
Future<UploadBatch> collectLocal(List<String> paths) async {
  final files = <PickedUpload>[];
  final dirs = <String>{};
  final withFiles = <String>{};
  for (final path in paths) {
    if (await FileSystemEntity.isDirectory(path)) {
      final root = Directory(path);
      final rootName = normalizeName(root.uri.pathSegments.where((s) => s.isNotEmpty).last);
      if (checkName(rootName) != null) continue;
      dirs.add(rootName);
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        final relative = entity.path.substring(root.path.length).replaceAll('\\', '/').replaceAll(RegExp(r'^/+'), '');
        final segments = relative.split('/').map(normalizeName).toList();
        if (segments.any((s) => checkName(s) != null)) continue;
        final full = [rootName, ...segments].join('/');
        if (entity is Directory) {
          dirs.add(full);
        } else if (entity is File) {
          files.add(PickedUpload(entity.path, full));
          final parts = full.split('/');
          for (var i = 1; i < parts.length; i++) {
            withFiles.add(parts.sublist(0, i).join('/'));
          }
        }
      }
    } else if (await FileSystemEntity.isFile(path)) {
      final name = normalizeName(File(path).uri.pathSegments.last);
      if (checkName(name) == null) files.add(PickedUpload(path, name));
    }
  }
  // 有檔案的資料夾，上傳時服務會順便建；底下沒有任何檔案的才另外建（上層先建）。
  final empty = dirs.where((d) => !withFiles.contains(d)).toList()
    ..sort((a, b) => '/'.allMatches(a).length.compareTo('/'.allMatches(b).length));
  return UploadBatch(files, empty);
}

Future<String> _copyToCache(PlatformFile file) async {
  final cache = await getApplicationCacheDirectory();
  final folder = Directory('${cache.path}${Platform.pathSeparator}uploads${Platform.pathSeparator}'
      '${DateTime.now().microsecondsSinceEpoch}');
  await folder.create(recursive: true);
  final target = File('${folder.path}${Platform.pathSeparator}${file.name}');
  final sink = target.openWrite();
  await sink.addStream(file.readAsByteStream());
  await sink.close();
  return target.path;
}

/// 清掉已經傳完的暫存複本（Android 選檔時複製的）。
Future<void> cleanUploadCache(Set<String> stillNeeded) async {
  final cache = await getApplicationCacheDirectory();
  final folder = Directory('${cache.path}${Platform.pathSeparator}uploads');
  if (!await folder.exists()) return;
  await for (final entity in folder.list(recursive: true)) {
    if (entity is File && !stillNeeded.contains(entity.path)) {
      try {
        await entity.delete();
      } on FileSystemException {
        // 下次再清
      }
    }
  }
}

/// 下載的檔案放哪裡：
/// - Android：「下載」裡的「阿舍雲」資料夾（檔案管理員看得到）。
/// - 桌面：使用者在帳號頁選的資料夾，沒選過就是「下載」資料夾。
Future<String> downloadFolder({String? chosen}) async {
  if (Platform.isAndroid) {
    final dir = Directory('/storage/emulated/0/Download/阿舍雲');
    try {
      await dir.create(recursive: true);
      return dir.path;
    } on FileSystemException {
      final fallback = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      return fallback.path;
    }
  }
  // Mac 的沙盒裡，自己選的資料夾在 App 重開後就沒有權限（要 security-scoped bookmark），所以 Mac 一律用「下載項目」。
  if (chosen != null && !Platform.isMacOS) return chosen;
  final downloads = await getDownloadsDirectory();
  return (downloads ?? await getApplicationDocumentsDirectory()).path;
}

/// 桌面：讓使用者選下載的資料夾。
Future<String?> chooseDownloadFolder() async {
  final uri = await FilePicker.pickDirectory(dialogTitle: '下載到哪個資料夾');
  return uri != null && uri.scheme == 'file' ? uri.toFilePath() : null;
}

/// 同名的檔案已經在了：加上「 (2)」「 (3)」。
Future<String> uniquePath(String folder, String name) async {
  final sep = Platform.pathSeparator;
  var candidate = '$folder$sep$name';
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  var n = 2;
  while (await File(candidate).exists() || await File('$candidate.part').exists()) {
    candidate = '$folder$sep$stem ($n)$ext';
    n++;
  }
  return candidate;
}

/// 用系統預設的程式打開（下載好的檔案）。
Future<String?> openLocal(String path) async {
  final result = await OpenFilex.open(path);
  return result.type == ResultType.done ? null : result.message;
}

/// 預覽用的暫存檔（音樂播放要檔案）。
Future<File> previewCacheFile(String name) async {
  final cache = await getApplicationCacheDirectory();
  final folder = Directory('${cache.path}${Platform.pathSeparator}preview');
  await folder.create(recursive: true);
  return File('${folder.path}${Platform.pathSeparator}$name');
}

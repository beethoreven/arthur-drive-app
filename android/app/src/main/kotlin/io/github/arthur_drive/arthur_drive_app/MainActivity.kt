package io.github.arthur_drive.arthur_drive_app

import android.media.MediaScannerConnection
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 下載好的檔案是 Dart 直接寫進「下載/阿舍雲」的，Android 的媒體資料庫不知道，相簿就看不到。
        // 寫好之後請系統掃描一次，圖片、影片就會出現在相簿的「阿舍雲」裡（見 lib/services/media_scan.dart）。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "arthur_drive/media").setMethodCallHandler { call, result ->
            if (call.method == "scan") {
                val paths = call.argument<List<String>>("paths").orEmpty()
                if (paths.isNotEmpty()) {
                    MediaScannerConnection.scanFile(applicationContext, paths.toTypedArray(), null, null)
                }
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }
}

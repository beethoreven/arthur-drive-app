import 'package:arthur_drive_app/services/updates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('版本比較照數字，不照文字', () {
    expect(compareVersions('0.10.0', '0.9.1'), greaterThan(0));
    expect(compareVersions('1.0.0', '1.0.0'), 0);
    expect(compareVersions('1.0', '1.0.1'), lessThan(0));
    expect(compareVersions('0.1.0+3', '0.1.0'), 0);
  });

  test('自動更新只接受我們 GitHub Release 的下載網址', () {
    const ok = 'https://github.com/beethoreven/arthur-drive-app/releases/latest/download/ArthurDrive-App.apk';
    expect(trustedDownload(ok), Uri.parse(ok));
    for (final bad in [
      'https://github.com/someone/arthur-drive-app/releases/latest/download/x.apk',
      'http://github.com/beethoreven/arthur-drive-app/releases/latest/download/x.apk',
      'https://github.com.evil.example/beethoreven/arthur-drive-app/releases/x.apk',
      'https://github.com/beethoreven/arthur-drive-app/releases/../../../evil/x.apk',
      'https://example.com/x.apk',
      '',
      null,
      42,
    ]) {
      expect(trustedDownload(bad), isNull, reason: '$bad');
    }
  });
}

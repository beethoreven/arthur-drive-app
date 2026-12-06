import 'package:arthur_drive_app/widgets/search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('位置從搜尋的起點算，起點那一層寫「（這裡）」', () {
    expect(locationOf('2026/春/a.txt'), '2026 / 春');
    expect(locationOf('a.txt'), '（這裡）');
    expect(locationOf('2026/春/a.txt', base: '2026'), '春');
    expect(locationOf('2026/a.txt', base: '2026'), '（這裡）');
    expect(locationOf('2026/春/a.txt', prefix: '遺囑'), '遺囑 / 2026 / 春');
    expect(locationOf('a.txt', prefix: '遺囑'), '遺囑');
  });

  test('過濾不分大小寫、轉成 NFC 再比，空的全部符合', () {
    expect(nameMatches('Report.PDF', 'report'), isTrue);
    expect(nameMatches('café.txt', 'café'), isTrue);
    expect(nameMatches('相片', '文件'), isFalse);
    expect(nameMatches('任何', '  '), isTrue);
  });
}

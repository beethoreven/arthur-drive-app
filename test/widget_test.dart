import 'package:arthur_drive_app/services/updates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('版本比較照數字，不照文字', () {
    expect(compareVersions('0.10.0', '0.9.1'), greaterThan(0));
    expect(compareVersions('1.0.0', '1.0.0'), 0);
    expect(compareVersions('1.0', '1.0.1'), lessThan(0));
    expect(compareVersions('0.1.0+3', '0.1.0'), 0);
  });
}

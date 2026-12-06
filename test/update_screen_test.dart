import 'package:arthur_drive_app/app_state.dart';
import 'package:arthur_drive_app/screens/status_screen.dart';
import 'package:arthur_drive_app/widgets/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('「需要更新」的畫面按返回鍵關不掉', (tester) async {
    final state = AppState()..requireUpdate('9.9.9');
    expect(state.phase, Phase.updateRequired);
    await tester.pumpWidget(AppScope(state: state, child: const MaterialApp(home: UpdateRequiredScreen())));
    expect(find.text('需要更新'), findsOneWidget);
    expect(find.textContaining('9.9.9 以上'), findsOneWidget);

    final handled = await tester.binding.handlePopRoute();
    await tester.pump();
    expect(handled, isTrue, reason: '返回鍵被這一頁接住，不會關掉 App');
    expect(find.text('需要更新'), findsOneWidget);
  });

  test('要求更新之後不再回到其他畫面（重新連線、登入失效都不換掉）', () async {
    final state = AppState()..requireUpdate('9.9.9');
    await state.boot();
    expect(state.phase, Phase.updateRequired);
  });
}

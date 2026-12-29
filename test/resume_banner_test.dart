import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/ui/widgets/resume_banner.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // 247 = Pixel 6 の縦(幅 411)で、左の列に残る幅
  for (final width in [200.0, 247.0, 359.0, 360.0, 600.0]) {
    testWidgets('中断カード: 幅 $width でも文字が縦に折り返さず、ボタンと重ならない', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: SuspendedGameCard(
                  title: '中断した対局: プレイヤーの卓',
                  subtitle: '12/29 21:34 中断 / 合流待ち: プレイヤー2',
                  onResume: () {},
                  onDiscard: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final title = tester.getRect(find.textContaining('中断した対局'));
      final sub = tester.getRect(find.textContaining('合流待ち'));
      final button = tester.getRect(find.byType(FilledButton));
      expect(title.width, greaterThan(100));
      expect(title.overlaps(button), isFalse);
      expect(sub.overlaps(button), isFalse);
    });
  }
}

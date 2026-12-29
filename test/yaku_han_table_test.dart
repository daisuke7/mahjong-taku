import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/hand.dart';
import 'package:mahjong_taku/engine/tile.dart';
import 'package:mahjong_taku/engine/yaku.dart';
import 'package:mahjong_taku/ui/widgets/guidebook.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart' show t, tiles;

void main() {
  testWidgets('ガイドの役一覧の翻数は、点数計算の表と一致する', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Material(child: SingleChildScrollView(child: YakuListPage())),
      ),
    );
    final texts = [
      for (final w in tester.widgetList<Text>(find.byType(Text))) w.data ?? '',
    ];
    // ガイドでは 2 つの役を 1 行にまとめている
    const merged = {'海底摸月': '海底/河底', '河底撈魚': '海底/河底'};
    for (final MapEntry(key: name, value: (closed, open))
        in yakuHanTable.entries) {
      final shown = merged[name] ?? name;
      final i = texts.indexWhere((x) => x == shown || x.startsWith('$shown('));
      expect(i, isNonNegative, reason: '$name がガイドに無い');
      final heading = texts
          .take(i)
          .lastWhere((x) => RegExp(r'^\d翻$').hasMatch(x));
      expect(heading, '$closed翻', reason: name);
      final note = texts[i + 2];
      expect(note.contains('門前のみ'), open == 0, reason: name);
      expect(
        note.contains('喰い下がり$open翻'),
        open > 0 && open < closed,
        reason: name,
      );
    }
  });

  test('isPinfuWin: 両面だけを平和とし、役牌の雀頭・嵌張・辺張・刻子は除く', () {
    bool pinfu(String hand, String win) => isPinfuWin(
      toCounts(tiles(hand)),
      t(win),
      seatWindTile: windTile(1),
      roundWindTile: windTile(0),
    );
    expect(pinfu('234567m234p67899s', '6s'), isTrue);
    expect(pinfu('234567m234p678s33z', '8s'), isTrue, reason: '客風の雀頭');
    expect(pinfu('234567m234p678s11z', '8s'), isFalse, reason: '場風の雀頭');
    expect(pinfu('234567m234p678s22z', '8s'), isFalse, reason: '自風の雀頭');
    expect(pinfu('234567m234p678s33z', '7s'), isFalse, reason: '嵌張');
    expect(pinfu('234567m234p789s33z', '7s'), isFalse, reason: '辺張');
    expect(pinfu('234567m222p678s33z', '8s'), isFalse, reason: '刻子');
  });
}

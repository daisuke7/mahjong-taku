import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/record/record_engine.dart';
import 'package:mahjong_taku/ui/record_screen.dart';
import 'package:mahjong_taku/ui/widgets/tile_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart' show t, tiles;

/// 手動記録で、同じ牌の5枚目(赤5は2枚目、通常の5は4枚目)を記録できないこと。

RecordEngine _engine({String dora = '1z'}) =>
    RecordEngine(names: const ['A', 'B', 'C', 'D'])..tapDora(t(dora));

/// 全員が [tile] をツモ切りする
void _tsumogiri(RecordEngine e, String tile, int times) {
  for (var i = 0; i < times; i++) {
    e.draw(t(tile));
    e.discard(t(tile), tsumogiri: true);
  }
}

Matcher _refused(String text) => throwsA(
  isA<StateError>().having((e) => e.message, 'message', contains(text)),
);

Future<void> _pump(WidgetTester tester, RecordEngine e) async {
  await tester.binding.setSurfaceSize(const Size(900, 500));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: RecordScreen(engine: e)));
  await tester.pump(const Duration(milliseconds: 300));
}

Finder _palette(String tile) =>
    find.byWidgetPredicate((w) => w is TileWidget && w.tile == t(tile)).last;

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

double _opacity(WidgetTester tester, String tile) => tester
    .widget<Opacity>(
      find.ancestor(of: _palette(tile), matching: find.byType(Opacity)).first,
    )
    .opacity;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('断る', () {
    test('5枚目のツモ。状態は変わらず、別の牌なら続けられる', () {
      final e = _engine();
      _tsumogiri(e, '9m', 4);
      final before = e.events.length;
      expect(() => e.draw(t('9m')), _refused('4枚とも記録済み'));
      expect(e.events, hasLength(before));
      expect(e.phase, 'draw');
      e.draw(t('8m'));
      expect(e.drawnTile, t('8m'));
    });

    test('手に無い5枚目の手出し', () {
      final e = _engine();
      _tsumogiri(e, '9m', 4);
      e.draw(t('1p'));
      expect(() => e.discard(t('9m')), _refused('4枚とも記録済み'));
      expect(e.phase, 'discard');
    });

    test('不明のツモをツモ切りした牌が5枚目(ツモの記録も「?」のまま)', () {
      final e = _engine();
      _tsumogiri(e, '9m', 4);
      e.draw(null);
      expect(() => e.discard(t('9m'), tsumogiri: true), _refused('4枚とも記録済み'));
      expect(e.drawnUnknown, isTrue);
      expect(e.events.last.tile, isNull);
    });

    test('ドラ表示牌も1枚に数える', () {
      final e = _engine(dora: '1m'); // 表示牌は 9m
      _tsumogiri(e, '9m', 3);
      expect(() => e.draw(t('9m')), _refused('4枚とも記録済み'));
    });

    test('赤5は1枚・通常の5は3枚', () {
      final e = _engine();
      _tsumogiri(e, '0p', 1);
      expect(() => e.draw(t('0p')), _refused('赤5'));
      _tsumogiri(e, '5p', 3);
      expect(() => e.draw(t('5p')), _refused('4枚とも記録済み'));
      _tsumogiri(e, '5s', 3);
      expect(() => e.draw(t('5s')), _refused('残りは赤5'));
      e.draw(t('0s'));
    });

    test('鳴き・手牌の写し・後埋め', () {
      final e = _engine();
      _tsumogiri(e, '9m', 2);
      expect(() => e.daiminkan(3), _refused('4枚とも記録済み'));
      e.pon(3);
      expect(() => e.addHandTile(0, t('9m')), _refused('4枚とも記録済み'));

      final f = _engine();
      f.draw(null);
      f.discard(t('1p'));
      _tsumogiri(f, '9m', 4);
      expect(() => f.resolveUnknown(1, t('9m')), _refused('4枚とも記録済み'));
      expect(f.events[1].tile, isNull);
    });

    test('裏ドラ表示牌が5枚目', () {
      final e = _engine();
      e.draw(t('1p'));
      e.discard(t('1p'), tsumogiri: true, riichi: true);
      _tsumogiri(e, '9m', 2);
      e.draw(t('4s'));
      e.discard(t('4s'), tsumogiri: true);
      final hand = tiles('123m456m99m234p23s'); // 14s 待ち。9m は 2+2 で 4 枚
      expect(
        () => e.ronWin(winner: 0, hand13: hand, ura: [t('9m')]),
        _refused('4枚とも記録済み'),
      );
      e.ronWin(winner: 0, hand13: hand, ura: [t('8m')]);
      expect(e.result, isNotNull);
    });
  });

  group('断らない', () {
    test('4枚見えていても、手にある牌は切れる・カンできる', () {
      final e = _engine();
      _tsumogiri(e, '9m', 3);
      _tsumogiri(e, '1p', 1);
      e.addHandTile(0, t('9m'));
      e.draw(t('2p'));
      e.discard(t('9m'));
      final f = _engine();
      f.editHand(0, tiles('999m'));
      f.draw(t('9m'));
      f.selfKan(t('9m'));
      expect(f.seats[0].melds, hasLength(1));
    });

    test('4枚とも見えている牌がドラでも、ドラとして入力できる', () {
      final e = RecordEngine(names: const ['A', 'B', 'C', 'D']);
      e.editHand(0, tiles('9999m'));
      e.tapDora(t('9m')); // 表示牌は 8m
      expect(e.doraIndicators, [t('8m')]);
    });

    test('後から手出しされた牌を、前の「?」のツモに埋められる', () {
      final e = _engine();
      e.draw(null);
      e.discard(t('1p'));
      _tsumogiri(e, '9m', 3);
      e.draw(t('2p'));
      e.discard(t('9m')); // 手出しで4枚目
      e.resolveUnknown(1, t('9m')); // その9mは最初のツモだった
      expect(e.visibleCount(t('9m')), 4);
    });

    test('ドラ表示牌の5は赤かもしれないので、通常の5を3枚記録できる', () {
      final e = _engine(dora: '6p'); // 表示牌は 5p(赤か通常かは記録しない)
      _tsumogiri(e, '5p', 3);
      expect(e.visibleCount(t('5p')), 4);
      expect(() => e.draw(t('0p')), _refused('4枚とも記録済み'));
    });

    test('5枚記録された以前の牌譜も開けて、ほかの「?」を埋められる', () {
      final a = RecKyokuArchive(
        roundWind: 0,
        kyokuNum: 1,
        honba: 0,
        carriedSticks: 0,
        startScores: List.filled(4, 25000),
        events: [
          RecEvent('dora', tile: t('1z')),
          RecEvent('draw', seat: 0),
          RecEvent('discard', seat: 0, tsumogiri: true),
          for (var i = 1; i <= 5; i++) ...[
            RecEvent('draw', seat: i % 4, tile: t('9m')),
            RecEvent('discard', seat: i % 4, tile: t('9m'), tsumogiri: true),
          ],
        ],
      );
      final e = RecordEngine.replay(a, const ['A', 'B', 'C', 'D']);
      expect(e.visibleCount(t('9m')), 5);
      e.resolveUnknown(2, t('1p'));
      expect(e.unknownCounts.marks, 0);
      expect(() => e.addHandTile(0, t('9m')), _refused('4枚とも記録済み'));
    });
  });

  group('画面', () {
    testWidgets('5枚目を押すと理由を出し、記録しない', (tester) async {
      final e = _engine();
      _tsumogiri(e, '9m', 4);
      await _pump(tester, e);
      expect(_opacity(tester, '9m'), lessThan(1));
      await _tap(tester, _palette('9m'));
      expect(e.phase, 'draw');
      expect(find.textContaining('4枚とも記録済み'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('手にある牌は、4枚見えていても灰色にしない', (tester) async {
      final e = _engine();
      _tsumogiri(e, '9m', 3);
      e.draw(t('9m'));
      await _pump(tester, e);
      expect(_opacity(tester, '9m'), 1);
      await _tap(tester, _palette('9m'));
      expect(e.phase, 'draw');
    });

    testWidgets('断られた打牌の後も、リーチの指定は残る', (tester) async {
      final e = _engine();
      _tsumogiri(e, '9m', 4);
      e.draw(t('1p'));
      await _pump(tester, e);
      await _tap(tester, find.text('リーチ'));
      await _tap(tester, _palette('9m'));
      expect(e.phase, 'discard');
      await tester.pump(const Duration(seconds: 3));
      await _tap(tester, _palette('1p'));
      expect(e.seats[0].riichi, isTrue);
    });

    testWidgets('和了の手牌の写しでも、5枚目は入らない', (tester) async {
      final e = _engine();
      _tsumogiri(e, '9m', 3);
      e.draw(t('1p'));
      e.discard(t('1p'), tsumogiri: true);
      await _pump(tester, e);
      await _tap(tester, find.text('ロン'));
      await _tap(tester, find.textContaining('東 A'));
      await _tap(tester, _palette('9m'));
      expect(find.textContaining('あと12枚'), findsOneWidget);
      await _tap(tester, _palette('9m'));
      expect(find.textContaining('あと12枚'), findsOneWidget);
      expect(find.textContaining('4枚とも記録済み'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('チーの形に、残っていない牌を使う形を出さない', (tester) async {
      final e = _engine();
      _tsumogiri(e, '2m', 4);
      _tsumogiri(e, '3m', 1);
      await _pump(tester, e);
      await _tap(tester, find.text('チー'));
      final inDialog = find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.byWidgetPredicate(
          (w) => w is TileWidget && w.tile == t('2m'),
        ),
      );
      expect(inDialog, findsNothing);
      expect(find.byType(SimpleDialogOption), findsWidgets);
    });
  });
}

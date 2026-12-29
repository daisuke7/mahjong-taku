import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/meld.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/engine/paifu_record.dart';
import 'package:mahjong_taku/engine/tile.dart';
import 'package:mahjong_taku/engine/yaku.dart';
import 'package:mahjong_taku/record/record_engine.dart';
import 'package:mahjong_taku/ui/record_screen.dart';
import 'package:mahjong_taku/ui/widgets/result_overlay.dart';
import 'package:mahjong_taku/ui/widgets/table_widgets.dart';
import 'package:mahjong_taku/ui/widgets/tile_widget.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart' show tiles;

/// 暗槓は、どの画面でも「伏せ・表・表・伏せ」で、赤があれば内側に見せる
/// (2026-12-29 ユーザー決定)。
Meld ankan(List<int> t) =>
    Meld(type: MeldType.ankan, tiles: t, fromSeat: -1, calledTile: t[0]);

GameView viewWith(HandResult result, Meld meld) => GameView(
  youSeat: 0,
  dealer: 0,
  roundWind: 0,
  kyoku: 1,
  honba: 0,
  riichiSticks: 0,
  wallRemaining: 0,
  currentSeat: -1,
  scores: const [25000, 25000, 25000, 25000],
  doraIndicators: tiles('1z'),
  hand: const [],
  players: [
    for (var i = 0; i < 4; i++)
      PlayerView(
        name: 'P$i',
        isCpu: false,
        connected: true,
        riichi: false,
        handCount: 10,
        melds: i == 1 ? [meld] : const [],
        discards: const [],
      ),
  ],
  phase: 'handEnd',
  handResult: result,
  currentStats: GameStats.zero(),
);

/// 画面に出ている牌を左から並べ、「伏せ・赤・同種・伏せ」が続く所があるか。
void expectAnkan(WidgetTester tester, int red) {
  final shown = [
    for (final w in tester.widgetList<TileWidget>(find.byType(TileWidget)))
      w.tile,
  ];
  final kind = Tile.normalize(red);
  final at = [
    for (var i = 0; i + 3 < shown.length; i++)
      if (shown[i] == null &&
          shown[i + 1] == red &&
          shown[i + 2] == kind &&
          shown[i + 3] == null)
        i,
  ];
  expect(at, hasLength(1), reason: '暗槓の見せ方が違う: $shown');
}

void main() {
  for (final red in [Tile.red5m, Tile.red5p, Tile.red5s]) {
    final kind = Tile.normalize(red);
    final name = Tile.displayName(red);

    test('$name: 赤がどの位置にあっても内側に来る', () {
      for (var i = 0; i < 4; i++) {
        final t = List.filled(4, kind)..[i] = red;
        expect(meldFaceTiles(ankan(t)), [null, red, kind, null]);
      }
    });

    testWidgets('$name: 卓の副露', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: MeldRow(
              melds: [
                ankan([kind, kind, kind, red]),
              ],
              tileWidth: 20,
              ownerSeat: 0,
            ),
          ),
        ),
      );
      expectAnkan(tester, red);
    });

    for (final type in ['win', 'draw']) {
      testWidgets('$name: 局の結果($type)', (tester) async {
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final meld = ankan([kind, kind, kind, red]);
        final hand = tiles('23499p11z');
        final result = HandResult(
          type: type,
          wins: [
            if (type == 'win')
              WinInfo(
                seat: 1,
                fromSeat: -1,
                winTile: tiles('4p')[0],
                score: const WinScore(
                  yaku: [YakuItem('門前清自摸和', 1)],
                  han: 1,
                  fu: 40,
                  yakuman: 0,
                ),
                points: 1500,
                label: '',
                hand: hand,
                melds: [meld],
              ),
          ],
          tenpaiSeats: type == 'draw' ? const [1] : const [],
          scoreChanges: const [0, 0, 0, 0],
          scores: const [25000, 25000, 25000, 25000],
          revealedHands: {1: hand},
          dealerContinues: false,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  HandResultOverlay(
                    view: viewWith(result, meld),
                    acked: false,
                    onAdvance: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        expectAnkan(tester, red);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('$name: 手動牌譜記録の 4 家の欄', (tester) async {
      final eng = RecordEngine(names: ['東家', '南家', '西家', '北家'])
        ..tapDora(tiles('1z')[0])
        ..draw(tiles('9m')[0])
        ..ankan(kind);
      await tester.pumpWidget(MaterialApp(home: RecordScreen(engine: eng)));
      await tester.pump(const Duration(milliseconds: 300));
      expectAnkan(tester, red);
      await tester.pumpWidget(const SizedBox());
    });
  }

  test('暗槓以外の副露は全部表向き', () {
    final pon = Meld(
      type: MeldType.pon,
      tiles: tiles('777z'),
      fromSeat: 1,
      calledTile: tiles('7z')[0],
    );
    expect(meldFaceTiles(pon), tiles('777z'));
  });
}

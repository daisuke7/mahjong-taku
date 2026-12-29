import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/ui/widgets/advice_dialog.dart';

import 'helpers.dart' show tiles;

void main() {
  // 横画面と縦画面(iPhone 17 縦・SE 縦)
  for (final size in const [
    Size(1600, 900),
    Size(402, 874),
    Size(375, 667),
    Size(320, 568),
  ]) {
    testWidgets('アドバイスダイアログが攻撃・守備を表示する $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final players = List.generate(
        4,
        (i) => PlayerView(
          name: 'P$i',
          isCpu: true,
          connected: true,
          riichi: i == 2,
          handCount: 13,
          melds: const [],
          discards: i == 2 ? [DiscardInfo(tiles('1m')[0])] : const [],
        ),
      );
      final view = GameView(
        youSeat: 0,
        dealer: 0,
        roundWind: 0,
        kyoku: 1,
        honba: 0,
        riichiSticks: 0,
        wallRemaining: 40,
        currentSeat: 0,
        scores: const [25000, 25000, 25000, 25000],
        doraIndicators: tiles('3m'),
        hand: tiles('234567m88p45699s'),
        drawnTile: tiles('1z')[0],
        players: players,
        phase: 'playing',
        currentStats: GameStats.zero(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    showAdviceDialog(ctx, view, forbidden: const []),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('アドバイス'), findsOneWidget);
      expect(find.text('攻撃'), findsOneWidget);
      expect(find.text('守備'), findsOneWidget);
      expect(find.text('テンパイ!'), findsOneWidget);
      expect(find.textContaining('P2: リーチ'), findsOneWidget);
      // 役候補の推奨打牌(切→ + 牌)が表示される
      expect(find.text('切→'), findsWidgets);
      // 聴牌時は待ちと残り枚数が出る
      expect(find.text('待ち'), findsWidgets);
      expect(find.textContaining('残り'), findsWidgets);
      expect(find.textContaining('枚'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('待ち牌を自分で使い切った形は「テンパイ!」と表示しない', (tester) async {
    // 1111m の1枚が単騎待ちに残る形。5枚目の1mは無いのでノーテン
    final view = GameView(
      youSeat: 0,
      dealer: 0,
      roundWind: 0,
      kyoku: 1,
      honba: 0,
      riichiSticks: 0,
      wallRemaining: 40,
      currentSeat: 1,
      scores: const [25000, 25000, 25000, 25000],
      doraIndicators: tiles('9p'),
      hand: tiles('1111m234p567p789s'),
      players: List.generate(
        4,
        (i) => PlayerView(
          name: 'P$i',
          isCpu: true,
          connected: true,
          riichi: false,
          handCount: 13,
          melds: const [],
          discards: const [],
        ),
      ),
      phase: 'playing',
      currentStats: GameStats.zero(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showAdviceDialog(ctx, view, forbidden: const []),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('テンパイ!'), findsNothing);
    expect(find.textContaining('ノーテン'), findsOneWidget);
  });
}

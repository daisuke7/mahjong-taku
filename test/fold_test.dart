import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/session/local_session.dart';
import 'package:mahjong_taku/ui/game_screen.dart';
import 'package:mahjong_taku/ui/widgets/fold.dart';
import 'package:mahjong_taku/ui/widgets/table_layout.dart';
import 'package:mahjong_taku/ui/widgets/table_widgets.dart';
import 'package:mahjong_taku/ui/widgets/tile_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// iPhone Duo の内側画面(951×669pt)の中央に、幅 40pt の折り目が通る。
const landscape = Size(951, 669);
const portrait = Size(669, 951);
const verticalFold = Rect.fromLTWH(455.5, 0, 40, 669);
const horizontalFold = Rect.fromLTWH(0, 455.5, 669, 40);

DisplayFeature fold(
  Rect bounds, [
  DisplayFeatureState state = DisplayFeatureState.postureHalfOpened,
]) =>
    DisplayFeature(bounds: bounds, type: DisplayFeatureType.fold, state: state);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('折り目の取り出し', () {
    test('半開きのときだけ避ける(平らなら避けない)', () {
      expect(halfOpenFoldOf([fold(verticalFold)]), verticalFold);
      expect(
        halfOpenFoldOf([fold(verticalFold, DisplayFeatureState.postureFlat)]),
        isNull,
      );
      expect(halfOpenFoldOf(const []), isNull);
    });

    test('カメラの切り欠きは折り目として扱わない', () {
      const cutout = DisplayFeature(
        bounds: Rect.fromLTWH(0, 0, 80, 80),
        type: DisplayFeatureType.cutout,
        state: DisplayFeatureState.unknown,
      );
      expect(halfOpenFoldOf([cutout]), isNull);
    });

    test('幅 0 の折り目(Android)は 40 に広げる', () {
      expect(
        halfOpenFoldOf([fold(const Rect.fromLTWH(400, 0, 0, 700))]),
        const Rect.fromLTWH(380, 0, 40, 700),
      );
      expect(
        halfOpenFoldOf([fold(const Rect.fromLTWH(0, 400, 700, 0))]),
        const Rect.fromLTWH(0, 380, 700, 40),
      );
    });

    test('iOS から届く値の変換', () {
      expect(
        foldFeatureFromEvent([455.5, 0.0, 40.0, 669.0])!.bounds,
        verticalFold,
      );
      expect(foldFeatureFromEvent(<double>[]), isNull);
      expect(foldFeatureFromEvent(null), isNull);
      expect(foldFeatureFromEvent(['a', 0, 0, 0]), isNull);
    });
  });

  group('寸法', () {
    test('横長: 手牌を半分ずつ置ける大きさにする', () {
      final flat = tableLayoutOf(landscape);
      final lay = tableLayoutOf(landscape, fold: verticalFold);
      expect(lay.fold, verticalFold);
      expect(lay.foldGap, 40);
      expect(lay.riverW, flat.riverW);
      expect(lay.handW, greaterThan(flat.handW * 0.95));
      expect(lay.handW * 7.73, lessThanOrEqualTo(455.5));
    });

    test('縦長: 卓の中心が折り目に合い、手牌まで収まる', () {
      final lay = tableLayoutOf(portrait, topBand: 50, fold: horizontalFold);
      expect(lay.foldGap, 40);
      expect(lay.tableRect.center.dy, closeTo(horizontalFold.center.dy, 1e-9));
      expect(lay.tableRect.top, greaterThanOrEqualTo(50));
      expect(lay.handBottom, greaterThanOrEqualTo(-1e-9));
      expect(
        lay.tableRect.bottom + lay.stripH + lay.handH + 8 + lay.handBottom,
        lessThanOrEqualTo(951 + 1e-9),
      );
    });

    test('使える広さが残らない折り目・端にある折り目は避けない', () {
      expect(tableLayoutOf(landscape, fold: horizontalFold).fold, isNull);
      expect(
        tableLayoutOf(portrait, fold: const Rect.fromLTWH(20, 0, 40, 951)).fold,
        isNull,
      );
      // 開閉の途中では、前の画面の位置が一瞬残ることがある
      expect(
        tableLayoutOf(const Size(382, 678), fold: horizontalFold).fold,
        isNull,
      );
      expect(
        tableLayoutOf(
          landscape,
          fold: const Rect.fromLTWH(930, 0, 40, 669),
        ).fold,
        isNull,
      );
    });
  });

  // 端末の内側画面から安全領域を除いた、おおよその大きさ
  const foldables = [
    ('Duo 横長', landscape, verticalFold),
    ('Duo 縦長', portrait, horizontalFold),
    // Pixel 9 Pro Fold: ほぼ正方形
    ('正方形・縦の折り目', Size(852, 831), Rect.fromLTWH(406, 0, 40, 831)),
    ('正方形・横の折り目', Size(883, 800), Rect.fromLTWH(0, 386, 883, 40)),
    // Galaxy Z Fold: 縦長の画面に縦の折り目
    ('縦長・縦の折り目', Size(673, 800), Rect.fromLTWH(316.5, 0, 40, 800)),
  ];

  for (final (name, size, bounds) in foldables) {
    testWidgets('$name: 河が 4 段になっても、中央パネルと左右の河が重ならない', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final lay = tableLayoutOf(size, topBand: 50, fold: bounds);
      expect(lay.fold, bounds);
      final view = _fullRivers();
      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            children: [
              Positioned.fromRect(
                rect: lay.tableRect,
                child: TableSeats(
                  lay: lay,
                  bottom: lay.isPortrait ? 0 : lay.handH + 12,
                  seat: (rel, gap) => SeatArea(
                    player: view.players[rel],
                    seat: rel,
                    riverTileWidth: lay.riverW,
                    showHiddenHand: rel != 0,
                    foldGap: gap,
                  ),
                  panel: (part) => CenterPanel(
                    view: view,
                    scale: lay.centerScale,
                    part: part,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      Rect river(int seat) => tester.getRect(
        find.descendant(
          of: find.byWidgetPredicate((w) => w is SeatArea && w.seat == seat),
          matching: find.byType(DiscardRiver),
        ),
      );
      for (var i = 0; i < 2; i++) {
        final panel = tester.getRect(find.byType(CenterPanel).at(i));
        for (final seat in [1, 3]) {
          // 1pt までは、河の牌の周りの隙間に収まる
          final hit = panel.intersect(river(seat));
          expect(
            hit.width > 1 && hit.height > 1,
            isFalse,
            reason: '席$seat の河 ${river(seat)} とパネル $panel',
          );
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$name: 1 局通して、牌・パネル・結果画面が折り目にかからない', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.displayFeatures = [fold(bounds)];
      addTearDown(tester.view.reset);
      // 途中でポンが入る配牌
      final session = LocalSession(
        playerName: 'テスト',
        config: const GameConfig(rounds: 1),
        cpuThinkMillis: 0,
        autoPlayDelayMs: 0,
        seed: 21,
      );
      await tester.pumpWidget(MaterialApp(home: GameScreen(session: session)));

      void expectClear(Finder finder, String what) {
        for (var i = 0; i < finder.evaluate().length; i++) {
          final hit = tester.getRect(finder.at(i)).intersect(bounds);
          expect(
            hit.width > 0.5 && hit.height > 0.5,
            isFalse,
            reason: '$what: ${tester.getRect(finder.at(i))}',
          );
        }
      }

      final faceUp = find.byWidgetPredicate(
        (w) => w is TileWidget && w.drawn && w.tile != null,
      );
      var turns = 0;
      var calls = false;
      for (var i = 0; i < 3000; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        final view = session.latestView;
        if (view == null) continue;
        calls |= view.players.any((p) => p.melds.isNotEmpty);
        if (view.phase == 'handEnd') break;
        final pass = find.text('パス');
        if (pass.evaluate().isNotEmpty) {
          await tester.tap(pass.first);
        } else if (session.activeTurnPrompt != null &&
            faceUp.evaluate().isNotEmpty) {
          turns++;
          // 最新の牌を拡大する演出が終わってから測る
          await tester.pump(const Duration(milliseconds: 900));
          expectClear(find.byType(TileWidget), '牌($turns 巡目)');
          expectClear(find.byType(CenterPanel), 'パネル');
          expectClear(find.text('💡'), 'アドバイス');
          await tester.tap(faceUp.last);
        }
      }
      expect(turns, greaterThan(8));
      expect(calls, isTrue);
      expect(session.latestView!.phase, 'handEnd');
      await tester.pump(const Duration(seconds: 1));
      expectClear(find.text('次へ'), '結果画面');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('iOS から届いた折り目が displayFeatures に入り、平らにすると消える', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    late void Function(Object?) send;
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      FoldFeatures.channel,
      MockStreamHandler.inline(
        onListen: (_, events) {
          send = events.success;
        },
      ),
    );
    Rect? seen;
    var inits = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => FoldFeatures(child: child!),
        home: _Probe(
          onInit: () => inits++,
          onBuild: (context) =>
              seen = halfOpenFoldOf(MediaQuery.displayFeaturesOf(context)),
        ),
      ),
    );
    await tester.pump();
    expect(seen, isNull);
    send([455.5, 0.0, 40.0, 669.0]);
    await tester.pump();
    await tester.pump();
    expect(seen, verticalFold);
    send(<double>[]);
    await tester.pump();
    await tester.pump();
    expect(seen, isNull);
    // 折っても開いても、画面の状態は作り直さない
    expect(inits, 1);
    debugDefaultTargetPlatformOverride = null;
  });
}

/// 全員が 20 枚(4 段目まで)捨てた局面。
GameView _fullRivers() => GameView(
  youSeat: 0,
  dealer: 0,
  roundWind: 0,
  kyoku: 1,
  honba: 0,
  riichiSticks: 0,
  wallRemaining: 0,
  currentSeat: 0,
  scores: const [25000, 25000, 25000, 25000],
  doraIndicators: const [0],
  hand: const [],
  phase: 'playing',
  currentStats: GameStats.zero(),
  players: [
    for (var s = 0; s < 4; s++)
      PlayerView(
        name: 'P$s',
        isCpu: true,
        connected: true,
        riichi: false,
        handCount: 13,
        melds: const [],
        discards: [
          for (var i = 0; i < 20; i++) DiscardInfo(i, order: i * 4 + s),
        ],
      ),
  ],
);

class _Probe extends StatefulWidget {
  final VoidCallback onInit;
  final void Function(BuildContext) onBuild;
  const _Probe({required this.onInit, required this.onBuild});

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) {
    widget.onBuild(context);
    return const SizedBox.shrink();
  }
}

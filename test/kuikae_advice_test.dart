import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/advisor.dart';
import 'package:mahjong_taku/engine/call_options.dart';
import 'package:mahjong_taku/engine/game_engine.dart';
import 'package:mahjong_taku/engine/kuikae.dart';
import 'package:mahjong_taku/engine/meld.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/engine/tile.dart';
import 'package:mahjong_taku/net/protocol.dart';
import 'package:mahjong_taku/session/game_session.dart';
import 'package:mahjong_taku/ui/game_screen.dart';
import 'package:mahjong_taku/ui/widgets/tile_widget.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart' show t, tiles;

/// 喰い替えは反則(公式規定 第7章 第2条-2(3))。アプリは反則を起こせず、
/// 勧めもしないことを確かめる。
GameView viewAfterCall({
  required List<int> hand,
  required List<int> run,
  required int called,
  int? riichiSeat,
  List<int> riichiRiver = const [],
}) => GameView(
  youSeat: 0,
  dealer: 1,
  roundWind: 0,
  kyoku: 2,
  honba: 0,
  riichiSticks: 0,
  wallRemaining: 40,
  currentSeat: 0,
  scores: const [25000, 25000, 25000, 25000],
  doraIndicators: tiles('9p'),
  hand: hand,
  players: [
    for (var i = 0; i < 4; i++)
      PlayerView(
        name: 'P$i',
        isCpu: i != 0,
        connected: true,
        riichi: i == riichiSeat,
        handCount: 13,
        melds: i == 0
            ? [
                Meld(
                  type: MeldType.chi,
                  tiles: run,
                  fromSeat: 3,
                  calledTile: called,
                ),
              ]
            : const [],
        discards: i == riichiSeat
            ? [for (final x in riichiRiver) DiscardInfo(x)]
            : const [],
      ),
  ],
  phase: 'playing',
  currentStats: GameStats.zero(),
);

/// 鳴いた直後の手番で止まったままのセッション
class _StuckSession implements GameSession {
  @override
  final GameView latestView;
  @override
  final TurnPrompt activeTurnPrompt;
  _StuckSession(this.latestView, this.activeTurnPrompt);

  @override
  ReactPrompt? get activeReactPrompt => null;
  @override
  int get youSeat => 0;
  @override
  bool get isHost => true;
  @override
  bool get isSpectator => false;
  @override
  bool get isConnected => true;
  @override
  Stream<GameView> get views => const Stream.empty();
  @override
  Stream<TurnPrompt> get turnPrompts => const Stream.empty();
  @override
  Stream<ReactPrompt> get reactPrompts => const Stream.empty();
  @override
  Stream<EmoteCast> get emotes => const Stream.empty();
  @override
  Stream<bool> get connectionState => const Stream.empty();
  @override
  Stream<SuspendNotice> get suspendNotices => const Stream.empty();
  @override
  Stream<SpectateRequest> get spectateRequests => const Stream.empty();
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

/// 鳴けるだけ鳴き、必ず喰い替えを試みるプレイヤー
class _Cheater implements PlayerAgent {
  GameView? view;
  List<int>? pending; // 直前に喰い替えを試みたときの禁止牌
  int attempts = 0, calls = 0;

  @override
  void onView(GameView v) {
    final p = pending;
    if (p != null && v.players[v.youSeat].discards.isNotEmpty) {
      final last = v.players[v.youSeat].discards.last.tile;
      expect(p, isNot(contains(Tile.normalize(last))), reason: '喰い替えが通った');
      pending = null;
    }
    view = v;
  }

  @override
  Future<TurnAction> onTurn(TurnPrompt p) async {
    final hand = view!.hand;
    if (p.forbiddenDiscards.isEmpty) {
      return TurnAction.discard(p.drawnTile ?? hand.first);
    }
    calls++;
    bool bad(int x) => p.forbiddenDiscards.contains(Tile.normalize(x));
    expect(hand.any((x) => !bad(x)), isTrue, reason: '切れる牌の無い鳴き');
    final target = hand.where(bad).firstOrNull;
    if (target == null) return TurnAction.discard(hand.first);
    attempts++;
    pending = p.forbiddenDiscards;
    return TurnAction.discard(target);
  }

  @override
  Future<ReactAction> onReact(ReactPrompt p) async {
    if (p.chiOptions.isNotEmpty) return ReactAction.chi(p.chiOptions.last);
    if (p.canPon) return const ReactAction.pon();
    return const ReactAction.pass();
  }

  @override
  void onEmote(int seat, int emoji) {}
}

void main() {
  group('切れる牌が残らない鳴きは候補に出さない', () {
    test('残りが現物だけ・スジだけになるチーはできない', () {
      expect(chiTileOptions(tiles('3345s'), t('3s')), isEmpty);
      expect(chiTileOptions(tiles('4566s'), t('3s')), isEmpty);
      expect(chiTileOptions(tiles('3456s'), t('3s')), isEmpty);
    });
    test('ほかに切れる牌が 1 枚でもあればチーできる', () {
      expect(chiTileOptions(tiles('345s1z'), t('3s')), [tiles('45s')]);
    });
    test('スジだけが 2 枚残るチーもできない(6s を 45s で取ると残りは 3s,3s)', () {
      expect(chiTileOptions(tiles('3345s'), t('6s')), isEmpty);
    });
    test('切れる牌が残る形は 3 通りとも候補に出る', () {
      expect(chiTileOptions(tiles('3467s'), t('5s')).length, 3);
    });
  });

  test('実戦の局面: 最善の 5m が喰い替えなら、次善の 8m を勧める', () {
    final view = viewAfterCall(
      hand: tiles('5678m34p340s55z'),
      run: tiles('234m'),
      called: t('2m'),
    );
    final forbidden = chiKuikaeForbidden(tiles('234m'), t('2m'));
    expect(forbidden, unorderedEquals([t('2m'), t('5m')]));
    expect(attackGlowTile(view), t('5m'), reason: '前提: 制限が無ければ 5m');
    expect(attackGlowTile(view, forbidden: forbidden), t('8m'));
    // 同じ局面で制限の有無を行き来しても、前の結果を使い回さない
    expect(attackGlowTile(view), t('5m'));
  });

  test('どんな手でも、アドバイスは喰い替えになる牌を切る牌として出さない', () {
    final rng = Random(5);
    var held = 0;
    for (var n = 0; n < 400; n++) {
      final wall = [
        for (var k = 0; k < Tile.kindCount; k++) ...[k, k, k, k],
      ]..shuffle(rng);
      final start = rng.nextInt(3) * 9 + rng.nextInt(7);
      final run = [start, start + 1, start + 2];
      final called = run[rng.nextInt(3)];
      final forbidden = chiKuikaeForbidden(run, called);
      // 禁止牌を必ず 1 枚持たせ、寄った手にして候補が出やすくする
      final hand = [
        forbidden.last,
        ...wall
            .where((k) => Tile.isHonor(k) || Tile.suit(k) == start ~/ 9)
            .take(10),
      ]..sort(Tile.compare);
      if (hand.every((x) => forbidden.contains(x))) continue;
      held++;
      final view = viewAfterCall(
        hand: hand,
        run: run,
        called: called,
        riichiSeat: 2,
        riichiRiver: forbidden, // 禁止牌がちょうど現物
      );
      final r = buildAdvice(view, forbidden: forbidden);
      final shown = [
        for (final c in r.offense) ?c.discard,
        for (final w in r.waits) ?w.discard,
        for (final u in r.ukeire) u.discard,
        ...r.safeTiles,
        ...r.dangerTiles,
      ].map(Tile.normalize);
      expect(shown.where(forbidden.contains), isEmpty, reason: '$hand');
      final glow = attackGlowTile(view, forbidden: forbidden);
      if (r.shanten > 0 || r.waits.isNotEmpty) {
        expect(glow, isNotNull, reason: '光る牌が無い: $hand');
        expect(forbidden, isNot(contains(Tile.normalize(glow!))));
      }
    }
    expect(held, greaterThan(300));
  });

  testWidgets('手牌: 喰い替えの牌は光らず、次善の牌が赤く光る', (tester) async {
    tester.view.physicalSize = const Size(1600, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final view = viewAfterCall(
      hand: tiles('5678m34p340s55z'),
      run: tiles('234m'),
      called: t('2m'),
      riichiSeat: 2,
      riichiRiver: tiles('5m'), // 禁止牌が現物でも青く光らせない
    );
    await tester.pumpWidget(
      MaterialApp(
        home: GameScreen(
          session: _StuckSession(
            view,
            TurnPrompt(
              forbiddenDiscards: chiKuikaeForbidden(tiles('234m'), t('2m')),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final all = tester.widgetList<TileWidget>(find.byType(TileWidget));
    final banned = all.where((w) => w.forbidden).toList();
    expect(banned.map((w) => w.tile), [t('5m')]);
    expect(banned.single.glowAttack, isFalse);
    expect(banned.single.glowSafe, isFalse);
    expect(banned.single.glowSafeFaint, isFalse);
    expect(all.where((w) => w.glowAttack).map((w) => w.tile), [t('8m')]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  test('対局: 喰い替えをいくら試みても通らず、行き詰まる鳴きも起きない', () async {
    var attempts = 0, calls = 0;
    for (var seed = 0; seed < 6; seed++) {
      final engine = GameEngine(
        config: const GameConfig(),
        names: const ['a', 'b', 'c', 'd'],
        isCpu: const [true, true, true, true],
        autoPlayDelayMs: 0,
        advanceDelayMs: 0,
        seed: seed,
        waitNextGame: () async => false,
      );
      final agents = [for (var i = 0; i < 4; i++) _Cheater()];
      for (var i = 0; i < 4; i++) {
        engine.setAgent(i, agents[i]);
      }
      await engine.run();
      attempts += agents.fold(0, (a, x) => a + x.attempts);
      calls += agents.fold(0, (a, x) => a + x.calls);
    }
    expect(calls, greaterThan(300)); // 空回りしていないことの確認
    expect(attempts, greaterThan(50));
  });
}

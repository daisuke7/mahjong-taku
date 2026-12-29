import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/ai.dart';
import 'package:mahjong_taku/engine/game_engine.dart';
import 'package:mahjong_taku/engine/meld.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/engine/paifu_record.dart';
import 'package:mahjong_taku/engine/tile.dart';
import 'package:mahjong_taku/paifu/kyoku_state.dart';
import 'package:mahjong_taku/paifu/paifu_db.dart';

import 'helpers.dart' show t, tiles;

/// ポンできるときは必ず、候補に無い2枚を指定してポンする
class _BadPonAgent extends CpuAgent {
  final List<int> Function(List<int> hand, int kind) pick;
  GameView? _v;
  int pons = 0;
  _BadPonAgent(this.pick, {super.seed}) : super(thinkMillis: 0);

  @override
  void onView(GameView view) {
    _v = view;
    super.onView(view);
  }

  @override
  Future<ReactAction> onReact(ReactPrompt prompt) async {
    if (!prompt.canPon) return const ReactAction.pass();
    pons++;
    return ReactAction.pon(pick(_v!.hand, Tile.normalize(prompt.tile)));
  }
}

/// リーチ後は和了もカンもせず、ツモ牌と同じ牌を「手出し」と申告して切る
class _RiichiTedashiAgent extends CpuAgent {
  int declared = 0;
  final List<GameView> views;
  _RiichiTedashiAgent(this.views, {super.seed}) : super(thinkMillis: 0);

  @override
  void onView(GameView view) {
    views.add(view);
    super.onView(view);
  }

  @override
  Future<TurnAction> onTurn(TurnPrompt prompt) async {
    if (!prompt.riichiLocked) return super.onTurn(prompt);
    declared++;
    return TurnAction.discard(prompt.drawnTile!, tsumogiri: false);
  }
}

GameEngine _engine(int seed) => GameEngine(
  config: const GameConfig(rounds: 1),
  names: const ['A', 'B', 'C', 'D'],
  isCpu: const [true, true, true, true],
  advanceDelayMs: 0,
  autoPlayDelayMs: 0,
  seed: seed,
);

void main() {
  group('ポンで晒す牌はエンジンが照合する(チーと同じ)', () {
    final cases = <String, List<int> Function(List<int>, int)>{
      '別の牌': (hand, kind) =>
          hand.where((x) => Tile.normalize(x) != kind).take(2).toList(),
      '手に無い牌': (hand, kind) => [Tile.red5m, Tile.red5m],
    };
    cases.forEach((name, pick) {
      test('$name を指定されても、同じ牌3枚のポンになる', () async {
        var pons = 0;
        for (final seed in [1, 2, 3]) {
          final engine = _engine(seed);
          final agents = [
            for (var i = 0; i < 4; i++) _BadPonAgent(pick, seed: i),
          ];
          final melds = <Meld>[];
          final watcher = _MeldWatcher(melds);
          for (var i = 0; i < 4; i++) {
            engine.setAgent(i, agents[i]);
          }
          engine.addSpectator(watcher, 'A');
          await engine.run().timeout(const Duration(seconds: 30));
          pons += agents.fold(0, (a, b) => a + b.pons);
          for (final m in melds.where((m) => m.type == MeldType.pon)) {
            expect(m.tiles.map(Tile.normalize).toSet(), hasLength(1));
          }
        }
        expect(pons, greaterThan(0));
      });
    });
  });

  test('リーチ後の打牌は、申告にかかわらずツモ切りとして河に残る', () async {
    var declared = 0;
    for (var seed = 1; seed <= 12; seed++) {
      final views = <GameView>[];
      final engine = _engine(seed);
      final agents = [
        for (var i = 0; i < 4; i++) _RiichiTedashiAgent(views, seed: i),
      ];
      for (var i = 0; i < 4; i++) {
        engine.setAgent(i, agents[i]);
      }
      await engine.run().timeout(const Duration(seconds: 30));
      declared += agents.fold(0, (a, b) => a + b.declared);
      for (final v in views) {
        for (final p in v.players) {
          final at = p.discards.indexWhere((d) => d.riichi);
          if (at < 0) continue;
          expect(p.discards.skip(at + 1).every((d) => d.tsumogiri), isTrue);
        }
      }
    }
    expect(declared, greaterThan(0));
  });

  group('加槓の表記は「加えた牌 → 鳴いた牌」の順(実DBの event 195252 ほか)', () {
    Meld kakan(String pon, String called, String added, int from) => Meld(
      type: MeldType.kakan,
      tiles: [...tiles(pon), t(added)],
      fromSeat: from,
      calledTile: t(called),
    );
    test('下家から鳴いて赤を加える', () {
      expect(
        shominkanBlock(meld: kakan('555s', '5s', '0s', 1), actorSeat: 0),
        '5s5s-0s-5s',
      );
    });
    test('上家から赤を鳴いて通常の5を加える', () {
      expect(
        shominkanBlock(meld: kakan('055s', '0s', '5s', 3), actorSeat: 0),
        '-5s-0s5s5s',
      );
    });
  });

  test('牌譜の再生でも、加槓で加えた牌が副露の末尾に残る', () {
    final s = KyokuTileState({10: 0, 11: 1, 12: 2, 13: 3});
    PaifuEvent call(String type, String tile, String block) => PaifuEvent(
      type: type,
      order: 1,
      actorPlayerId: 10,
      targetPlayerId: type == 'pon' ? 11 : null,
      tile: tile,
      block: block,
    );
    s.apply(
      const PaifuEvent(
        type: 'haipai',
        order: 0,
        actorPlayerId: 10,
        hand: '555s1m',
      ),
    );
    s.apply(call('pon', '0s', '5s5s-0s'));
    s.apply(call('shominkan', '5s', '55-5-0s'));
    final m = s.melds[0].single;
    expect(m.type, MeldType.kakan);
    expect(m.tiles.last, t('5s'));
    expect(m.calledTile, Tile.red5s);
    expect(s.hands[0], [t('1m')]);
  });
}

class _MeldWatcher extends CpuAgent {
  final List<Meld> melds;
  _MeldWatcher(this.melds) : super(thinkMillis: 0);

  @override
  void onView(GameView view) {
    for (final p in view.players) {
      melds.addAll(p.melds);
    }
  }
}

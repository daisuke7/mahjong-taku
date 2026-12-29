import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/ai.dart';
import 'package:mahjong_taku/engine/game_engine.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/engine/paifu_record.dart';
import 'package:mahjong_taku/paifu/my_paifu_source.dart';
import 'package:mahjong_taku/paifu/own_paifu_format.dart';
import 'package:mahjong_taku/paifu/replay_session.dart';

import 'helpers.dart' show RecordingAgent, waitUntil;

class _Recorder implements PaifuRecorder {
  final kyokus = <Map<String, dynamic>>[];
  List<Map<String, dynamic>>? results;
  @override
  void onKyoku(Map<String, dynamic> kyoku) => kyokus.add(kyoku);
  @override
  void onGameEnd(List<Map<String, dynamic>> r) => results = r;
}

/// 局ごとの結果表示([HandResult])。同じ局が何度も届くので局で1つにまとめる
Map<String, HandResult> _resultsOf(List<GameView> views) => {
  for (final v in views)
    if (v.phase == 'handEnd' && v.handResult != null)
      '${v.roundWind}-${v.kyoku}-${v.honba}': v.handResult!,
};

void main() {
  test('対戦の局結果と、その牌譜を再生した局結果が同じになる', () async {
    var wins = 0;
    var withSticks = 0;
    for (var seed = 1; seed <= 6; seed++) {
      final rec = _Recorder();
      final live = RecordingAgent();
      final engine = GameEngine(
        config: const GameConfig(rounds: 2),
        names: const ['A', 'B', 'C', 'D'],
        isCpu: const [true, true, true, true],
        advanceDelayMs: 0,
        autoPlayDelayMs: 0,
        seed: seed,
      )..paifuRecorder = rec;
      for (var i = 0; i < 4; i++) {
        engine.setAgent(i, CpuAgent(thinkMillis: 0, seed: seed * 10 + i));
      }
      engine.addSpectator(live, 'A');
      await engine.run().timeout(const Duration(seconds: 60));

      final session = ReplaySession(
        db: MyPaifuSource({
          'id': 'x',
          'date': '2026-12-29',
          'names': ['A', 'B', 'C', 'D'],
          'kyokus': rec.kyokus,
          'results': rec.results,
          'finished': true,
        }),
        gameId: MyPaifuSource.soloGameId,
        youSeat: 0,
        speed: 0,
      );
      final replayed = <GameView>[];
      final sub = session.views.listen(replayed.add);
      unawaited(session.run());
      await waitUntil(() => session.latestView?.phase == 'gameEnd');
      await sub.cancel();
      await session.dispose();

      final want = _resultsOf(live.views);
      final got = _resultsOf(replayed);
      expect(got.keys, want.keys);
      for (final k in want.keys) {
        final (w, g) = (want[k]!, got[k]!);
        final where = 'seed $seed 局 $k';
        expect(g.type, w.type, reason: where);
        expect(g.scoreChanges, w.scoreChanges, reason: '$where 増減');
        expect(g.scores, w.scores, reason: '$where 持ち点');
        expect(g.dealerContinues, w.dealerContinues, reason: where);
        expect(g.tenpaiSeats, w.tenpaiSeats, reason: where);
        expect(g.uraIndicators, w.uraIndicators, reason: '$where 裏ドラ');
        expect(g.revealedHands, w.revealedHands, reason: '$where 開示');
        for (var i = 0; i < w.wins.length; i++) {
          final (a, b) = (w.wins[i], g.wins[i]);
          wins++;
          if (w.scoreChanges[a.seat] != a.points) withSticks++;
          expect(b.points, a.points, reason: '$where 和了点');
          expect(b.label, a.label, reason: '$where 名称');
          expect(b.hand, a.hand, reason: '$where 牌姿');
          expect(
            (b.score.han, b.score.fu, b.score.yakuman),
            (a.score.han, a.score.fu, a.score.yakuman),
            reason: '$where 翻符',
          );
        }
      }
    }
    expect(wins, greaterThan(20));
    expect(withSticks, greaterThan(5)); // 供託のある和了を含むこと
  });

  test('日付は試合IDから取る(日付をまたいで保存し直しても変わらない)', () {
    expect(ownPaifuDateOfId('REC_20261229_235959'), '2026-12-29');
    expect(ownPaifuDateOfId('x'), isNull);
  });
}

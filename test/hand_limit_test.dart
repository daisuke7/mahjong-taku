import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/ai.dart';
import 'package:mahjong_taku/engine/game_engine.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/engine/resume.dart';
import 'package:mahjong_taku/engine/tile.dart';

class _Cpu extends CpuAgent {
  GameView? last;

  _Cpu() : super(thinkMillis: 0, seed: 1);

  @override
  void onView(GameView view) {
    last = view;
    super.onView(view);
  }
}

/// 上限の 1 局手前(東1局)から再開し、試合が終わった局を返す。
/// 打つのは全席 CPU。[isCpu] は席の区分(人の席は切断中=CPU が代打ち)。
Future<GameView> finish(List<bool> isCpu) async {
  final engine = GameEngine.fromResume(
    ResumeData(
      config: const GameConfig(rounds: 1),
      names: const ['A', 'B', 'C', 'D'],
      isCpu: isCpu,
      seatMember: const [0, 1, 2, 3],
      dealer: 0,
      roundWind: 0,
      kyoku: 1,
      honba: 0,
      handsPlayed: GameEngine.cpuOnlyHandLimit - 1,
      scores: const [25000, 25000, 25000, 25000],
      riichiSticks: 0,
      statWins: const [0, 0, 0, 0],
      statRiichis: const [0, 0, 0, 0],
      statDealIns: const [0, 0, 0, 0],
      history: const [],
      wall: Tile.fullWall()..shuffle(Random(7)),
      actions: const [],
    ),
    advanceDelayMs: 0,
    autoPlayDelayMs: 0,
  );
  final agents = List.generate(4, (_) => _Cpu());
  for (var i = 0; i < 4; i++) {
    engine.setAgent(i, agents[i]);
  }
  await engine.run().timeout(const Duration(seconds: 60));
  return agents[0].last!;
}

void main() {
  test('全員 CPU の対局は、上限の局数で終わる', () async {
    final v = await finish(const [true, true, true, true]);
    expect(v.phase, 'gameEnd');
    expect(v.kyoku, 1);
  });

  test('人が参加する対局は、上限を超えても最終局まで続く', () async {
    final v = await finish(const [false, true, true, true]);
    expect(v.phase, 'gameEnd');
    expect(v.kyoku, 4);
  });
}

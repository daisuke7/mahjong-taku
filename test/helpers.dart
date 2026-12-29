/// テスト共通の補助(牌の表記・待ち合わせ・記録用のエージェント)
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/game_engine.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/engine/tile.dart';
import 'package:mahjong_taku/record/record_engine.dart';

/// '123m456p789s11z' 形式の表記を理牌済みの牌リストにする
/// (1z=東 … 7z=中 / 0m=赤5萬)
List<int> tiles(String notation) => Tile.parse(notation)..sort(Tile.compare);

/// 牌1枚
int t(String notation) => tiles(notation).single;

/// [cond] が満たされるまで待つ
Future<void> waitUntil(
  bool Function() cond, {
  Duration timeout = const Duration(seconds: 30),
  String reason = '条件が満たされない',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) fail(reason);
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// ツモ切り・スルーで進め、届いた局面と顔文字を記録する
class RecordingAgent implements PlayerAgent {
  final List<GameView> views = [];
  final List<(int, int)> emotes = [];

  @override
  void onView(GameView view) => views.add(view);

  @override
  Future<TurnAction> onTurn(TurnPrompt prompt) async =>
      TurnAction.discard(prompt.drawnTile ?? 0);

  @override
  Future<ReactAction> onReact(ReactPrompt prompt) async =>
      const ReactAction.pass();

  @override
  void onEmote(int seat, int emoji) => emotes.add((seat, emoji));
}

/// 応答しないまま、届いた局面とプロンプトの回数を記録する
class SilentAgent implements PlayerAgent {
  final List<GameView> views = [];
  int prompts = 0;

  GameView? get lastView => views.lastOrNull;

  @override
  void onView(GameView view) => views.add(view);

  @override
  Future<TurnAction> onTurn(TurnPrompt prompt) {
    prompts++;
    return Completer<TurnAction>().future;
  }

  @override
  Future<ReactAction> onReact(ReactPrompt prompt) {
    prompts++;
    return Completer<ReactAction>().future;
  }

  @override
  void onEmote(int seat, int emoji) {}
}

/// 記録エンジンの局を、残りを不明のツモ切りで流局の手前(山 0・打牌済み)まで進める。
/// [last] は最後の打牌(省略時は不明)
void recordToExhaustion(RecordEngine e, {int? last}) {
  while (e.phase != 'exhausted') {
    if (e.phase == 'draw') e.draw(null);
    e.discard(e.wallRemaining == 0 ? last : null, tsumogiri: true);
  }
}

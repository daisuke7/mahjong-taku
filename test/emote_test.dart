import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/emotes.dart';
import 'package:mahjong_taku/engine/game_engine.dart';
import 'package:mahjong_taku/engine/models.dart';

import 'helpers.dart' show RecordingAgent;

void main() {
  test('castEmote は全席に配信される', () {
    final engine = GameEngine(
      config: const GameConfig(rounds: 1),
      names: const ['A', 'B', 'C', 'D'],
      isCpu: const [true, true, true, true],
      advanceDelayMs: 0,
    );
    final agents = List.generate(4, (_) => RecordingAgent());
    for (var i = 0; i < 4; i++) {
      engine.setAgent(i, agents[i]);
    }

    engine.castEmote(2, 5);

    // 全員が「席2が絵文字5を出した」を受信
    for (final a in agents) {
      expect(a.emotes, contains((2, 5)));
    }
  });

  test('絵文字は9種類(iOS/Android共通の表情)', () {
    expect(emoteFaces.length, 9);
    expect(emoteCount, 9);
    // 各要素が空でない
    for (final f in emoteFaces) {
      expect(f.isNotEmpty, isTrue);
    }
  });
}

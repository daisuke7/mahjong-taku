import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/ai.dart';
import 'package:mahjong_taku/engine/meld.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/engine/tile.dart';

import 'advisor_test.dart' show makeView;
import 'helpers.dart' show t, tiles;

/// 聴牌の定義(アガリ牌を自分で使い切った形は聴牌でない)を CPU の押し引きにも使う
void main() {
  Meld meld(String s, MeldType type) =>
      Meld(type: type, tiles: tiles(s), fromSeat: 3, calledTile: tiles(s)[0]);

  Future<int> discardWith(Meld first) async {
    final v = makeView(
      hand: tiles('12m99s'),
      drawn: t('5z'), // 切れば聴牌の形だが、リーチ者に通るとは限らない
      myMelds: [first, meld('345m', MeldType.chi), meld('456p', MeldType.chi)],
      riichiSeats: {2},
      rivers: {2: tiles('9s')},
    );
    final cpu = CpuAgent(seed: 1, thinkMillis: 0)..onView(v);
    final action = await cpu.onTurn(TurnPrompt(drawnTile: v.drawnTile));
    return Tile.normalize(action.tile);
  }

  test('待ちの 3m が残っている聴牌なら押す', () async {
    expect(await discardWith(meld('777p', MeldType.pon)), t('5z'));
  });

  test('待ちの 3m を自分で 4 枚使っている形では押さず、現物を切る', () async {
    expect(await discardWith(meld('333m', MeldType.pon)), t('9s'));
  });
}

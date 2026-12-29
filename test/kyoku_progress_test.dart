import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/kyoku_progress.dart';
import 'package:mahjong_taku/engine/models.dart';

/// 第3章 第12条(連荘)・第13条(積み場)、第1章 第1条(東南二風)。
void main() {
  const east2 = (roundWind: 0, kyokuNum: 2, honba: 3);

  test('連荘は親の和了か、流局時の親の聴牌', () {
    expect(dealerContinuesAfter(dealer: 1, winners: [1]), isTrue);
    expect(dealerContinuesAfter(dealer: 1, winners: [2]), isFalse);
    expect(dealerContinuesAfter(dealer: 1, tenpaiSeats: [0, 1]), isTrue);
    expect(dealerContinuesAfter(dealer: 1, tenpaiSeats: [0, 2]), isFalse);
    expect(dealerContinuesAfter(dealer: 1), isFalse); // 全員ノーテン
    // 子が和了した局では、親が聴牌していても連荘しない
    expect(
      dealerContinuesAfter(dealer: 1, winners: [2], tenpaiSeats: [1]),
      isFalse,
    );
  });

  test('次の局と積み場', () {
    KyokuPosition next(bool isWin, bool cont) =>
        nextKyokuOf(east2, isWin: isWin, dealerContinues: cont);
    expect(next(true, true), (roundWind: 0, kyokuNum: 2, honba: 4)); // 親の和了
    expect(next(false, true), (roundWind: 0, kyokuNum: 2, honba: 4)); // 親の聴牌
    expect(next(false, false), (roundWind: 0, kyokuNum: 3, honba: 4)); // 親ノーテン
    expect(next(true, false), (roundWind: 0, kyokuNum: 3, honba: 0)); // 子の和了
    expect(
      nextKyokuOf(
        (roundWind: 0, kyokuNum: 4, honba: 0),
        isWin: true,
        dealerContinues: false,
      ),
      (roundWind: 1, kyokuNum: 1, honba: 0), // 東4局の次は南1局
    );
  });

  test('最終局は南4局だけ', () {
    for (var w = 0; w < 2; w++) {
      for (var k = 1; k <= 4; k++) {
        expect(isFinalKyoku(w, k), w == 1 && k == 4, reason: '$w-$k');
      }
    }
  });

  test('相対席は 下家=1 対面=2 上家=3', () {
    expect([for (var s = 0; s < 4; s++) relativeSeatOf(s, 2)], [2, 3, 0, 1]);
  });
}

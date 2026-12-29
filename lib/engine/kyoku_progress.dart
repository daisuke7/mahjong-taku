/// 局の進行(連荘・親移動・積み場・半荘の終わり)。対局・手動記録・牌譜ビューアが共有する。
///
/// 根拠: Mリーグ公式ルール 第3章 第12条(連荘)・第13条(積み場)、第1章 第1条(東南二風)。
library;

/// 半荘は東場と南場の 2 周。
const mleagueRounds = 2;

/// 局 [roundWind](0=東場)・[kyokuNum](1〜4)・積み場 [honba]。
typedef KyokuPosition = ({int roundWind, int kyokuNum, int honba});

/// 牌譜DBの局の表記('2z3' = 南3局)。逆変換は [parseRound]。
String roundNotation(int roundWind, int kyokuNum) =>
    '${roundWind + 1}z$kyokuNum';

/// 牌譜DBの局の表記を読む([roundNotation] の逆)
({int roundWind, int kyokuNum}) parseRound(String round) => (
  roundWind: int.parse(round.substring(0, 1)) - 1,
  kyokuNum: int.parse(round.substring(2)),
);

/// 連荘か。和了があれば親の和了、流局なら親の聴牌。
/// [winners] が空なら流局とみなす。
bool dealerContinuesAfter({
  required int dealer,
  Iterable<int> winners = const [],
  Iterable<int> tenpaiSeats = const [],
}) => winners.isNotEmpty
    ? winners.contains(dealer)
    : tenpaiSeats.contains(dealer);

/// 次の局。連荘なら同じ局で積み場 +1。親が流れれば次の局へ進み、
/// 積み場は流局なら +1、子の和了なら 0 に戻る。
KyokuPosition nextKyokuOf(
  KyokuPosition now, {
  required bool isWin,
  required bool dealerContinues,
}) {
  final honba = isWin && !dealerContinues ? 0 : now.honba + 1;
  if (dealerContinues) {
    return (roundWind: now.roundWind, kyokuNum: now.kyokuNum, honba: honba);
  }
  return now.kyokuNum == 4
      ? (roundWind: now.roundWind + 1, kyokuNum: 1, honba: honba)
      : (roundWind: now.roundWind, kyokuNum: now.kyokuNum + 1, honba: honba);
}

/// 最終局(南4局)か。親が流れたら半荘が終わる。連荘は強制で、西入は無い。
bool isFinalKyoku(int roundWind, int kyokuNum, {int rounds = mleagueRounds}) =>
    roundWind >= rounds || (roundWind == rounds - 1 && kyokuNum == 4);

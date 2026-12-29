import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/meld.dart';
import 'package:mahjong_taku/engine/paifu_record.dart';
import 'package:mahjong_taku/engine/score.dart';
import 'package:mahjong_taku/engine/tile.dart';
import 'package:mahjong_taku/paifu/paifu_db.dart';
import 'package:mahjong_taku/ui/widgets/guidebook.dart';
import 'package:mahjong_taku/ui/widgets/menu_button.dart';
import 'package:mahjong_taku/ui/widgets/result_overlay.dart';
import 'package:material_ui/material_ui.dart';

/// 終了時の点数だけを持つ牌譜。
class _Scores implements PaifuSource {
  final Map<int, Map<int, int>> end;
  _Scores(this.end);

  @override
  Map<int, int> kyokuEndScores(int kyokuId) => end[kyokuId] ?? const {};

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _P implements PaifuPlayer {
  @override
  final int id;
  _P(this.id);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _K implements PaifuKyoku {
  @override
  final int id;
  _K(this.id);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  test('和了イベント: ツモは相手なし・和了牌に t が付く', () {
    final tile = Tile.parse('3m').single;
    Map<String, dynamic> ev(int? from) => agariEvent(
      seat: 1,
      fromSeat: from,
      winTile: tile,
      points: 5200,
      score: null,
      label: '',
      declared: 5200,
    );
    expect(ev(null)['type'], 'tsumo');
    expect(ev(null)['target_player_id'], isNull);
    expect(ev(null)['winning_tile'], 't3m');
    expect(ev(2)['type'], 'ron');
    expect(ev(2)['target_player_id'], 2);
    expect(ev(2)['winning_tile'], '3m');
    expect(ev(2)['description'], '手動入力 5200');
  });

  test('流局・ドラ表示・試合結果のイベント', () {
    final r = ryukyokuEvent(
      tenpaiSeats: [0, 2],
      scoreChanges: [1500, -1500, 1500, -1500],
    );
    expect(
      [for (final p in r['players'] as List) (p as Map)['is_tenpai']],
      [true, false, true, false],
    );
    expect(doraIndicatorEvent(0)['dora_type'], 'omote');
    expect(doraIndicatorEvent(0, ura: true)['dora_type'], 'ura');
    final res = gameResultsJson(
      settleGame(scores: [20000, 40000, 30000, 10000], pot: 0),
    );
    expect([for (final p in res) p['rank']], [3, 1, 2, 4]);
  });

  test('開始時の点数: 記録に無い人は前の局へさかのぼる', () {
    final db = _Scores({
      10: {1: 33000, 2: 17000, 3: 25000, 4: 25000},
      11: {1: 30000, 2: 20000},
    });
    final players = [_P(1), _P(2), _P(3), _P(5)];
    final kyokus = [_K(10), _K(11), _K(12)];
    expect(
      kyokuStartScores(db, players, kyokus, 0),
      List.filled(4, mleagueStartScore),
    );
    expect(kyokuStartScores(db, players, kyokus, 2), [
      30000,
      20000,
      25000,
      mleagueStartScore,
    ]);
  });

  test('門前: 暗槓だけなら門前、他の副露があれば門前でない', () {
    Meld m(MeldType t) =>
        Meld(type: t, tiles: const [0, 0, 0, 0], fromSeat: -1, calledTile: 0);
    expect(isMenzenWith(const []), isTrue);
    expect(isMenzenWith([m(MeldType.ankan)]), isTrue);
    expect(isMenzenWith([m(MeldType.ankan), m(MeldType.minkan)]), isFalse);
  });

  test('点数の増減の色: 0 は緑でも赤でもない', () {
    expect({signColor(100), signColor(-100), signColor(0)}, hasLength(3));
  });

  testWidgets('点数表: 子の満貫ツモは 2000/4000(2000オールではない)', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: ScoreTablePage())),
      ),
    );
    expect(find.text('2000/4000'), findsWidgets);
    expect(find.text('8000/16000'), findsOneWidget);
    expect(find.text('16000オール'), findsOneWidget);
  });

  testWidgets('アイコンの無い MenuButton は説明文を折り返して収める', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MenuButton(label: '難しい', subtitle: '説明文' * 12, onTap: () {}),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(Icon), findsNothing);
    expect(tester.getSize(find.text('説明文' * 12)).width, lessThanOrEqualTo(176));
  });
}

@Tags(['smoke'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/kyoku_progress.dart';
import 'package:mahjong_taku/engine/meld.dart';
import 'package:mahjong_taku/engine/paifu_record.dart';
import 'package:mahjong_taku/engine/payout.dart';
import 'package:mahjong_taku/engine/score.dart';
import 'package:mahjong_taku/engine/tile.dart';
import 'package:mahjong_taku/engine/yaku.dart';
import 'package:mahjong_taku/paifu/paifu_db.dart';
import 'package:sqlite3/sqlite3.dart';

/// 共有の純粋関数(点数・罰符・局の進行・精算・副露の表記)を、実DB
/// (konoui/m-league-game-db)の公式記録と全件突き合わせる。
/// SMOKE_DB=/path/to/database.sqlite3 を渡したときだけ動く。
void main() {
  const dbPath = String.fromEnvironment('SMOKE_DB');
  final skip = dbPath.isEmpty || !File(dbPath).existsSync()
      ? 'SMOKE_DB が未指定のためスキップ'
      : null;
  late Database db;

  setUpAll(() {
    if (skip == null) db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
  });
  tearDownAll(() {
    if (skip == null) db.close();
  });

  /// 食い違いを数え、先頭の数件を失敗理由に載せる
  void expectNoDiff(int checked, int atLeast, List<String> diffs) {
    // ignore: avoid_print
    print('照合 $checked 件・食い違い ${diffs.length} 件');
    expect(checked, greaterThan(atLeast));
    expect(diffs, isEmpty, reason: diffs.take(12).join('\n'));
  }

  test('和了点が calcPayment と一致する(役満を除く)', () {
    // 1本場の和了なのに積み場の300点が記録されていない局(記録側の例外。
    // docs/paifu-db-notes.md)
    const withoutHonba = {24250};
    final diffs = <String>[];
    var n = 0;
    for (final r in db.select(
      'SELECT a.*, k.oya_player_id AS oya, k.honba_count AS honba, '
      'k.id AS kid FROM agari_event a JOIN event e ON e.id = a.event_id '
      'JOIN kyoku k ON k.id = e.kyoku_id WHERE a.is_yakuman = 0',
    )) {
      if (withoutHonba.contains(r['kid'])) continue;
      n++;
      final p = calcPayment(
        score: WinScore(
          yaku: const [],
          han: r['han'] as int,
          fu: r['fu'] as int,
          yakuman: 0,
        ),
        isDealer: r['actor_player_id'] == r['oya'],
        isTsumo: r['target_player_id'] == null,
        honba: r['honba'] as int,
        riichiSticks: 0,
      );
      final want = (r['agari_points'] as int) + (r['honba_points'] as int);
      if (p.declared != want) {
        diffs.add(
          'kyoku ${r['kid']}: ${r['han']}翻${r['fu']}符 '
          '計算=${p.declared} 記録=$want',
        );
      }
      final label = limitLabelFromDescription(r['description'] as String?);
      if (label != p.label) {
        diffs.add('kyoku ${r['kid']}: 名称 計算=${p.label} 記録=$label');
      }
    }
    expectNoDiff(n, 20000, diffs);
  }, skip: skip);

  test('実際のロンの点数(役満を含む)を isScoreTablePayment がすべて認める', () {
    final diffs = <String>[];
    var n = 0;
    for (final r in db.select(
      'SELECT a.agari_points AS p, a.actor_player_id = k.oya_player_id AS oya, '
      'k.id AS kid FROM agari_event a JOIN event e ON e.id = a.event_id '
      'JOIN kyoku k ON k.id = e.kyoku_id WHERE a.target_player_id IS NOT NULL',
    )) {
      n++;
      final ron = r['p'] as int;
      if (!isScoreTablePayment(
        isDealer: r['oya'] == 1,
        isTsumo: false,
        ron: ron,
      )) {
        diffs.add('kyoku ${r['kid']}: $ron');
      }
    }
    expectNoDiff(n, 10000, diffs);
  }, skip: skip);

  test('ノーテン罰符が ryukyokuChanges と一致する', () {
    final byEvent = <int, List<Row>>{};
    for (final r in db.select(
      "SELECT p.* FROM ryukyoku_player p JOIN ryukyoku_event v "
      "ON v.event_id = p.ryukyoku_event_id WHERE v.reason = 'end_kyoku'",
    )) {
      (byEvent[r['ryukyoku_event_id'] as int] ??= []).add(r);
    }
    final diffs = <String>[];
    byEvent.forEach((id, rows) {
      final got = ryukyokuChanges([
        for (var i = 0; i < 4; i++)
          if (rows[i]['is_tenpai'] == 1) i,
      ]);
      final want = [for (final r in rows) r['tenpai_points'] as int];
      if ('$got' != '$want') diffs.add('event $id: 計算=$got 記録=$want');
    });
    expectNoDiff(byEvent.length, 5000, diffs);
  }, skip: skip);

  test('次の局が nextKyokuOf・終局が isFinalKyoku と一致する', () {
    final wins = <int, Set<int>>{};
    for (final r in db.select(
      'SELECT e.kyoku_id AS k, a.actor_player_id AS p FROM agari_event a '
      'JOIN event e ON e.id = a.event_id',
    )) {
      (wins[r['k'] as int] ??= {}).add(r['p'] as int);
    }
    final tenpai = <int, Set<int>>{};
    for (final r in db.select(
      'SELECT e.kyoku_id AS k, p.player_id AS p FROM ryukyoku_player p '
      'JOIN event e ON e.id = p.ryukyoku_event_id WHERE p.is_tenpai = 1',
    )) {
      (tenpai[r['k'] as int] ??= {}).add(r['p'] as int);
    }
    final foul = {
      for (final r in db.select('SELECT kyoku_id AS k FROM foul_play'))
        r['k'] as int,
    };
    KyokuPosition posOf(Row r) {
      final p = parseRound(r['round'] as String);
      return (
        roundWind: p.roundWind,
        kyokuNum: p.kyokuNum,
        honba: r['honba_count'] as int,
      );
    }

    final byGame = <int, List<Row>>{};
    for (final r in db.select('SELECT * FROM kyoku ORDER BY game_id, id')) {
      (byGame[r['game_id'] as int] ??= []).add(r);
    }
    final diffs = <String>[];
    var n = 0;
    for (final kyokus in byGame.values) {
      for (var i = 0; i < kyokus.length; i++) {
        final k = kyokus[i];
        final id = k['id'] as int;
        if (foul.contains(id)) continue; // 反則で終わった局は規定が別
        n++;
        final now = posOf(k);
        final cont = dealerContinuesAfter(
          dealer: k['oya_player_id'] as int,
          winners: wins[id] ?? const {},
          tenpaiSeats: tenpai[id] ?? const {},
        );
        final over = isFinalKyoku(now.roundWind, now.kyokuNum) && !cont;
        final last = i == kyokus.length - 1;
        if (over != last) {
          diffs.add('kyoku $id $now: 終局 計算=$over 記録=$last');
          continue;
        }
        if (last) continue;
        final next = nextKyokuOf(
          now,
          isWin: wins.containsKey(id),
          dealerContinues: cont,
        );
        final want = posOf(kyokus[i + 1]);
        if (next != want) diffs.add('kyoku $id: 計算=$next 記録=$want');
      }
    }
    expectNoDiff(n, 25000, diffs);
  }, skip: skip);

  test('試合の順位とポイントが settleGame と一致する', () {
    // 席順(起家から)は最初の局の自風で決まる
    final wind = <(int, int), String>{};
    for (final r in db.select(
      'SELECT k.game_id AS g, p.player_id AS p, p.player_wind AS w '
      'FROM kyoku_player_result p JOIN kyoku k ON k.id = p.kyoku_id '
      'WHERE k.id IN (SELECT MIN(id) FROM kyoku GROUP BY game_id)',
    )) {
      wind[(r['g'] as int, r['p'] as int)] = r['w'] as String;
    }
    final byGame = <int, List<Row>>{};
    for (final r in db.select('SELECT * FROM game_player_result')) {
      (byGame[r['game_id'] as int] ??= []).add(r);
    }
    final diffs = <String>[];
    byGame.forEach((id, rows) {
      String w(Row r) => wind[(id, r['player_id'] as int)] ?? '';
      final seats = [...rows]..sort((a, b) => w(a).compareTo(w(b)));
      final scores = [for (final r in seats) r['score'] as int];
      final got = settleGame(
        scores: scores,
        // 記録の持ち点は、場に残ったリーチ棒を配る前の値
        pot: 100000 - scores.reduce((a, b) => a + b),
      );
      // 記録の順位は同点なら同じ数字
      int rankOf(int i) => scores.where((s) => s > scores[i]).length + 1;
      for (var i = 0; i < 4; i++) {
        final pts = (seats[i]['league_points'] as num).toDouble();
        if ((got.points[i] - pts).abs() > 0.01 ||
            rankOf(i) != seats[i]['rank'] ||
            scores[got.ranking[(seats[i]['rank'] as int) - 1]] != scores[i]) {
          diffs.add(
            'game $id: 計算=${got.points}/${got.ranking} 記録='
            '${[for (final r in seats) (r['score'], r['league_points'], r['penalty_league_points'], r['rank'])]}',
          );
          break;
        }
      }
    });
    expectNoDiff(byGame.length, 2000, diffs);
  }, skip: skip);

  test('副露の表記(ポン・チー・大明槓・暗槓・加槓)が一致する', () {
    final seat = <(int, int), int>{};
    for (final r in db.select('SELECT * FROM kyoku_player_result')) {
      seat[(r['kyoku_id'] as int, r['player_id'] as int)] =
          int.parse((r['player_wind'] as String)[0]) - 1;
    }
    final diffs = <String>[];
    var n = 0;
    void check(Row r, String got) {
      n++;
      final want = r['block'] as String;
      if (_canonical(got) != _canonical(want)) {
        diffs.add('event ${r['event_id']}: 計算=$got 記録=$want');
      }
    }

    int tileOf(Row r) => Tile.parse(r['tile'] as String).single;
    Iterable<Row> rows(String table) => db.select(
      'SELECT t.*, e.kyoku_id AS k FROM $table t '
      'JOIN event e ON e.id = t.event_id',
    );
    final pons = <(int, int, int), Meld>{};
    for (final table in ['pon_event', 'daiminkan_event']) {
      for (final r in rows(table)) {
        final k = r['k'] as int;
        final actor = r['actor_player_id'] as int;
        final from = seat[(k, r['target_player_id'] as int)]!;
        final m = Meld(
          type: table == 'pon_event' ? MeldType.pon : MeldType.minkan,
          tiles: parseBlockTiles(r['block'] as String)..sort(Tile.compare),
          fromSeat: from,
          calledTile: tileOf(r),
        );
        if (table == 'pon_event') {
          pons[(k, actor, Tile.normalize(m.calledTile))] = m;
        }
        check(
          r,
          callBlock(
            tiles: m.tiles,
            calledTile: m.calledTile,
            relative: (from - seat[(k, actor)]! + 4) % 4,
          ),
        );
      }
    }
    for (final r in rows('chi_event')) {
      final tiles = parseBlockTiles(r['block'] as String)..sort(Tile.compare);
      check(r, chiBlock(tiles: tiles, calledTile: tileOf(r)));
    }
    for (final r in rows('ankan_event')) {
      final kind = Tile.normalize(tileOf(r));
      check(r, ankanBlock([kind, kind, kind, Tile.redOf(kind)]));
    }
    for (final r in rows('shominkan_event')) {
      final k = r['k'] as int;
      final actor = r['actor_player_id'] as int;
      final pon = pons[(k, actor, Tile.normalize(tileOf(r)))]!;
      check(
        r,
        shominkanBlock(
          meld: Meld(
            type: MeldType.kakan,
            tiles: [...pon.tiles, tileOf(r)],
            fromSeat: pon.fromSeat,
            calledTile: pon.calledTile,
          ),
          actorSeat: seat[(k, actor)]!,
        ),
      );
    }
    expectNoDiff(n, 30000, diffs);
  }, skip: skip);
}

/// 副露の表記を1牌ずつに開く('1-1-11m' と '1m-1m-1m1m' を同じにする)。
/// 手から出した5の赤と通常の並びは記録ごとに違うので、赤を後ろへ揃える。
String _canonical(String block) {
  final out = <String>[];
  final pending = <String>[];
  var mark = '';
  for (final ch in block.split('')) {
    if (ch == '-') {
      mark = '-';
    } else if (ch == '_') {
      out.add('_');
    } else if ('mpsz'.contains(ch)) {
      out.addAll(pending.map((d) => '$d$ch'));
      pending.clear();
    } else {
      pending.add('$mark$ch');
      mark = '';
    }
  }
  final own5 = [
    for (var i = 0; i < out.length; i++)
      if (RegExp('^[05][mps]\$').hasMatch(out[i])) i,
  ];
  final sorted = [for (final i in own5) out[i]]..sort((a, b) => b.compareTo(a));
  for (var i = 0; i < own5.length; i++) {
    out[own5[i]] = sorted[i];
  }
  return out.join(' ');
}

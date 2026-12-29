@Tags(['smoke'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/tile.dart';
import 'package:mahjong_taku/paifu/kyoku_state.dart';
import 'package:mahjong_taku/paifu/paifu_db.dart';
import 'package:mahjong_taku/record/record_engine.dart';

/// 実DBの局を記録エンジンに1手ずつ入力し直し、
/// - 記録エンジンの制限(鳴き・リーチ・フリテン・裏ドラの枚数など)が実際の対局を断らない
/// - 終局時の点数と、書き出した牌譜が元の記録と同じ
/// ことを確かめる。SMOKE_DB=/path/to/database.sqlite3 を渡したときだけ動く。
void main() {
  const dbPath = String.fromEnvironment('SMOKE_DB');
  // 何局に1局を調べるか(1 で全局)
  const step = int.fromEnvironment('SMOKE_STEP', defaultValue: 1);
  final skip = dbPath.isEmpty || !File(dbPath).existsSync()
      ? 'SMOKE_DB が未指定のためスキップ'
      : null;

  test(
    '実DBの局を記録し直すと、点数と牌譜が元と一致する',
    () {
      // 記録側に食い違いがある局(docs/paifu-db-notes.md)。
      // 24250: 積み場の300点が無い / 5351: 手に無い牌の手出し /
      // 19584: リーチ者がノーテン扱い / 25706: チーが順子になっていない
      const recordErrors = {24250, 5351, 19584, 25706};
      final db = PaifuDb.open(dbPath);
      final diffs = <String>[];
      var checked = 0;
      var n = 0;
      for (final season in db.seasons()) {
        for (final stage in db.stages(season.id)) {
          for (final date in db.dates(stage.id)) {
            for (final game in db.games(stage.id, date)) {
              if (n++ % step != 0) continue;
              final players = db.gamePlayers(game.id);
              final kyokus = db.kyokus(game.id);
              for (var i = 0; i < kyokus.length; i++) {
                final k = kyokus[i];
                final evs = db.kyokuEvents(k.id);
                if (recordErrors.contains(k.id) || hasTileCountFoul(evs)) {
                  continue;
                }
                checked++;
                final diff = _replayAndCompare(
                  k,
                  evs,
                  players,
                  kyokuStartScores(db, players, kyokus, i),
                  db.kyokuEndScores(k.id),
                );
                if (diff != null) diffs.add('kyoku ${k.id}: $diff');
              }
            }
          }
        }
      }
      db.close();
      // ignore: avoid_print
      print('記録し直し $checked 局・食い違い ${diffs.length} 件');
      expect(checked, greaterThan(20000 ~/ step));
      expect(diffs, isEmpty, reason: diffs.take(25).join('\n'));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 9)),
  );
}

/// 食い違いの説明。無ければ null
String? _replayAndCompare(
  PaifuKyoku k,
  List<PaifuEvent> evs,
  List<PaifuPlayer> players,
  List<int> startScores,
  Map<int, int> endScores,
) {
  final seatOf = {for (var s = 0; s < 4; s++) players[s].id: s};
  final e = RecordEngine(
    names: [for (final p in players) p.name],
    roundWind: k.roundWind,
    kyokuNum: k.kyokuNumber,
    honba: k.honba,
    carriedSticks: k.reachSticks,
    startScores: startScores,
  );
  int one(String s) => Tile.parse(s).single;
  final ura = <int>[];
  for (final ev in evs) {
    final seat = seatOf[ev.actorPlayerId] ?? -1;
    List<int> fromHand() {
      final tiles = parseBlockTiles(ev.block!);
      Tile.takeFrom(tiles, one(ev.tile!));
      return tiles;
    }

    try {
      switch (ev.type) {
        case 'haipai':
          e.editHand(seat, Tile.parse(ev.hand!));
        case 'dora_indicator':
          final ind = one(ev.doraIndicator!);
          ev.doraType == 'ura'
              ? ura.add(ind)
              : e.tapDora(Tile.doraFromIndicator(ind));
        case 'draw':
          if (e.currentSeat != seat) return 'ツモ番が違う(${ev.order})';
          e.draw(one(ev.tile!));
        case 'discard':
          e.discard(
            one(ev.tile!),
            riichi: ev.reachDeclaration,
            tsumogiri: ev.tsumogiri,
          );
        case 'pon':
          e.pon(seat, red: fromHand().any(Tile.isRed));
        case 'chi':
          e.chi(fromHand());
        case 'daiminkan':
          e.daiminkan(seat);
        case 'ankan':
          e.ankan(Tile.normalize(parseBlockTiles(ev.block!).first));
        case 'shominkan':
          e.kakan(Tile.normalize(one(ev.tile!)));
        case 'tsumo':
          e.tsumoWin(hand13: List.of(e.seats[seat].known), uraIndicators: ura);
        case 'ron':
          e.ronWin(
            winner: seat,
            hand13: List.of(e.seats[seat].known),
            ura: ura,
          );
        case 'ryukyoku':
          e.ryukyoku([
            for (final (id, tenpai, _) in ev.ryukyokuPlayers)
              if (tenpai) seatOf[id]!,
          ]);
      }
    } on StateError catch (err) {
      return '${ev.type}(${ev.order}) ${err.message}';
    }
  }
  final r = e.result;
  if (r == null) return '局が終わっていない';
  final want = [for (final p in players) endScores[p.id]];
  if ('$want' != '${r.endScores}') return '点数 記録=$want 計算=${r.endScores}';

  // 牌譜: 打牌・鳴き・裏ドラ・和了を並び順どおりに比べる
  // (表ドラ表示の赤5は記録エンジンでは区別しない)
  const types = {'draw', 'discard', 'pon', 'chi', 'daiminkan', 'tsumo', 'ron'};
  final out = (e.exportKyokuJson()['events'] as List).cast<Map>();
  final got = [
    for (final o in out)
      if (types.contains(o['type']))
        '${o['type']} ${o['actor_player_id']} ${o['tile'] ?? o['winning_tile']}'
            ' ${o['points'] ?? ''}',
  ];
  final db = [
    for (final ev in evs)
      if (types.contains(ev.type))
        '${ev.type} ${seatOf[ev.actorPlayerId]} ${ev.tile ?? ev.winningTile}'
            ' ${ev.points ?? ''}',
  ];
  for (var i = 0; i < db.length; i++) {
    if (i >= got.length || got[i] != db[i]) {
      return '牌譜 記録=${db[i]} 出力=${i < got.length ? got[i] : 'なし'}';
    }
  }
  final uraOut = [
    for (final o in out)
      if (o['dora_type'] == 'ura') one(o['dora_indicator'] as String),
  ];
  return '$uraOut' == '$ura' ? null : '裏ドラ 記録=$ura 出力=$uraOut';
}

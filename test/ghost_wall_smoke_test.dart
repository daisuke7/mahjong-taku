@Tags(['smoke'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/paifu/ghost.dart';
import 'package:mahjong_taku/paifu/kyoku_state.dart';
import 'package:mahjong_taku/paifu/paifu_db.dart';
import 'package:mahjong_taku/paifu/replay_session.dart';
import 'package:sqlite3/sqlite3.dart';

/// 実DB(konoui/m-league-game-db)全局で山の再構成が通るかのスモーク。
/// SMOKE_DB=/path/to/database.sqlite3 を渡したときだけ動く。
void main() {
  const dbPath = String.fromEnvironment('SMOKE_DB');

  test('実DB全局: ゴースト用の山を再構成できる(欠損局のみ許容)', () async {
    if (dbPath.isEmpty || !File(dbPath).existsSync()) {
      markTestSkipped('SMOKE_DB が未指定のためスキップ');
      return;
    }
    final db = PaifuDb.open(dbPath);
    final raw = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    var kyokus = 0;
    var failures = 0;
    final reasons = <String, int>{};
    try {
      final gameIds = [
        for (final r in raw.select('SELECT id FROM game ORDER BY id'))
          r['id'] as int,
      ];
      for (final gameId in gameIds) {
        final players = db.gamePlayers(gameId);
        if (players.length != 4) continue;
        final seatOf = {for (var i = 0; i < 4; i++) players[i].id: i};
        for (final k in db.kyokus(gameId)) {
          kyokus++;
          final events = db.kyokuEvents(k.id);
          final dealer = seatOf[k.parentPlayerId] ?? 0;
          try {
            buildGhostWall(events: events, seatOf: seatOf, dealer: dealer);
          } on StateError catch (e) {
            failures++;
            reasons[e.message] = (reasons[e.message] ?? 0) + 1;
          }
        }
      }
    } finally {
      db.close();
      raw.dispose();
    }
    // 既知の欠損は「配牌欠落の反則局」のみ。それ以外の失敗は表記の
    // 取りこぼしなので落とす。
    // ignore: avoid_print
    print('kyokus=$kyokus failures=$failures reasons=$reasons');
    expect(kyokus, greaterThan(20000));
    expect(failures, lessThanOrEqualTo(2), reason: '$reasons');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('実DB: 少牌・多牌の判定が反則の記録と一致し、反則のあった試合を通しで再生できる', () async {
    if (dbPath.isEmpty || !File(dbPath).existsSync()) {
      markTestSkipped('SMOKE_DB が未指定のためスキップ');
      return;
    }
    final db = PaifuDb.open(dbPath);
    final raw = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      final detected = <int>{
        for (final r in raw.select('SELECT id FROM kyoku'))
          if (hasTileCountFoul(db.kyokuEvents(r['id'] as int))) r['id'] as int,
      };
      final recorded = <int>{
        for (final r in raw.select(
          "SELECT kyoku_id FROM foul_play WHERE foul_type IN ('少牌', '多牌')",
        ))
          r['kyoku_id'] as int,
      };
      // ignore: avoid_print
      print(
        '判定のみ=${detected.difference(recorded)} '
        '記録のみ=${recorded.difference(detected)} 一致=${detected.intersection(recorded).length}',
      );
      expect(detected, containsAll(recorded));

      final gameIds = [
        for (final r in raw.select(
          'SELECT DISTINCT k.game_id AS g FROM foul_play f '
          'JOIN kyoku k ON k.id = f.kyoku_id',
        ))
          r['g'] as int,
      ];
      var hands = 0;
      for (final gameId in gameIds) {
        final players = db.gamePlayers(gameId);
        final kyokus = db.kyokus(gameId);
        for (var seat = 0; seat < 4; seat++) {
          final session = ReplaySession(
            db: PaifuDb.open(dbPath),
            gameId: gameId,
            youSeat: seat,
            speed: 0,
          );
          final ends = <GameView>[];
          final finished = Completer<void>();
          final sub = session.views.listen((v) {
            if (v.phase == 'handEnd') ends.add(v);
            if (v.phase == 'gameEnd' && !finished.isCompleted) {
              finished.complete();
            }
          });
          final run = session.run();
          await finished.future.timeout(const Duration(seconds: 30));
          expect(ends.length, kyokus.length, reason: 'game $gameId');
          for (var i = 0; i < kyokus.length; i++) {
            final score = db.kyokuEndScores(kyokus[i].id);
            expect(ends[i].handResult!.scores, [
              for (final p in players) score[p.id],
            ], reason: 'game $gameId kyoku ${kyokus[i].id}');
          }
          hands += ends.length;
          await sub.cancel();
          await session.dispose();
          await run;
        }
      }
      // ignore: avoid_print
      print('通し再生: ${gameIds.length} 試合 x 4 席 = $hands 局');
    } finally {
      db.close();
      raw.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}

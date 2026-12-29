/// 自分の牌譜ファイル(対戦の保存・手動記録)の読み出し。
/// 保存先のフォルダが違うだけなので、一覧と1試合の読み込みはここを共有する。
library;

import 'dart:convert';
import 'dart:io';

import 'own_paifu_format.dart';

/// 一覧表示用の1試合の要約
class OwnPaifuSummary {
  final String id; // 'MY_20260727_213045' / 'REC_20260729_213045'
  final String date; // '2026-07-27'
  final List<String> names; // 席順(1局目の東南西北)
  final List<int> lastScores; // 最終(または最新局終了時)の点数
  final int kyokuCount;
  final bool finished;

  const OwnPaifuSummary({
    required this.id,
    required this.date,
    required this.names,
    required this.lastScores,
    required this.kyokuCount,
    required this.finished,
  });
}

/// [dir] に保存済みの試合一覧(新しい順)。壊れたファイルは読み飛ばす。
Future<List<OwnPaifuSummary>> listOwnPaifu(Directory dir) async {
  if (!await dir.exists()) return const [];
  final summaries = <OwnPaifuSummary>[];
  await for (final e in dir.list()) {
    if (e is! File || !e.path.endsWith('.json')) continue;
    try {
      final g = await _readOwnPaifu(e);
      final kyokus = (g['kyokus'] as List);
      if (kyokus.isEmpty) continue;
      final results = g['results'] as List?;
      final lastScores = results != null
          ? [for (final r in results) (r as Map)['score'] as int]
          : ((kyokus.last as Map)['end_scores'] as List).cast<int>();
      summaries.add(
        OwnPaifuSummary(
          id: g['id'] as String,
          date: g['date'] as String,
          names: (g['names'] as List).cast<String>(),
          lastScores: lastScores,
          kyokuCount: kyokus.length,
          finished: g['finished'] as bool? ?? false,
        ),
      );
    } catch (_) {
      // 壊れたファイルは一覧に出さない
    }
  }
  summaries.sort((a, b) => b.id.compareTo(a.id)); // IDが日時なので新しい順
  return summaries;
}

Future<Map<String, dynamic>> _readOwnPaifu(File f) async => migrateOwnPaifu(
  (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>(),
);

/// 1試合の牌譜を削除する。無い・消せないときは何もしない。
Future<void> deleteOwnPaifu(File f) async {
  try {
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

/// 1試合の牌譜を読み込み、現在の版に繰り上げる。無い・壊れているなら null。
Future<Map<String, dynamic>?> loadOwnPaifu(File f) async {
  try {
    if (!await f.exists()) return null;
    return await _readOwnPaifu(f);
  } catch (_) {
    return null;
  }
}

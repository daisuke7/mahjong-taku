/// 手動で記録した牌譜の保存(「✍️ 記録した牌譜」タイルのデータ源)。
///
/// MyPaifuStore と同じ本家DBスキーマ互換JSON(1試合1ファイル)。ID接頭辞は
/// `REC_`。記録画面が局終了ごとに [save] で全体を書き直す(記録エンジンが
/// 全局を持っているため追記管理は不要)。読み出しは MyPaifuSource がそのまま
/// 使える(同じ形のJSONなので)。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../paifu/own_paifu_format.dart';
import '../paifu/own_paifu_files.dart';
import '../features.dart';

class RecPaifuStore {
  RecPaifuStore._();

  /// テスト用の保存先上書き
  static Directory? dirOverride;

  static Future<Directory> _dir() async {
    if (dirOverride != null) return dirOverride!;
    final d = await getApplicationSupportDirectory();
    return Directory('${d.path}/rec_paifu');
  }

  static Future<File> _file(String id) async =>
      File('${(await _dir()).path}/$id.json');

  /// 新しい記録のIDを発行する(現在時刻ベース)
  static String newId() => 'REC_${ownPaifuStamp(DateTime.now())}';

  /// 1試合分を保存(全体上書き)。[game] は RecordEngine.buildGameJson の形。
  /// 保存失敗は記録の進行を止めない(false を返すだけ)。
  static Future<bool> save(String id, Map<String, dynamic> game) async {
    if (!Features.localFiles) return false;
    try {
      final f = await _file(id);
      await f.parent.create(recursive: true);
      await f.writeAsString(
        jsonEncode(
          stampOwnPaifuFormat({
            'id': id,
            'date': ownPaifuDate(DateTime.now()),
            ...game,
          }),
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 保存済みの一覧(新しい順)。壊れたファイルは読み飛ばす。
  static Future<List<OwnPaifuSummary>> listGames() async {
    if (!Features.localFiles) return const [];
    return listOwnPaifu(await _dir());
  }

  /// 1試合の牌譜を読み込む(MyPaifuSource に渡す)。無ければ null。
  static Future<Map<String, dynamic>?> loadGame(String id) async {
    if (!Features.localFiles) return null;
    try {
      return await loadOwnPaifu(await _file(id));
    } catch (_) {
      return null;
    }
  }

  static Future<void> deleteGame(String id) async {
    if (!Features.localFiles) return;
    try {
      final f = await _file(id);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}

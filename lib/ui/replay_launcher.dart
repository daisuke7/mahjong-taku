import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../paifu/paifu_db.dart';
import '../paifu/paifu_store.dart';
import '../paifu/replay_session.dart';
import 'game_screen.dart';

/// 再生を始めてビューアを開く。開く前に元の画面が消えていたら、再生を片付けて終わる。
Future<void> openReplay(BuildContext context, ReplaySession session) async {
  if (!context.mounted) {
    await session.dispose();
    return;
  }
  unawaited(session.run());
  await Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => GameScreen(session: session)),
  );
}

/// 牌譜DBの試合をビューアで開く。
/// 再生セッションは自前の DB 接続を持つ(一覧・クイズ用の接続と寿命を分ける)。
Future<void> openDbReplay(
  BuildContext context, {
  required int gameId,
  required int youSeat,
  required String matchLabel,
  required String mLeagueGameId,
  int startKyoku = 0,
}) async {
  final f = await PaifuStore.dbFile();
  if (!context.mounted) return;
  await openReplay(
    context,
    ReplaySession(
      db: PaifuDb.open(f.path),
      gameId: gameId,
      youSeat: youSeat,
      matchLabel: matchLabel,
      mLeagueGameId: mLeagueGameId,
      startKyoku: startKyoku,
    ),
  );
}

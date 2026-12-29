import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 二重実装の機械検査(CLAUDE.md §2 の「同じ計算を 2 箇所に書かない」の見張り)。
///
/// 同じ値を出している間は誰も気づかないので、人の監査(pre-publish-review §3.5)を
/// 待たずに、重複しやすい「式・リテラル」が決まったファイル以外に現れた瞬間に
/// 赤くする。2026-11-09 の監査で 11 件が溜まっていた反省から導入
/// (docs/failure-log.md 2026-11-09)。
///
/// 新しい共有関数を作ったら、その本体にしか現れない式・リテラルをここに足す。
/// 許可ファイルを増やすのは「その式を使わざるを得ない理由」がある時だけで、
/// 普通は共有関数を呼ぶ側に直す。
void main() {
  // (正規表現, 許可するファイル, 何の重複か)
  final rules = <(RegExp, Set<String>, String)>[
    (
      RegExp(r'\(1 << \(2 \+'),
      {'lib/engine/score.dart'},
      '基本点の式 fu × 2^(2+han) は basePointsOf だけが持つ',
    ),
    (
      RegExp(r'\+ 99\) ~/ 100'),
      {'lib/engine/score.dart'},
      '100点単位の切り上げは ceil100 だけが持つ',
    ),
    (
      RegExp(r'50000, 10000, -10000, -30000'),
      {'lib/engine/score.dart'},
      'Mリーグ順位点の表は mleagueRankBonus だけ',
    ),
    (
      RegExp(r'Tile\.normalize\(t\) == d\)\.length'),
      {'lib/engine/yaku.dart'},
      'ドラ枚数を数えるループは countDora だけ',
    ),
    (
      RegExp(
        r'\{\s*for \(final ind in [^)]*\)\s*(Tile\.)?doraFromIndicator\(ind\),?\s*\}',
      ),
      {'lib/engine/tile.dart'},
      'ドラ種集合の内包表記は Tile.doraKinds だけ',
    ),
    (
      RegExp(r'Tile\.isDragon\(\w+\) \? 1 : 0'),
      {'lib/engine/yaku.dart'},
      '役牌の翻数の足し算は yakuhaiHan だけ',
    ),
    (
      // 説明文(///)に書いた式は数えない
      RegExp(r'^(?!\s*//).*- [\w.]+ \+ 4\) % 4', multiLine: true),
      {'lib/engine/models.dart'},
      '相対席・自風の式は relativeSeatOf / seatWindOf だけ',
    ),
    (
      RegExp(r'\bcalcWaits\('),
      // ai.dart は受け入れ枚数の比較だけに使う(理由は同ファイルのコメント)
      {'lib/engine/hand.dart', 'lib/engine/ai.dart'},
      '聴牌・待ちは calcLiveWaits で求める(calcWaits は内部部品)',
    ),
    (
      RegExp(r'[kK]yoku(Num)?(\+\+| > 4| == 4)'),
      {'lib/engine/kyoku_progress.dart'},
      '次局・最終局の判定は nextKyokuOf / isFinalKyoku だけ',
    ),
    (
      RegExp(r'\b\w+ / 24\b|/ 16\.2\b|w \* 0\.3[46]\b'),
      {'lib/ui/widgets/table_layout.dart'},
      '卓の寸法(河の牌幅・手牌の牌幅・中央パネル幅)は tableLayoutOf だけ',
    ),
    (
      RegExp(r"'東', '南', '西', '北'"),
      {'lib/engine/tile.dart'},
      '風の名前の表は windNames / Tile.displayName だけ',
    ),
    (
      RegExp(r"'白', '發', '中'"),
      {'lib/engine/tile.dart'},
      '三元牌の名前の表は Tile.displayName だけ',
    ),
    (
      RegExp(r"'CPU 東子'"),
      {'lib/engine/display_text.dart'},
      'CPU 名の表は cpuPlayerNames だけ',
    ),
    (
      RegExp(r'3 => 0,'),
      {'lib/engine/paifu_record.dart'},
      '鳴いた牌の位置(上家=先頭/対面=2番目/下家=末尾)は calledTilePosition だけ',
    ),
    (
      RegExp(r'6 - pairs'),
      {'lib/engine/hand.dart'},
      '七対子のシャンテン数は chiitoiShanten だけ',
    ),
    (
      RegExp(r'13 - kinds'),
      {'lib/engine/hand.dart'},
      '国士無双のシャンテン数は kokushiShanten だけ',
    ),
    (
      RegExp(r'\b(4 => (Tile\.)?red5m|13 => (Tile\.)?red5p)'),
      {'lib/engine/tile.dart'},
      '5 → 赤5 の対応は Tile.redOf だけ',
    ),
    (
      RegExp(r'indexWhere\(\s*\(\w+\) => (Tile\.)?normalize\('),
      {'lib/engine/tile.dart'},
      '実物優先・同種で代用する1枚抜きは Tile.takeFrom だけ',
    ),
    (
      RegExp(r'ceil100\(base \* '),
      {'lib/engine/score.dart'},
      '基本点からの支払い額は paymentFromBase だけ',
    ),
    (
      RegExp(r'\b25000\b'),
      {'lib/engine/score.dart'},
      '開始時の持ち点は mleagueStartScore だけ',
    ),
    (
      RegExp(r'p2\(\w+\.month\)'),
      {'lib/paifu/own_paifu_format.dart'},
      '自分牌譜の日時・日付の書式は ownPaifuStamp / ownPaifuDate だけ',
    ),
    (
      RegExp(r"kyokus\.last as Map\)\['end_scores'\]"),
      {'lib/paifu/own_paifu_files.dart'},
      '自分牌譜の一覧の要約は listOwnPaifu だけ',
    ),
    (
      RegExp(r'[hH]eight > \w+\.(maxW|w)idth'),
      {'lib/ui/widgets/table_layout.dart'},
      '縦長かどうかの判定は isPortraitSize だけ',
    ),
    (
      RegExp(r'unawaited\(session\.run\(\)\)'),
      {'lib/ui/replay_launcher.dart'},
      '牌譜の再生を始めてビューアを開く処理は openReplay / openDbReplay だけ',
    ),
    (
      RegExp(r'sortKey\([^)]*\) - '),
      {'lib/engine/tile.dart'},
      '理牌の比較は Tile.compare だけ',
    ),
    (
      RegExp(r'\b13 \* '),
      {'lib/engine/yaku.dart'},
      '役満を翻数に直す式は WinScore.recordHan だけ',
    ),
    (
      RegExp(r"'(dora_type': ura|is_yakuman': |is_tenpai': )"),
      {'lib/engine/paifu_record.dart'},
      '牌譜イベント(ドラ表示・和了・流局)の JSON は paifu_record.dart の関数だけ',
    ),
    (
      RegExp(r'every\(\s*\(\w+\) => \w+\.keepsConcealed'),
      {'lib/engine/meld.dart'},
      '門前の判定は isMenzenWith だけ',
    ),
    (
      RegExp(r'\.castEmote = '),
      {'lib/engine/ai.dart'},
      'CPU を席に着ける処理は seatCpu だけ',
    ),
    (
      RegExp(r'onEmoteFromClient = '),
      {'lib/net/host.dart'},
      'ゲストを席に着ける処理は HostServer._seatClient だけ',
    ),
    (
      RegExp(r"RegExp\('\^t'\)"),
      {'lib/paifu/paifu_db.dart'},
      "和了牌の先頭の 't' を除く処理は winningTileValue だけ",
    ),
    (
      RegExp(r'0xFFE57373'),
      {'lib/ui/widgets/result_overlay.dart'},
      '点数の増減の色は signColor だけ',
    ),
    (
      RegExp(r'\.\.\.m\.tiles,?\s*\]'),
      {'lib/engine/meld.dart'},
      '副露の牌を集める処理は meldTilesOf だけ',
    ),
    (
      RegExp(r'\bukeireMap\('),
      {'lib/engine/advisor.dart'},
      '打牌後の受け入れは ukeireAfterDiscard で求める(ukeireMap は内部部品)',
    ),
    (
      RegExp(r'\bthreatRisk\('),
      {'lib/engine/advisor.dart'},
      '脅威すべてに対する安全度は worstRisk で求める',
    ),
    (
      RegExp(r'paifuRecorder = MyPaifuStore'),
      {'lib/paifu/my_paifu_store.dart'},
      '牌譜を記録しながら対局を始める処理は runWithPaifu だけ',
    ),
    (
      RegExp(r"'この端末では利用できません'"),
      {'lib/net/transport.dart'},
      '経路の開始と失敗理由は startLink / linkUnsupported だけ',
    ),
    (
      RegExp(r"(ame|hostName)\}?の卓'"),
      {'lib/net/protocol.dart'},
      '部屋名の付け方は roomNameOf だけ',
    ),
    (
      RegExp(r"json\['rev'\]"),
      {'lib/session/suspend.dart'},
      '復帰データのリビジョンの読み取りは revisionOf だけ',
    ),
    (
      RegExp(r"'(タンヤオ|断么九|平和|ピンフ|混一色|ホンイツ)'[,:] \(?(menzen|isMenzen|\d)"),
      {'lib/engine/yaku.dart'},
      '役の翻数は yakuHanTable だけ',
    ),
    (
      RegExp(r'Colors\.red,\s*shape: BoxShape\.circle'),
      {'lib/ui/widgets/table_widgets.dart'},
      'リーチ棒の描画は RiichiStick だけ',
    ),
    (
      RegExp(r'\* 100\)\.toStringAsFixed\(1\)\}%'),
      {'lib/bench/jev_report.dart'},
      '割合の表記は percentLabel だけ',
    ),
    (
      RegExp(r"\+ 1\}z\$|round\.substring\("),
      {'lib/engine/kyoku_progress.dart'},
      '局の表記(2z3)の書き読みは roundNotation / parseRound だけ',
    ),
    (
      RegExp(r"^(?!\s*//).*\(責任払い\)'", multiLine: true),
      {'lib/engine/payout.dart'},
      '責任払いの名称は winPayout だけが付ける',
    ),
    (
      RegExp(r'isKan\)\.length == 4'),
      {'lib/engine/payout.dart'},
      '四槓子の包の判定は paoMarks だけ',
    ),
    (
      RegExp(r'\bankanKeepsComposition\('),
      {'lib/engine/hand.dart'},
      'リーチ後の暗槓の条件は riichiAnkanAllowed だけ',
    ),
    (
      RegExp(r'\(dora? - base \+ 8\) % 9|\(d - base \+ 8\) % 9'),
      {'lib/engine/tile.dart'},
      'ドラ → 表示牌の逆算は Tile.indicatorFromDora だけ',
    ),
    (RegExp(r"倍役満'"), {'lib/engine/score.dart'}, '役満の名称は yakumanLabel だけ'),
    (
      RegExp(r"\|\$\{?round|\}\|\$_?honba"),
      {'lib/paifu/favorite_store.dart'},
      '局のお気に入りキーは FavoriteStore.keyOf だけ',
    ),
    (
      RegExp(r"^(?!\s*//).*'第\$\{?[\w.+ ]+\}?試合", multiLine: true),
      {'lib/engine/display_text.dart'},
      '「第N試合」は gameNumberLabel だけ',
    ),
    (
      RegExp(r"'▲\$"),
      {'lib/engine/display_text.dart'},
      'ポイントの表記(▲)は formatPt だけ',
    ),
    (
      RegExp(r'isAllLastEnd &&'),
      {'lib/record/record_engine.dart'},
      '手動記録の半荘終了の判定は RecordEngine.isGameOver だけ',
    ),
    (
      RegExp(r'でつながる四人打ち'),
      {'lib/features.dart'},
      'アプリの一言説明は Features.tagline だけ',
    ),
    (
      RegExp(r'SuspendStore\.loadHost\('),
      {'lib/ui/widgets/resume_banner.dart'},
      '中断した対局の読み込みは ResumeBanner だけ',
    ),
  ];

  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();
  test('lib/ の Dart ファイルを読めている', () {
    expect(files, isNotEmpty, reason: 'lib/ をプロジェクトルートから読めていない');
  });

  for (final (pattern, allowed, what) in rules) {
    test(what, () {
      final hits = <String>[];
      for (final f in files) {
        if (pattern.hasMatch(f.readAsStringSync())) hits.add(f.path);
      }
      // 本体が消えていたら、式が別の場所へ移った(=この規則を直す)
      expect(
        hits.where(allowed.contains),
        isNotEmpty,
        reason: '$what のはずが、許可ファイル $allowed に式が無い。本体を移したなら規則を更新する',
      );
      final violations = hits.where((p) => !allowed.contains(p)).toList();
      expect(
        violations,
        isEmpty,
        reason:
            '二重実装の疑い: $what。\n'
            '  $violations\n'
            '  CLAUDE.md §2 の置き場所の関数を呼ぶ形に直す',
      );
    });
  }
}

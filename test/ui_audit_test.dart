import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/display_text.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/engine/resume.dart';
import 'package:mahjong_taku/engine/score.dart';
import 'package:mahjong_taku/paifu/paifu_db.dart';
import 'package:mahjong_taku/paifu/replay_session.dart';
import 'package:mahjong_taku/record/record_engine.dart';
import 'package:mahjong_taku/session/suspend.dart';
import 'package:mahjong_taku/session/suspend_store.dart';
import 'package:mahjong_taku/ui/game_screen.dart';
import 'package:mahjong_taku/ui/paifu_home_screen.dart';
import 'package:mahjong_taku/ui/record_screen.dart';
import 'package:mahjong_taku/ui/widgets/result_overlay.dart';
import 'package:mahjong_taku/ui/widgets/resume_banner.dart';
import 'package:mahjong_taku/ui/widgets/tile_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart' show t;
import 'paifu_fixture.dart';

/// 画面側の処理が、エンジンの規則・表示と食い違わないこと(lib/ui/ の全文監査)。

RecordEngine _engine() =>
    RecordEngine(names: const ['A', 'B', 'C', 'D'])..tapDora(t('1z'));

Future<void> _pump(WidgetTester tester, Widget home) async {
  await tester.binding.setSurfaceSize(const Size(900, 500));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: home));
  await tester.pump(const Duration(milliseconds: 300));
}

/// 画面の切り替えを終わらせる(止まらない描画があるので pumpAndSettle は使えない)
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// 操作ボタンが押せるか
bool _enabled(WidgetTester tester, String label) =>
    tester
        .widget<FilledButton>(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(FilledButton),
          ),
        )
        .onPressed !=
    null;

/// 牌パレットの [tile] を押す(パレットは画面の最後に描かれる)
Future<void> _tapPalette(WidgetTester tester, int tile) async {
  await tester.tap(
    find.byWidgetPredicate((w) => w is TileWidget && w.tile == tile).last,
  );
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('手動記録の画面', () {
    testWidgets('鳴いた直後は、ツモ牌の要る操作(ツモ切り・ツモ・カン)を押せない', (tester) async {
      final e = _engine();
      e.draw(t('9m'));
      e.discard(t('3p'));
      e.pon(1);
      await _pump(tester, RecordScreen(engine: e));
      for (final label in ['ツモ切り', 'ツモ', 'カン', 'リーチ']) {
        expect(_enabled(tester, label), isFalse, reason: label);
      }
    });

    testWidgets('切られた牌が赤5なら、晒した2枚の赤は聞かない(赤5は各色1枚)', (tester) async {
      final e = _engine();
      e.draw(t('0p'));
      e.discard(t('0p'), tsumogiri: true);
      await _pump(tester, RecordScreen(engine: e));
      await tester.tap(find.text('ポン'));
      await _settle(tester);
      await tester.tap(find.textContaining('南 B'));
      await _settle(tester);
      expect(find.text('赤入り'), findsNothing);
      expect(e.seats[1].melds, hasLength(1));
    });

    testWidgets('赤5が別の場所に見えているとき、チーの形に赤5を出さない', (tester) async {
      final e = _engine();
      e.draw(t('0p'));
      e.discard(t('0p'), tsumogiri: true);
      e.draw(t('4p'));
      e.discard(t('4p'), tsumogiri: true);
      await _pump(tester, RecordScreen(engine: e));
      await tester.tap(find.text('チー'));
      await _settle(tester);
      expect(
        find.descendant(
          of: find.byType(SimpleDialog),
          matching: find.byWidgetPredicate(
            (w) => w is TileWidget && w.tile == t('0p'),
          ),
        ),
        findsNothing,
      );
    });

    testWidgets('リーチ中に赤5を引いて通常の5を押しても、ツモ切りにしない', (tester) async {
      final e = _engine();
      e.draw(t('9p'));
      e.discard(t('9p'), tsumogiri: true, riichi: true);
      for (var i = 0; i < 3; i++) {
        e.draw(t('9s'));
        e.discard(t('9s'), tsumogiri: true);
      }
      e.draw(t('0p'));
      await _pump(tester, RecordScreen(engine: e));
      await _tapPalette(tester, t('5p'));
      expect(e.phase, 'discard');
      expect(e.seats[0].river, hasLength(1));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('手動点数は、点数表に無い点を受け付けない', (tester) async {
      final e = _engine();
      e.draw(t('9m'));
      e.discard(t('9m'), tsumogiri: true);
      await _pump(tester, RecordScreen(engine: e));
      await tester.tap(find.text('ロン'));
      await _settle(tester);
      await tester.tap(find.textContaining('南 B'));
      await _settle(tester);
      await tester.tap(find.textContaining('点数を手動入力'));
      await _settle(tester);
      for (final bad in ['', '0', '8100']) {
        await tester.enterText(find.byType(TextField), bad);
        await tester.tap(find.text('確定'));
        await _settle(tester);
        expect(e.result, isNull, reason: '「$bad」を受け付けた');
      }
      await tester.enterText(find.byType(TextField), '8000');
      await tester.tap(find.text('確定'));
      await _settle(tester);
      expect(e.result!.scoreChanges, [-8000, 8000, 0, 0]);
    });

    testWidgets('裏ドラ表示牌は、表ドラの枚数までしか入れられない', (tester) async {
      final e = _engine();
      e.draw(t('9p'));
      e.discard(t('9p'), tsumogiri: true, riichi: true);
      e.draw(t('9m'));
      e.discard(t('9m'), tsumogiri: true);
      await _pump(tester, RecordScreen(engine: e));
      await tester.tap(find.text('ロン'));
      await _settle(tester);
      await tester.tap(find.textContaining('東 A'));
      await _settle(tester);
      await tester.tap(find.text('裏ドラを写す'));
      await _settle(tester);
      await _tapPalette(tester, t('1s'));
      await _tapPalette(tester, t('2s'));
      expect(find.textContaining('1枚)'), findsOneWidget);
    });

    testWidgets('途中の局から始めるとき、持ち点と供託の合計が 100000 点でなければ始めない', (tester) async {
      await _pump(tester, const RecordSetupScreen());
      await tester.tap(find.byType(DropdownButton<int>).at(2)); // 本場
      await _settle(tester);
      await tester.tap(find.text('1').last);
      await _settle(tester);
      await tester.enterText(find.byType(TextField).at(4), '35000');
      await tester.tap(find.text('記録をはじめる'));
      await _settle(tester);
      expect(find.byType(RecordScreen), findsNothing);
      // 案内が消えてから押し直す
      await tester.pump(const Duration(seconds: 5));
      await _settle(tester);
      await tester.enterText(find.byType(TextField).at(5), '15000');
      await tester.tap(find.text('記録をはじめる'));
      await _settle(tester);
      expect(find.byType(RecordScreen), findsOneWidget);
    });
  });

  test('ポイントの合計の計算誤差を、▲0.0 や赤字として出さない', () {
    final total = 0.3 - 0.2 - 0.1; // -2.7e-17
    expect(total, isNot(0));
    expect(formatPt(total), '+0.0');
    expect(signColor(total), signColor(0));
  });

  testWidgets('牌譜の再生をやめるとき、対局や観戦の案内を出さない', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('ui_audit');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final path = '${tmp.path}/fixture.sqlite3';
    buildPaifuFixture(path);
    await tester.binding.setSurfaceSize(const Size(900, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = ReplaySession(
      db: PaifuDb.open(path),
      gameId: 1,
      youSeat: 0,
      mLeagueGameId: 'L001_S001_0001_01A',
    );
    final run = session.run();
    await tester.pumpWidget(MaterialApp(home: GameScreen(session: session)));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('対局は続きます'), findsNothing);
    expect(find.textContaining('CPU'), findsNothing);
    expect(find.textContaining('再生'), findsWidgets);
    await session.dispose();
    await run.timeout(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 15));
  });

  testWidgets('同点のとき、成績表の順位は起家順(精算の順位)に従う', (tester) async {
    const stats = GameStats(
      points: [55, 0, -40, 0],
      wins: [0, 0, 0, 0],
      riichis: [0, 0, 0, 0],
      dealIns: [0, 0, 0, 0],
      ranking: [0, 3, 1, 2],
    );
    // 通信・中断データを通しても順位が残る
    final restored = GameStats.fromJson(stats.toJson());
    await _pump(
      tester,
      Scaffold(
        body: StatsTable(names: const ['A', 'B', 'C', 'D'], stats: restored),
      ),
    );
    expect(find.text('2位 D'), findsOneWidget);
    expect(find.text('3位 B'), findsOneWidget);
    // 順位を持たない古いデータも読める
    final old = stats.toJson()..remove('ranking');
    expect(GameStats.fromJson(old).ranking, isNull);
  });

  testWidgets('中断した対局の帯は、保存し直し・破棄に追従する', (tester) async {
    SuspendedHostGame game(String room) => SuspendedHostGame.capture(
      roomName: room,
      hostName: 'ホスト',
      savedAt: DateTime(2026, 12, 29),
      data: ResumeData(
        config: const GameConfig(),
        names: const ['ホスト', 'CPU 南美', 'CPU 西夫', 'CPU 北斗'],
        isCpu: const [false, true, true, true],
        seatMember: const [0, 1, 2, 3],
        dealer: 0,
        roundWind: 0,
        kyoku: 1,
        honba: 0,
        handsPlayed: 0,
        scores: const [25000, 25000, 25000, 25000],
        riichiSticks: 0,
        statWins: const [0, 0, 0, 0],
        statRiichis: const [0, 0, 0, 0],
        statDealIns: const [0, 0, 0, 0],
        history: const [],
        wall: List.generate(136, (i) => i % 34),
        actions: const [],
      ),
    );
    SuspendedHostGame? resumed;
    await SuspendStore.saveHost(game('1つ目'));
    await _pump(
      tester,
      Scaffold(body: ResumeBanner(onResume: (g) => resumed = g)),
    );
    expect(find.textContaining('1つ目'), findsOneWidget);
    await SuspendStore.saveHost(game('2つ目'));
    await _settle(tester);
    expect(find.textContaining('1つ目'), findsNothing);
    await tester.tap(find.text('復帰する'));
    expect(resumed!.roomName, '2つ目');
    await SuspendStore.clearHost();
    await _settle(tester);
    expect(find.text('復帰する'), findsNothing);
  });

  test('ダウンロードの再試行の回数は、続けて失敗しても画面に出る', () {
    bool shows(String? at, int seen, String stage, int received) =>
        showsPaifuProgress(
          shown: (stage: at, received: seen),
          stage: stage,
          received: received,
        );
    expect(shows('retry', 2, 'retry', 3), isTrue);
    expect(shows('download', 100, 'download', 200), isFalse);
    expect(shows('download', 100, 'download', 100 + (1 << 20)), isTrue);
    expect(shows('download', 5 << 20, 'download', 10), isTrue); // 受け直し
    expect(shows('retry', 2, 'download', 10), isTrue);
  });

  test('点数表の支払い: ある額だけを認める', () {
    bool ron(int p, {bool dealer = false}) =>
        isScoreTablePayment(isDealer: dealer, isTsumo: false, ron: p);
    for (final p in [1000, 1300, 5200, 6400, 8000, 32000]) {
      expect(ron(p), isTrue, reason: '$p');
    }
    for (final p in [0, 100, 1100, 7700, 8300, 11600]) {
      expect(ron(p), isFalse, reason: '$p');
    }
    // 子の 7700・親の 11600 は 30符4翻。切り上げ満貫なので無い
    expect(ron(7700, dealer: true), isTrue);
    expect(ron(11600, dealer: true), isFalse);
    expect(ron(12000, dealer: true), isTrue);
    expect(ron(48000, dealer: true), isTrue);
    bool tsumo(int child, [int? dealer]) => isScoreTablePayment(
      isDealer: dealer == null,
      isTsumo: true,
      child: child,
      dealer: dealer,
    );
    expect(tsumo(2000, 4000), isTrue);
    expect(tsumo(2000, 3900), isFalse); // 30符4翻は切り上げ満貫
    expect(tsumo(1300, 2600), isTrue);
    expect(tsumo(2000, 2000), isFalse);
    expect(tsumo(4000), isTrue);
    expect(tsumo(4100), isFalse);
  });
}

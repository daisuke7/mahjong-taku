import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/engine/resume.dart';
import 'package:mahjong_taku/net/protocol.dart';
import 'package:mahjong_taku/paifu/paifu_db.dart';
import 'package:mahjong_taku/paifu/replay_session.dart';
import 'package:mahjong_taku/session/game_session.dart';
import 'package:mahjong_taku/session/local_session.dart';
import 'package:mahjong_taku/session/suspend.dart';
import 'package:mahjong_taku/ui/game_screen.dart';
import 'package:mahjong_taku/ui/suspend_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart' show t, tiles;
import 'paifu_fixture.dart';

/// 対局画面で、ダイアログを開いている間に手番や中断の通知が届いたときの動きと、
/// 対局の種類ごとの案内文。

/// 画面に届くものを自由に流せるセッション
class _FakeSession implements GameSession {
  final _views = StreamController<GameView>.broadcast();
  final turns = StreamController<TurnPrompt>.broadcast();
  final reacts = StreamController<ReactPrompt>.broadcast();
  final suspends = StreamController<SuspendNotice>.broadcast();
  final requests = StreamController<SpectateRequest>.broadcast();
  final suspending = Completer<SuspendedHostGame?>();
  final sent = <Object>[];

  _FakeSession({this.isHost = false});

  @override
  final bool isHost;
  @override
  GameView? latestView = _view();
  @override
  TurnPrompt? activeTurnPrompt;
  @override
  ReactPrompt? activeReactPrompt;

  @override
  int get youSeat => 0;
  @override
  bool get isSpectator => false;
  @override
  bool get isConnected => true;
  @override
  Stream<GameView> get views => _views.stream;
  @override
  Stream<TurnPrompt> get turnPrompts => turns.stream;
  @override
  Stream<ReactPrompt> get reactPrompts => reacts.stream;
  @override
  Stream<EmoteCast> get emotes => const Stream.empty();
  @override
  Stream<bool> get connectionState => const Stream.empty();
  @override
  Stream<SpectateRequest> get spectateRequests => requests.stream;
  @override
  Stream<SuspendNotice> get suspendNotices => suspends.stream;
  @override
  void sendTurn(TurnAction action) => sent.add(action);
  @override
  void sendReact(ReactAction action) => sent.add(action);
  @override
  void sendEmote(int emoji) {}
  @override
  void advance() {}
  @override
  void nextGame() {}
  @override
  Future<SuspendedHostGame?> suspend() => suspending.future;
  @override
  Future<void> dispose() async {}
}

GameView _view() => GameView(
  youSeat: 0,
  dealer: 0,
  roundWind: 0,
  kyoku: 1,
  honba: 0,
  riichiSticks: 0,
  wallRemaining: 50,
  currentSeat: 0,
  phase: 'playing',
  players: [
    for (var i = 0; i < 4; i++)
      PlayerView(
        name: 'P$i',
        isCpu: false,
        connected: true,
        riichi: false,
        handCount: 13,
        melds: const [],
        discards: const [],
      ),
  ],
  hand: tiles('2223334506p11z'),
  scores: const [25000, 25000, 25000, 25000],
  doraIndicators: tiles('1m'),
  currentStats: GameStats.zero(),
);

SuspendedHostGame _saved() => SuspendedHostGame.capture(
  roomName: '卓',
  hostName: 'P0',
  savedAt: DateTime(2026),
  data: ResumeData(
    config: const GameConfig(),
    names: const ['P0', 'P1', 'P2', 'P3'],
    isCpu: const [false, false, true, true],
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
    wall: const [],
    actions: const [],
  ),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _open(WidgetTester tester, GameSession session) async {
  await tester.binding.setSurfaceSize(const Size(900, 420));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: GameScreen(session: session)));
  await _settle(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 15));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('選択のダイアログを開いている間に手番が変わったら、古い選択を送らない', () {
    ReactPrompt react(String tile) => ReactPrompt(
      fromSeat: 3,
      tile: t(tile),
      canPon: true,
      chiOptions: [tiles('23p'), tiles('35p')],
      ponOptions: [tiles('55p'), tiles('05p')],
    );
    TurnPrompt turn() =>
        TurnPrompt(drawnTile: t('2p'), ankanKinds: [t('2p'), t('3p')]);

    for (final label in ['チー', 'ポン', 'カン']) {
      for (final changed in [true, false]) {
        testWidgets('$label: ${changed ? '変わった' : '変わらない'}', (tester) async {
          final s = _FakeSession();
          final isKan = label == 'カン';
          isKan
              ? s.activeTurnPrompt = turn()
              : s.activeReactPrompt = react('4p');
          await _open(tester, s);
          await tester.tap(find.text(label));
          await _settle(tester);
          expect(find.byType(SimpleDialogOption), findsNWidgets(2));
          if (changed) {
            isKan ? s.turns.add(turn()) : s.reacts.add(react('4p'));
            await _settle(tester);
          }
          await tester.tap(find.byType(SimpleDialogOption).first);
          await _settle(tester);
          expect(s.sent, changed ? isEmpty : hasLength(1));
          await _close(tester);
        });
      }
    }
  });

  group('ダイアログを開いている間の中断', () {
    testWidgets('参加者: 退出の確認中に通知が来たら、対局画面ごと中断画面に変わる', (tester) async {
      final s = _FakeSession();
      await _open(tester, s);
      await tester.tap(find.byIcon(Icons.close));
      await _settle(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      s.suspends.add(const SuspendNotice(roomName: '卓', playerName: 'P0'));
      await _settle(tester);
      expect(find.byType(SuspendScreen), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.byType(GameScreen, skipOffstage: false),
        findsNothing,
        reason: '終わった対局の画面が下に残っている',
      );
      await _close(tester);
    });

    testWidgets('ホスト: 中断を待つ間に観戦の希望が来ても、対局画面が残らない', (tester) async {
      final s = _FakeSession(isHost: true);
      await _open(tester, s);
      await tester.tap(find.byTooltip('対局を中断'));
      await _settle(tester);
      await tester.tap(find.text('中断する'));
      await _settle(tester);
      var denied = false;
      s.requests.add(
        SpectateRequest(name: '客', approve: () {}, deny: () => denied = true),
      );
      await _settle(tester);
      expect(find.text('観戦の希望'), findsOneWidget);
      s.suspending.complete(_saved());
      await _settle(tester);
      expect(find.byType(SuspendScreen), findsOneWidget);
      expect(find.byType(GameScreen, skipOffstage: false), findsNothing);
      expect(denied, isTrue);
      await _close(tester);
    });
  });

  group('案内文', () {
    testWidgets('1人の対局をやめるとき、部屋の話をしない', (tester) async {
      final session = LocalSession(
        playerName: 'テスト',
        config: const GameConfig(rounds: 1),
        cpuThinkMillis: 0,
        autoPlayDelayMs: 0,
        seed: 7,
      );
      await _open(tester, session);
      await tester.tap(find.byIcon(Icons.close));
      await _settle(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('部屋'), findsNothing);
      expect(find.textContaining('中断'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('牌譜の再生中の局結果に、他の人を待つ文を出さない', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('timing');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final path = '${tmp.path}/fixture.sqlite3';
      buildPaifuFixture(path);
      final session = ReplaySession(
        db: PaifuDb.open(path),
        gameId: 1,
        youSeat: 0,
        mLeagueGameId: 'L001_S001_0001_01A',
      );
      final run = session.run();
      await _open(tester, session);
      for (var i = 0; i < 600 && session.latestView?.phase != 'handEnd'; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(session.latestView!.phase, 'handEnd');
      expect(find.text('牌譜の再生中'), findsOneWidget);
      expect(find.textContaining('他のプレイヤー'), findsNothing);
      await session.dispose();
      await run.timeout(const Duration(seconds: 5));
      await _close(tester);
    });

    test('通信対戦の無いビルド(Web)の中断の案内は、無い画面を指さない', () {
      for (final text in [
        suspendConfirmText(netPlay: false),
        suspendedHostText(netPlay: false),
      ]) {
        expect(text, isNot(contains('部屋')));
        expect(text, isNot(contains('アプリを終了')));
        expect(text, contains('ホーム画面'));
      }
      expect(suspendConfirmText(netPlay: true), contains('部屋を作る'));
      expect(suspendedHostText(netPlay: true), contains('部屋を作る'));
    });
  });
}

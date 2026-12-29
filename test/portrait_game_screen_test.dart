import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/models.dart';
import 'package:mahjong_taku/session/local_session.dart';
import 'package:mahjong_taku/ui/game_screen.dart';
import 'package:mahjong_taku/ui/widgets/tile_widget.dart';

/// 縦長の画面で対局画面を開き、自分の手番まで進めて、手牌・中央パネルが出て
/// あふれ(RenderFlex overflow 等)が起きないことを確かめる。
Future<LocalSession> openSolo(
  WidgetTester tester,
  Size size, {
  double rightInset = 0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.view.padding = FakeViewPadding(right: rightInset);
  addTearDown(tester.view.reset);
  final session = LocalSession(
    playerName: 'テスト',
    config: const GameConfig(rounds: 1),
    cpuThinkMillis: 0,
    autoPlayDelayMs: 0,
    seed: 7,
  );
  await tester.pumpWidget(MaterialApp(home: GameScreen(session: session)));
  await tester.pump();
  for (var i = 0; i < 300 && session.activeTurnPrompt == null; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
  expect(session.activeTurnPrompt, isNotNull);
  await tester.pump();
  return session;
}

Finder get faceTiles =>
    find.byWidgetPredicate((w) => w is TileWidget && w.tile != null);

Future<void> dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  // Duo の画面サイズは第三者情報・未確認(docs/portrait-layout-design.md §2)
  for (final size in const [
    Size(669, 951), // iPhone Duo 内側
    Size(466, 678), // iPhone Duo 外側
    Size(375, 647), // iPhone SE 縦
  ]) {
    testWidgets('縦長 $size: 卓が出て、ツモ切りできる', (tester) async {
      final session = await openSolo(tester, size);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('東1局'), findsOneWidget);
      expect(find.textContaining('画面が狭い'), findsNothing);

      await tester.tap(faceTiles.last);
      await tester.pump();
      final you = session.latestView!.youSeat;
      expect(session.latestView!.players[you].discards, isNotEmpty);
      expect(tester.takeException(), isNull);
      await dispose(tester);
    });
  }

  testWidgets('Duo 外側(右の余白 84): 手牌が左端から離れ、余白側の牌も打てる', (tester) async {
    final session = await openSolo(
      tester,
      const Size(466, 678),
      rightInset: 84,
    );
    expect(tester.takeException(), isNull);
    final drawn = tester.getRect(faceTiles.last);
    final handRects = [
      for (final e in faceTiles.evaluate())
        tester.getRect(find.byWidget(e.widget)),
    ].where((r) => (r.top - drawn.top).abs() < 1).toList();
    expect(handRects.length, 14);
    expect(handRects.first.left, greaterThanOrEqualTo(28));
    expect(drawn.right, lessThanOrEqualTo(466 - 12));
    expect(drawn.center.dx, greaterThan(382)); // 右の余白の中にある

    // 成績表を開いている間は、余白側の牌も押せない
    await tester.tap(find.byIcon(Icons.leaderboard));
    await tester.pump();
    final you = session.latestView!.youSeat;
    await tester.tapAt(drawn.center);
    await tester.pump();
    expect(session.latestView!.players[you].discards, isEmpty);
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pump();

    await tester.tapAt(drawn.center);
    await tester.pump();
    expect(session.latestView!.players[you].discards, isNotEmpty);
    expect(tester.takeException(), isNull);
    await dispose(tester);
  });

  testWidgets('横長で右に余白があるとき、手牌は余白の内側に収まる', (tester) async {
    await openSolo(tester, const Size(852, 393), rightInset: 59);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(faceTiles.last).right, lessThanOrEqualTo(852 - 59));
    await dispose(tester);
  });

  // 操作はできなくてよいが、レイアウトエラーは出さない(2026-12-29 ユーザー決定)
  for (final size in const [Size(360, 640), Size(320, 568)]) {
    testWidgets('縦長 $size: 狭くてもあふれずに卓が出る', (tester) async {
      await openSolo(tester, size);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('東1局'), findsOneWidget);
      expect(find.textContaining('画面が狭い'), findsOneWidget);
      await dispose(tester);
    });
  }

  testWidgets('縦長で幅が狭すぎる(手牌 24pt 未満)と操作できない', (tester) async {
    final session = await openSolo(tester, const Size(330, 900));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('画面が狭い'), findsOneWidget);
    // 手牌をタップしても打牌されない
    await tester.tap(faceTiles.last, warnIfMissed: false);
    await tester.pump();
    final you = session.latestView!.youSeat;
    expect(session.latestView!.players[you].discards, isEmpty);
    await dispose(tester);
  });

  testWidgets('対局中に縦横が入れ替わっても状態を保つ', (tester) async {
    final session = await openSolo(tester, const Size(669, 951));
    final before = session.latestView!.hand.length;
    tester.view.physicalSize = const Size(951, 669);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(session.activeTurnPrompt, isNotNull);
    expect(session.latestView!.hand.length, before);
    tester.view.physicalSize = const Size(669, 951);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(faceTiles.last);
    await tester.pump();
    expect(
      session.latestView!.players[session.latestView!.youSeat].discards,
      isNotEmpty,
    );
    await dispose(tester);
  });
}

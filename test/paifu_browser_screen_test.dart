import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/paifu/my_paifu_store.dart';
import 'package:mahjong_taku/record/rec_paifu_store.dart';
import 'package:mahjong_taku/ui/game_screen.dart';
import 'package:mahjong_taku/ui/paifu_browser_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'paifu_fixture.dart';

/// 牌譜ビューアの選択画面。自分の対局と記録した牌譜は同じ画面を使うので、
/// 読む場所・文言・削除先が入れ替わっていないことを確かめる。
void main() {
  late Directory tmp;

  Future<void> save(Directory dir, String id, List<String> names) async {
    await dir.create(recursive: true);
    await File('${dir.path}/$id.json').writeAsString(
      jsonEncode({
        'id': id,
        'date': '2026-12-01',
        'names': names,
        'finished': false,
        'kyokus': [
          {
            'end_scores': [26000, 25000, 25000, 24000],
          },
        ],
      }),
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('paifu_browser_test');
    await Directory('${tmp.path}/mleague').create();
    buildPaifuFixture('${tmp.path}/mleague/database.sqlite3');
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tmp.path,
        );
    MyPaifuStore.dirOverride = Directory('${tmp.path}/my');
    RecPaifuStore.dirOverride = Directory('${tmp.path}/rec');
    await save(MyPaifuStore.dirOverride!, 'MY_1', ['自分', 'い', 'う', 'え']);
    await save(RecPaifuStore.dirOverride!, 'REC_1', ['記録', 'カ', 'キ', 'ク']);
  });

  tearDown(() async {
    MyPaifuStore.dirOverride = null;
    RecPaifuStore.dirOverride = null;
    await tmp.delete(recursive: true);
  });

  // ファイルの読み書きは実時間で進むので、少し待ってから描画する
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.textContaining(text).last);
    await settle(tester);
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: PaifuBrowserScreen()));
    await settle(tester);
  }

  testWidgets('自分の対局: 保存した対局だけが並び、視点の選択へ進める', (tester) async {
    await open(tester);
    await tapText(tester, '自分の対局・記録した牌譜');
    await tapText(tester, '🀄 自分の対局');
    expect(find.text('2026-12-01 1局 (途中終了)'), findsOneWidget);
    expect(find.textContaining('自分 26000'), findsOneWidget);
    expect(find.textContaining('記録 26000'), findsNothing);
    expect(find.textContaining('新しく記録する'), findsNothing);
    await tapText(tester, '2026-12-01');
    expect(find.text('どの視点で見る?'), findsOneWidget);
    expect(find.text('自分'), findsOneWidget);
  });

  testWidgets('記録した牌譜: 記録だけが並び、削除は記録側のファイルだけを消す', (tester) async {
    await open(tester);
    await tapText(tester, '自分の対局・記録した牌譜');
    await tapText(tester, '✍️ 記録した牌譜');
    expect(find.textContaining('新しく記録する'), findsOneWidget);
    expect(find.text('2026-12-01 1局 (記録のみ)'), findsOneWidget);
    expect(find.textContaining('自分 26000'), findsNothing);
    await tester.longPress(find.textContaining('2026-12-01'));
    await settle(tester);
    expect(find.textContaining('の記録(記録 / カ / キ / ク)を削除'), findsOneWidget);
    await tapText(tester, '削除');
    expect(File('${tmp.path}/rec/REC_1.json').existsSync(), isFalse);
    expect(File('${tmp.path}/my/MY_1.json').existsSync(), isTrue);
    expect(find.textContaining('2026-12-01'), findsNothing);
  });

  testWidgets('Mリーグの試合: シーズンから順に選ぶとビューアが開く', (tester) async {
    await open(tester);
    await tapText(tester, 'Mリーグの試合');
    await tapText(tester, '2025-26');
    await tester.tap(find.byType(ListTile).first);
    await settle(tester);
    await tester.tap(find.byType(ListTile).first);
    await settle(tester);
    if (find.text('どの選手の視点で見る?').evaluate().isEmpty) {
      await tester.tap(find.byType(ListTile).first);
      await settle(tester);
    }
    expect(find.text('どの選手の視点で見る?'), findsOneWidget);
    await tapText(tester, 'A');
    expect(find.byType(GameScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}

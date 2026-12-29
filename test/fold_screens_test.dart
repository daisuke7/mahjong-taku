import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/tile.dart';
import 'package:mahjong_taku/record/record_engine.dart';
import 'package:mahjong_taku/ui/home_screen.dart';
import 'package:mahjong_taku/ui/paifu_home_screen.dart';
import 'package:mahjong_taku/ui/record_screen.dart';
import 'package:mahjong_taku/ui/suspend_screen.dart';
import 'package:mahjong_taku/ui/widgets/fold_layout.dart';
import 'package:mahjong_taku/ui/widgets/guidebook.dart';
import 'package:mahjong_taku/ui/widgets/result_overlay.dart';
import 'package:mahjong_taku/ui/widgets/tile_widget.dart';
import 'package:mahjong_taku/ui/yomi_quiz_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'yomi_quiz_fixtures.dart';

/// 半開きの iPhone Duo(内側 951×669pt・折り目 40pt)で、対局以外の画面の文字・牌・
/// ボタンが折り目にかからないことを確かめる(HIG。docs/portrait-layout-design.md)。
const folds = {
  '横長': (Size(951, 669), Rect.fromLTWH(455.5, 0, 40, 669)),
  '縦長': (Size(669, 951), Rect.fromLTWH(0, 455.5, 669, 40)),
};

Future<void> pumpFolded(
  WidgetTester tester,
  Size size,
  Rect fold,
  Widget home,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(bottom: 20);
  tester.view.displayFeatures = [
    ui.DisplayFeature(
      bounds: fold,
      type: ui.DisplayFeatureType.fold,
      state: ui.DisplayFeatureState.postureHalfOpened,
    ),
  ];
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        platform: TargetPlatform.iOS,
      ),
      builder: (context, child) => FoldAppBarTheme(child: child!),
      home: home,
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

void expectClear(WidgetTester tester, Rect fold) {
  final content = find.byWidgetPredicate(
    (w) =>
        w is Text ||
        w is TileWidget ||
        w is ButtonStyleButton ||
        w is IconButton ||
        w is TextField,
  );
  expect(content, findsWidgets);
  for (var i = 0; i < content.evaluate().length; i++) {
    final rect = tester.getRect(content.at(i));
    final hit = rect.intersect(fold);
    expect(
      hit.width > 0.5 && hit.height > 0.5,
      isFalse,
      reason: '${content.at(i).evaluate().single.widget} $rect',
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 牌譜メニューが牌譜DBの有無を調べる(空の場所を返す)
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => '${Directory.systemTemp.path}/mahjong_taku_no_such_dir',
        );
  });

  final screens = <String, Widget Function()>{
    'ホーム': () => const HomeScreen(),
    '牌譜メニュー': () => const PaifuHomeScreen(),
    '読みクイズ': () => YomiQuizScreen(
      debugProblems: [buildQuizProblem(standardRyukyokuEvents())!],
    ),
    '読みクイズの難易度': () => const YomiQuizScreen(),
    '手動牌譜記録': () =>
        RecordScreen(engine: RecordEngine(names: ['東家', '南家', '西家', '北家'])),
    '手動牌譜記録の開始設定': () => const RecordSetupScreen(),
    '中断': () => const SuspendScreen(),
    'ロビー型の 2 列': () => Scaffold(
      appBar: AppBar(title: const Text('部屋: テスト')),
      body: const SafeArea(
        child: TwoPanes(
          first: Center(child: Text('見つかった部屋')),
          second: Center(child: Text('参加方法')),
        ),
      ),
    ),
  };
  for (final MapEntry(key: posture, value: (size, fold)) in folds.entries) {
    for (final MapEntry(key: name, value: build) in screens.entries) {
      testWidgets('$posture $name: 折り目にかからない', (tester) async {
        await pumpFolded(tester, size, fold, build());
        expect(tester.takeException(), isNull);
        expectClear(tester, fold);
      });
    }
  }

  Widget list(int count) => Scaffold(
    appBar: AppBar(title: const Text('一覧')),
    body: SafeArea(
      child: FoldListView(
        children: [
          for (var i = 0; i < count; i++)
            SizedBox(height: 56, child: Text('行$i')),
        ],
      ),
    ),
  );

  testWidgets('横長の一覧は折り目の右に収まる', (tester) async {
    final (size, fold) = folds['横長']!;
    await pumpFolded(tester, size, fold, list(5));
    expectClear(tester, fold);
    expect(tester.getRect(find.text('行0')).left, greaterThan(fold.right));
  });

  testWidgets('縦長の一覧は、最後の行まで折り目より上へ送れる', (tester) async {
    final (size, fold) = folds['縦長']!;
    // 画面に全部入る短い一覧でも、折り目に重なるなら送れる
    for (final count in [8, 40]) {
      await pumpFolded(tester, size, fold, list(count));
      await tester.drag(find.byType(ListView), const Offset(0, -9000));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.text('行${count - 1}')).bottom,
        lessThanOrEqualTo(fold.top),
      );
    }
  });

  for (final MapEntry(key: posture, value: (size, fold)) in folds.entries) {
    testWidgets('$posture 早見表: 見出しとページめくりが折り目にかからない', (tester) async {
      await pumpFolded(
        tester,
        size,
        fold,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showGuidebook(context),
              child: const Text('開く'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final f in [
        find.byIcon(Icons.close),
        find.byIcon(Icons.chevron_left),
        find.byIcon(Icons.chevron_right),
        find.text('役一覧'),
      ]) {
        expect(tester.getRect(f).overlaps(fold), isFalse, reason: '$f');
      }
    });

    testWidgets('$posture 読みクイズ: 答え合わせの後も折り目にかからない', (tester) async {
      final p = buildQuizProblem(standardRyukyokuEvents())!;
      await pumpFolded(tester, size, fold, YomiQuizScreen(debugProblems: [p]));
      // 席0 はリーチ者なので待ちだけ、ほかの席は状態だけを答える
      await tester.tap(find.text('西 A'));
      await tester.pumpAndSettle();
      expectClear(tester, fold); // 待ち牌を選ぶダイアログ
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byWidgetPredicate(
            (w) => w is TileWidget && w.tile == Tile.east,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('決定'));
      await tester.pumpAndSettle();
      for (final chip in ['北 B', '東 C', '南 D']) {
        await tester.tap(find.text(chip));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(SimpleDialog),
            matching: find.text('イーシャンテン'),
          ),
        );
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('答え合わせ'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      // 下の余白(ホームインジケータ)まで暗くなる
      final shade = find.descendant(
        of: find.byType(ShadeInsets),
        matching: find.byWidgetPredicate(
          (w) => w is Positioned && w.bottom == 0 && w.height == 20,
        ),
      );
      expect(
        tester.getRect(shade),
        Rect.fromLTWH(0, size.height - 20, size.width, 20),
      );
      final next = tester.getRect(find.text('次の問題').last);
      expect(next.overlaps(fold), isFalse);
      await tester.tap(find.text('卓を確認'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expectClear(tester, fold);
    });
  }

  testWidgets('キーボードに折り目が隠れても、名前欄のフォーカスが残る', (tester) async {
    final (size, fold) = folds['縦長']!;
    await pumpFolded(tester, size, fold, const HomeScreen());
    await tester.tap(find.byType(TextField));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 480);
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      tester
          .state<EditableTextState>(find.byType(EditableText))
          .widget
          .focusNode
          .hasFocus,
      isTrue,
    );
  });

  testWidgets('折っても開いても、入力した名前が残る', (tester) async {
    final (size, fold) = folds['横長']!;
    await pumpFolded(tester, size, fold, const HomeScreen());
    await tester.enterText(find.byType(TextField), 'だいすけ');
    tester.view.displayFeatures = [];
    await tester.pump();
    expect(find.text('だいすけ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

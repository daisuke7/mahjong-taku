import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/record/record_engine.dart';
import 'package:mahjong_taku/ui/home_screen.dart';
import 'package:mahjong_taku/ui/paifu_home_screen.dart';
import 'package:mahjong_taku/ui/record_screen.dart';
import 'package:mahjong_taku/ui/yomi_quiz_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'yomi_quiz_fixtures.dart';

/// 縦長の画面で各画面を開き、あふれ(RenderFlex overflow 等。テストでは例外になる)が
/// 出ないことを確かめる(docs/portrait-layout-design.md)。
const portraitSizes = [
  Size(402, 874), // iPhone 17 縦
  Size(375, 667), // iPhone SE 縦
  Size(360, 640), // 幅の狭い Android 縦
  Size(320, 568), // 想定する最小(操作は難しくても、あふれは出さない)
  Size(669, 951), // iPhone Duo 内側
];

Future<void> pumpAt(
  WidgetTester tester,
  Size size,
  Widget home, {
  double textScale = 1,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: home,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in portraitSizes) {
    testWidgets('ホーム $size', (tester) async {
      await pumpAt(tester, size, const HomeScreen());
      expect(tester.takeException(), isNull);
      // 説明文が折り返しても、画面の端に付かず中央揃えになる
      final about = find.textContaining('四人打ちリーチ麻雀');
      expect(tester.widget<Text>(about).textAlign, TextAlign.center);
      final rect = tester.getRect(about);
      expect(rect.left, greaterThanOrEqualTo(24));
      expect(rect.right, lessThanOrEqualTo(size.width - 24));
    });

    testWidgets('読みクイズ $size', (tester) async {
      final p = buildQuizProblem(standardRyukyokuEvents())!;
      await pumpAt(tester, size, YomiQuizScreen(debugProblems: [p]));
      expect(tester.takeException(), isNull);
      expect(find.text('答え合わせ'), findsOneWidget);
      // 待ち牌を選ぶダイアログは、9 列が幅に収まるまで縮む
      await tester.tap(find.text('西 A'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('手動牌譜記録の開始設定 $size', (tester) async {
      await pumpAt(tester, size, const RecordSetupScreen());
      expect(tester.takeException(), isNull);
      // 名前欄は、席の名前(起家から東家)が読める幅にする
      for (var i = 0; i < 4; i++) {
        final field = tester.getSize(find.byType(TextField).at(i));
        expect(field.width, greaterThan(100));
      }
    });

    testWidgets('牌譜メニュー $size', (tester) async {
      await pumpAt(tester, size, const PaifuHomeScreen());
      expect(tester.takeException(), isNull);
      // ボタンの説明文は 1 行に収まる(10.5pt の 1 行は 20 未満)
      for (final s in ['zip約300MBを取得して更新', '流局時のテンパイと待ちを当てる']) {
        expect(tester.getSize(find.text(s)).height, lessThan(20), reason: s);
      }
    });

    testWidgets('手動牌譜記録 $size', (tester) async {
      final eng = RecordEngine(names: ['東家', '南家', '西家', '北家']);
      await pumpAt(tester, size, RecordScreen(engine: eng));
      expect(tester.takeException(), isNull);
    });
  }

  // 端末の文字サイズを大きくしていても、あふれを出さない
  final screens = <String, Widget Function()>{
    'ホーム': () => const HomeScreen(),
    '読みクイズ': () => YomiQuizScreen(
      debugProblems: [buildQuizProblem(standardRyukyokuEvents())!],
    ),
    '手動牌譜記録の開始設定': () => const RecordSetupScreen(),
    '牌譜メニュー': () => const PaifuHomeScreen(),
    '手動牌譜記録': () =>
        RecordScreen(engine: RecordEngine(names: ['東家', '南家', '西家', '北家'])),
  };
  for (final size in const [Size(320, 568), Size(411, 914), Size(667, 375)]) {
    for (final MapEntry(key: name, value: build) in screens.entries) {
      testWidgets('文字 1.3 倍 $name $size', (tester) async {
        await pumpAt(tester, size, build(), textScale: 1.3);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

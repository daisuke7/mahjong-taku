import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/ui/widgets/table_layout.dart';
import 'package:mahjong_taku/ui/widgets/tile_widget.dart';

/// 縦長の卓の寸法が画面に収まるか(docs/portrait-layout-design.md §3)。
void expectPortraitFits(Size size, {double topBand = 50}) {
  final lay = tableLayoutOf(size, topBand: topBand);
  expect(lay.isPortrait, isTrue, reason: '$size');
  final r = lay.tableRect;
  // 卓は画面の内側・ボタン帯の下
  expect(r.left, greaterThanOrEqualTo(0), reason: '$size');
  expect(r.right, lessThanOrEqualTo(size.width + 1e-9), reason: '$size');
  expect(r.top, greaterThanOrEqualTo(topBand), reason: '$size');
  expect(r.width, closeTo(r.height, 1e-9), reason: '正方形 $size');
  // 卓・帯・手牌が縦に重ならずに収まる(手牌の下の余白 handBottom を含めて)
  expect(lay.handBottom, greaterThanOrEqualTo(0), reason: '$size');
  expect(
    r.bottom + lay.stripH + lay.handH + 8 + lay.handBottom,
    lessThanOrEqualTo(size.height + 1e-9),
    reason: '$size',
  );
  // 卓・帯・手牌はひとかたまり: 余りはボタン帯の下と手牌の下に半分ずつ
  // (手牌を画面下端に貼り付けて卓との間を空けない。2026-12-17)
  expect(r.top - topBand, closeTo(lay.handBottom, 1e-9), reason: '$size');
  // 手牌(13 枚 + 間隔 + ツモ牌 ≈ 15.1 牌ぶん)が幅に収まる
  expect(lay.handW * 15.2, lessThanOrEqualTo(size.width), reason: '$size');
  // 一辺の内訳: 伏せ牌 + 河 4 段 + 中央 + 河 4 段 + 伏せ牌 ≤ 一辺
  expect(
    lay.riverW * (1.4 + 5.8) * 2 + lay.centerScale,
    lessThanOrEqualTo(r.width + 1e-9),
    reason: '$size',
  );
  // 帯は自分の副露(加槓 = 横向き 2 枚重ね)と操作ボタンが入る高さ
  expect(lay.stripH, greaterThanOrEqualTo(max(56.0, lay.riverW * 0.9 * 1.8)));
}

void main() {
  group('横長(縦長対応前と同じ寸法)', () {
    test('iPhone SE 横 667x375 は従来の式どおり', () {
      final lay = tableLayoutOf(const Size(667, 375));
      expect(lay.orientation, TableOrientation.landscape);
      expect(lay.riverW, 375 / 24);
      expect(lay.handW, min(667 / 16.2, 375 / 6.2));
      expect(lay.centerScale, min(667 * 0.36, 375 * 0.58));
      expect(lay.tableRect, const Rect.fromLTWH(0, 0, 667, 375));
      expect(lay.stripH, 0);
      expect(lay.tooNarrow, isFalse);
    });

    test('正方形は横長の構成(縦長は高さが幅を超えたときだけ)', () {
      expect(tableLayoutOf(const Size(600, 600)).isPortrait, isFalse);
      expect(tableLayoutOf(const Size(600, 601)).isPortrait, isTrue);
    });

    test('高さが足りず手牌が 24pt 未満なら狭すぎる', () {
      // handW = min(w / 16.2, h / 6.2)
      expect(tableLayoutOf(const Size(800, 150)).tooNarrow, isFalse);
      expect(tableLayoutOf(const Size(800, 148)).tooNarrow, isTrue);
    });
  });

  group('縦長', () {
    // 画面サイズは docs/portrait-layout-design.md §2(Duo は第三者情報・未確認)
    for (final size in const [
      Size(669, 951), // iPhone Duo 内側
      Size(466, 678), // iPhone Duo 外側
      Size(375, 647), // iPhone SE 縦(ステータスバー除く)
      Size(393, 793), // 6.1 インチ級の iPhone 縦(安全領域除く概算)
      Size(411, 860), // Android 縦(SH-52F 級の概算)
      Size(768, 1004), // iPad 縦
      Size(500, 520), // 正方形に近い縦長
    ]) {
      test('$size で卓・帯・手牌が収まる', () => expectPortraitFits(size));
    }

    test('牌譜のポーズ中(ボタン帯が 2 段)でも収まる', () {
      expectPortraitFits(const Size(669, 951), topBand: 98);
      expectPortraitFits(const Size(375, 647), topBand: 98);
    });

    test('Duo 内側では河・手牌とも現行の SE 横画面以上の大きさ', () {
      final duo = tableLayoutOf(const Size(669, 951));
      final se = tableLayoutOf(const Size(667, 375));
      expect(duo.riverW, greaterThan(se.riverW));
      expect(duo.handW, greaterThanOrEqualTo(se.handW));
    });

    test('手牌の下限 24pt: 幅 372pt 未満で狭すぎる判定', () {
      // handW = w / 15.5。SE 縦(375)は 24.19pt でぎりぎり操作できる
      expect(tableLayoutOf(const Size(375, 647)).tooNarrow, isFalse);
      expect(tableLayoutOf(const Size(372, 900)).tooNarrow, isFalse);
      expect(tableLayoutOf(const Size(371, 900)).tooNarrow, isTrue);
      // Split View 相当の幅
      expect(tableLayoutOf(const Size(330, 900)).tooNarrow, isTrue);
    });

    group('右に大きな余白がある縦長(Duo 外側: 466x678、右の余白 84)', () {
      const size = Size(382, 678);
      final lay = tableLayoutOf(size, rightInset: 84);

      test('手牌の列を左端から離し、右の余白まで伸ばす', () {
        expect(lay.handUsesRightInset, isTrue);
        expect(lay.handLeft, 28);
        // 余白 84 のうち右端 12 を残して使う
        expect(lay.handRight, 12 - 84);
        expect(lay.tooNarrow, isFalse);
        // 伸ばさない場合(24.6)より大きい
        expect(lay.handW, greaterThan(27));
        expect(lay.handW, greaterThan(tableLayoutOf(size).handW));
        // 手牌の列(約 15.1 牌ぶん)が、伸ばした範囲に収まる
        expect(lay.handW * 15.2, lessThanOrEqualTo(466 - 28 - 12));
      });

      test('卓は余白の内側のまま、縦にも収まる', () {
        expect(lay.tableRect.right, lessThanOrEqualTo(382));
        expect(
          lay.tableRect.bottom + lay.stripH + lay.handH + 8 + lay.handBottom,
          lessThanOrEqualTo(678 + 1e-9),
        );
      });

      test('余白が小さい・横長・手牌なしでは伸ばさない', () {
        for (final other in [
          tableLayoutOf(size, rightInset: 39),
          tableLayoutOf(const Size(800, 390), rightInset: 59),
          tableLayoutOf(size, rightInset: 84, hasHand: false),
        ]) {
          expect(other.handUsesRightInset, isFalse);
          expect(other.handLeft, 0);
          expect(other.handRight, 0);
        }
      });
    });

    test('手牌を置かない画面(読みクイズ)は狭すぎる判定をしない', () {
      final lay = tableLayoutOf(
        const Size(330, 900),
        bottomBand: 60,
        hasHand: false,
      );
      expect(lay.tooNarrow, isFalse);
      expect(lay.handW, 0);
      expect(lay.stripH, 0);
      expect(lay.tableRect.bottom + 60, lessThanOrEqualTo(900));
    });

    test('横長と縦長で牌の縦横比の前提が同じ', () {
      final lay = tableLayoutOf(const Size(669, 951));
      expect(lay.handH, lay.handW * TileWidget.aspect);
    });
  });
}

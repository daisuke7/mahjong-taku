import 'dart:math';
import 'dart:ui';

import 'tile_widget.dart';

/// 卓の構成。縦横比で決める(端末の向きでは決めない。iPhone Duo の内側画面や
/// Android の大画面は向きの固定に従わないため。docs/portrait-layout-design.md)。
enum TableOrientation {
  /// 横長: 上家・下家を画面の左右端に置き、中央に対面の河/パネル/自分の河を積む。
  landscape,

  /// 縦長: 画面上部に正方形の卓、その下に「操作+副露」の帯と手牌を積む。
  portrait,
}

/// 縦長の構成にする大きさか。正方形は横長として扱う。
bool isPortraitSize(Size size) => size.height > size.width;

/// 卓画面(対局・牌譜ビューア・読みクイズ)の寸法。
///
/// 同じ寸法を画面ごとに別計算しないよう、ここに一元化する(CLAUDE.md §2)。
class TableLayout {
  final TableOrientation orientation;

  /// 河の牌幅(全席共通)。
  final double riverW;

  /// 中央パネルの基準幅。
  final double centerScale;

  /// 自分の手牌の牌幅。手牌を置かない画面では 0。
  final double handW;

  /// 4 席と中央パネルを置く領域。横長では画面全体、縦長では上部の正方形。
  final Rect tableRect;

  /// 縦長のとき、卓と手牌の間に置く「操作ボタン+自分の副露」の帯の高さ。横長では 0。
  final double stripH;

  /// 手牌が下限 [minHandTileWidth] より小さく、打牌の操作をさせない状態。
  final bool tooNarrow;

  /// 縦長のとき、手牌の下に空ける高さ。卓・帯・手牌をひとかたまりにして
  /// 上下中央に置くための余白(手牌を画面下端に貼り付けない)。横長では 0。
  final double handBottom;

  /// 手牌の列を置く範囲の、描画領域の左端・右端からの距離。[handRight] が負なら
  /// 右の安全領域の余白へはみ出して置く(iPhone Duo の外側画面)。通常はどちらも 0。
  final double handLeft;
  final double handRight;

  const TableLayout({
    required this.orientation,
    required this.riverW,
    required this.centerScale,
    required this.handW,
    required this.tableRect,
    required this.stripH,
    required this.tooNarrow,
    this.handBottom = 0,
    this.handLeft = 0,
    this.handRight = 0,
  });

  /// 手牌の列を、右の安全領域の余白まで伸ばしているか。
  bool get handUsesRightInset => handRight < 0;

  bool get isPortrait => orientation == TableOrientation.portrait;

  /// 手牌の列の高さ(牌の高さ)。
  double get handH => handW * TileWidget.aspect;
}

/// 手牌の牌幅の下限(pt)。これ未満では「画面が狭い」として操作させない
/// (2026-12-16 ユーザー決定)。
const double minHandTileWidth = 24;

/// 縦長の卓の一辺に並ぶ牌の数(河の牌幅の何倍か)。
/// [伏せ牌 1.4] + [河 4 段 5.8] + [中央 8.0] + [河 5.8] + [伏せ牌 1.4] + 余白。
const double portraitTableUnits = 23;

/// 縦長の中央パネル幅(河の牌幅の何倍か)。上家・下家の河(4 段で奥行き 7.2)を
/// 左右に置いた残り 8.6 に収める。
const double portraitCenterUnits = 8.4;

/// 縦長の手牌の牌幅 = 画面幅 / この値。手牌の列は 13 枚 + 間隔 + ツモ牌で
/// 約 15.1 牌ぶん。横長(16.2)より余白を詰める。
const double portraitHandUnits = 15.5;

/// 縦長で右の安全領域の余白がこの幅以上なら、手牌の列だけをその余白まで伸ばす。
/// iPhone Duo の外側画面(466×678pt、右の余白 約 84pt)のための構成。
const double minUsableRightInset = 40;

/// 上の構成で、手牌の列の左に空ける幅。Duo は左端(ヒンジ側)の本体の縁に指が
/// 当たり、端の牌を押せない(2026-12-29 実機で確認)。
const double edgeHandLeft = 28;

/// 上の構成で、手牌の列と画面の右端の間に空ける幅。
const double edgeHandRight = 12;

/// [size](安全領域を除いた描画領域)から卓の寸法を決める。
///
/// - [rightInset]: [size] の右外にある安全領域の余白の幅。
/// - [topBand]: 縦長で卓の上に確保する帯(閉じる・成績表などのボタン)の高さ。
/// - [bottomBand]: 手牌とは別に、画面下端に確保する帯の高さ(読みクイズの解答バーなど)。
/// - [hasHand]: 自分の手牌を下端に置くか。
///
/// 横長の値は、縦長対応前の対局画面の式と同じ(見た目を変えない)。
TableLayout tableLayoutOf(
  Size size, {
  double topBand = 48,
  double bottomBand = 0,
  bool hasHand = true,
  double rightInset = 0,
}) {
  final w = size.width;
  final h = size.height;
  if (!isPortraitSize(size)) {
    final handW = hasHand ? min(w / 16.2, h / 6.2) : 0.0;
    return TableLayout(
      orientation: TableOrientation.landscape,
      riverW: h / 24,
      centerScale: min(w * 0.36, h * 0.58),
      handW: handW,
      tableRect: Rect.fromLTWH(0, 0, w, h),
      stripH: 0,
      tooNarrow: hasHand && handW < minHandTileWidth,
    );
  }

  final extendHand = hasHand && rightInset >= minUsableRightInset;
  final handLeft = extendHand ? edgeHandLeft : 0.0;
  final handRight = extendHand ? edgeHandRight - rightInset : 0.0;
  final handW = hasHand ? (w - handLeft - handRight) / portraitHandUnits : 0.0;
  final handBlock = hasHand ? handW * TileWidget.aspect + 8 : 0.0;
  // 帯は「操作ボタン(高さ約 44)」と「自分の副露(加槓は横向き 2 枚重ね)」の高い方。
  // 副露の大きさは河の牌幅に依存するので、仮の一辺で一度求めてから決め直す。
  double stripOf(double riverW) => hasHand ? max(56.0, riverW * 0.9 * 1.8) : 0;
  double availOf(double strip) =>
      max(0.0, h - topBand - bottomBand - strip - handBlock - 8);
  var strip = stripOf(min(w, availOf(56)) / portraitTableUnits);
  final avail = availOf(strip);
  final side = min(w, avail);
  final riverW = side / portraitTableUnits;
  strip = stripOf(riverW);
  // 細長い画面では縦が余る。卓・帯・手牌をひとかたまりにして、余りを
  // 上(ボタン帯の下)と下(手牌の下)に半分ずつ配る(2026-12-17: 手牌が下端に
  // 離れすぎるとの指摘で、卓だけ中央・手牌は下端、から変更)。
  final slack = availOf(strip) - side;
  final top = topBand + slack / 2;
  return TableLayout(
    orientation: TableOrientation.portrait,
    riverW: riverW,
    centerScale: riverW * portraitCenterUnits,
    handW: handW,
    tableRect: Rect.fromLTWH((w - side) / 2, top, side, side),
    stripH: strip,
    tooNarrow: hasHand && handW < minHandTileWidth,
    handBottom: hasHand ? slack / 2 : 0,
    handLeft: handLeft,
    handRight: handRight,
  );
}

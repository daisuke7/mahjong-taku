import 'package:material_ui/material_ui.dart';

import 'fold.dart';
import 'table_layout.dart';

/// 半開きの折り目を、このビルダーの領域の座標で受け取る(無ければ null)。
///
/// 領域は `SafeArea` の中で、画面の左下まで届いていること(`Scaffold` の body。
/// `AppBar` の有無は問わない)。
class FoldBuilder extends StatelessWidget {
  final Widget Function(BuildContext context, Rect? fold, Size area) builder;

  const FoldBuilder({super.key, required this.builder});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) =>
        builder(context, localFoldOf(context, c.biggest), c.biggest),
  );
}

/// 半開きのとき、[first] を左(縦長では上)、[second] を右(縦長では下)に分けて置く。
/// それ以外では [flat] をそのまま出す。
class FoldPanes extends StatelessWidget {
  final Widget flat;
  final Widget first;
  final Widget second;

  const FoldPanes({
    super.key,
    required this.flat,
    required this.first,
    required this.second,
  });

  @override
  Widget build(BuildContext context) => FoldBuilder(
    builder: (context, fold, area) {
      if (fold == null) return flat;
      return isVerticalFold(fold)
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: fold.left, child: first),
                SizedBox(width: fold.width),
                Expanded(child: second),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: fold.top, child: first),
                SizedBox(height: fold.height),
                Expanded(child: second),
              ],
            );
    },
  );
}

/// 左右 3 : 2 の 2 列の画面(ロビー・部屋を探す)。半開きのときは、列の境目を
/// 折り目に合わせる。
class TwoPanes extends StatefulWidget {
  final Widget first;
  final Widget second;

  const TwoPanes({super.key, required this.first, required this.second});

  @override
  State<TwoPanes> createState() => _TwoPanesState();
}

class _TwoPanesState extends State<TwoPanes> {
  // 分け方が変わっても、入力中の文字・フォーカス・スクロール位置を保つ
  final _first = GlobalKey();
  final _second = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final first = KeyedSubtree(key: _first, child: widget.first);
    final second = KeyedSubtree(key: _second, child: widget.second);
    return FoldPanes(
      flat: Row(
        children: [
          Expanded(flex: 3, child: first),
          Container(width: 1, color: Colors.white12),
          Expanded(flex: 2, child: second),
        ],
      ),
      first: first,
      second: second,
    );
  }
}

/// 半開きのとき、[child] を折り目の右(縦長では下)に収める。
class FoldSide extends StatelessWidget {
  final Widget child;

  const FoldSide({super.key, required this.child});

  @override
  Widget build(BuildContext context) => FoldBuilder(
    builder: (context, fold, area) =>
        Padding(padding: foldSideInsets(fold), child: child),
  );
}

/// 縦にスクロールする内容に足す余白。縦の折り目なら右側に収め、横の折り目なら
/// 最後の行まで折り目より上へ送れるように下を空ける。
EdgeInsets foldScrollInsets(Rect? fold, Size area) => switch (fold) {
  null => EdgeInsets.zero,
  final f when isVerticalFold(f) => foldSideInsets(f),
  final f => EdgeInsets.only(bottom: area.height - f.top),
};

/// 縦に並べる一覧。半開きのとき、横長では折り目の右に収める。縦長では、折り目に
/// 重なった行を必ず外へ送れるように、下に余白を足してスクロールできるようにする。
class FoldListView extends StatelessWidget {
  final EdgeInsets padding;
  final List<Widget> children;

  const FoldListView({
    super.key,
    this.padding = const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
    required this.children,
  });

  @override
  Widget build(BuildContext context) => FoldBuilder(
    builder: (context, fold, area) => ListView(
      padding: padding + foldScrollInsets(fold, area),
      children: children,
    ),
  );
}

/// 題名と操作を縦に並べて中央に置くメニュー画面。半開きのときは、題名と操作を
/// 折り目の両側に分ける。
class FoldMenu extends StatefulWidget {
  final List<Widget> heading;
  final List<Widget> controls;

  const FoldMenu({super.key, required this.heading, required this.controls});

  @override
  State<FoldMenu> createState() => _FoldMenuState();
}

class _FoldMenuState extends State<FoldMenu> {
  // 分け方が変わっても(折り目がキーボードの下に隠れたときも含む)、
  // 入力中の文字とフォーカスを保つ
  final _controls = GlobalKey();

  Widget _column(List<Widget> children, {Key? key}) =>
      Column(key: key, mainAxisSize: MainAxisSize.min, children: children);

  Widget _centered(Widget child) =>
      Center(child: SingleChildScrollView(child: child));

  @override
  Widget build(BuildContext context) {
    final controls = _column(widget.controls, key: _controls);
    return FoldPanes(
      flat: _centered(
        _column([...widget.heading, const SizedBox(height: 20), controls]),
      ),
      first: _centered(_column(widget.heading)),
      second: _centered(controls),
    );
  }
}

/// 縦の折り目があるとき、`AppBar` の題名を左に寄せる(iOS は中央揃えが既定で、
/// ちょうど折り目に重なるため)。`MaterialApp.builder` で全画面にかける。
class FoldAppBarTheme extends StatelessWidget {
  final Widget child;

  const FoldAppBarTheme({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fold = halfOpenFoldOf(MediaQuery.displayFeaturesOf(context));
    return Theme(
      data: fold != null && isVerticalFold(fold)
          ? theme.copyWith(
              appBarTheme: theme.appBarTheme.copyWith(centerTitle: false),
            )
          : theme,
      child: child,
    );
  }
}

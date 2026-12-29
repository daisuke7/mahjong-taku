import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'table_layout.dart';

/// 折り目を避けるために空ける幅の下限(pt)。Android は幅 0 の折り目を渡すことが
/// あるので、iPhone Duo の折り目の領域(40pt)に合わせて広げる。
const double minFoldGap = 40;

/// 半開きの折り目を [features] から取り出す。平らに開いているとき・折り目が
/// 無いときは null(平らなら避けなくてよい。docs/portrait-layout-design.md)。
Rect? halfOpenFoldOf(Iterable<DisplayFeature> features) {
  for (final f in features) {
    final folds =
        f.type == DisplayFeatureType.fold || f.type == DisplayFeatureType.hinge;
    if (!folds || f.state != DisplayFeatureState.postureHalfOpened) continue;
    final b = f.bounds;
    return isVerticalFold(b)
        ? Rect.fromLTRB(
            b.center.dx - _half(b.width),
            b.top,
            b.center.dx + _half(b.width),
            b.bottom,
          )
        : Rect.fromLTRB(
            b.left,
            b.center.dy - _half(b.height),
            b.right,
            b.center.dy + _half(b.height),
          );
  }
  return null;
}

double _half(double thickness) =>
    (thickness < minFoldGap ? minFoldGap : thickness) / 2;

/// 半開きの折り目を、大きさ [area] の領域の座標に直す。無ければ null。
///
/// 領域は安全領域の内側にあって、左端と下端が安全領域に接していること
/// (`Scaffold` の body の `SafeArea` の中)。上に `AppBar` があってもよい。
Rect? localFoldOf(BuildContext context, Size area) {
  final fold = halfOpenFoldOf(MediaQuery.displayFeaturesOf(context));
  if (fold == null) return null;
  // SafeArea の中では MediaQuery の余白が 0 になっているので、画面から読む
  final view = View.of(context);
  final ratio = view.devicePixelRatio;
  final bottom =
      (view.viewInsets.bottom > view.padding.bottom
          ? view.viewInsets.bottom
          : view.padding.bottom) /
      ratio;
  final top = view.physicalSize.height / ratio - bottom - area.height;
  final local = fold.shift(Offset(-view.padding.left / ratio, -top));
  // 領域の途中を通らない折り目は避けなくてよい
  final inside = isVerticalFold(local)
      ? local.left > 0 && local.right < area.width
      : local.top > 0 && local.bottom < area.height;
  return inside ? local : null;
}

/// 折り目の右(縦の折り目)か下(横の折り目)の片側に収めるための余白。
EdgeInsets foldSideInsets(Rect? fold) => switch (fold) {
  null => EdgeInsets.zero,
  final f when isVerticalFold(f) => EdgeInsets.only(left: f.right),
  final f => EdgeInsets.only(top: f.bottom),
};

/// iOS 側(ios/Runner/SceneDelegate.swift)が送る [左, 上, 幅, 高さ] を、半開きの
/// 折り目に直す。折り目が無いとき(空)や形が違うときは null。
DisplayFeature? foldFeatureFromEvent(Object? event) {
  if (event is! List || event.length != 4) return null;
  final v = [
    for (final e in event)
      if (e is num) e.toDouble(),
  ];
  if (v.length != 4) return null;
  return DisplayFeature(
    bounds: Rect.fromLTWH(v[0], v[1], v[2], v[3]),
    type: DisplayFeatureType.fold,
    state: DisplayFeatureState.postureHalfOpened,
  );
}

/// 半開きの折り目を MediaQuery.displayFeatures に入れる。
///
/// Flutter 3.50 の iOS は displayFeatures を埋めないので、代わりに iOS 側から
/// 受け取る。Flutter が対応したら(flutter/flutter の PR #193025)この widget と
/// Swift 側を消せば、残りはそのまま動く。Android は Flutter が埋める。
///
/// 動作確認用: --dart-define=FAKE_FOLD=true で、画面の中央に半開きの折り目が
/// あるものとして表示する(折り目の位置に暗い帯も描く)。
class FoldFeatures extends StatefulWidget {
  static const EventChannel channel = EventChannel('mahjong_taku/fold');

  final Widget child;
  final bool fake;

  const FoldFeatures({
    super.key,
    required this.child,
    this.fake = const bool.fromEnvironment('FAKE_FOLD'),
  });

  @override
  State<FoldFeatures> createState() => _FoldFeaturesState();
}

class _FoldFeaturesState extends State<FoldFeatures> {
  StreamSubscription<Object?>? _subscription;
  DisplayFeature? _fold;

  @override
  void initState() {
    super.initState();
    if (widget.fake || kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    _subscription = FoldFeatures.channel.receiveBroadcastStream().listen(
      (event) => setState(() => _fold = foldFeatureFromEvent(event)),
      // 受け取れなければ、折り目なしとして扱う
      onError: (Object _) {},
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  DisplayFeature _fakeFold(Size s) => DisplayFeature(
    bounds: isPortraitSize(s)
        ? Rect.fromLTWH(0, s.height / 2 - 20, s.width, 40)
        : Rect.fromLTWH(s.width / 2 - 20, 0, 40, s.height),
    type: DisplayFeatureType.fold,
    state: DisplayFeatureState.postureHalfOpened,
  );

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final fold = widget.fake ? _fakeFold(mq.size) : _fold;
    // Flutter が折り目を渡してきたら、そちらを使う
    final known = mq.displayFeatures.any(
      (f) =>
          f.type == DisplayFeatureType.fold ||
          f.type == DisplayFeatureType.hinge,
    );
    return MediaQuery(
      data: fold == null || known
          ? mq
          : mq.copyWith(displayFeatures: [...mq.displayFeatures, fold]),
      child: Stack(
        children: [
          widget.child,
          if (widget.fake && fold != null)
            Positioned.fromRect(
              rect: fold.bounds,
              child: const IgnorePointer(
                child: ColoredBox(color: Color(0x33000000)),
              ),
            ),
        ],
      ),
    );
  }
}

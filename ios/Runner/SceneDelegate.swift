import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private var foldChannel: FlutterEventChannel?

  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    installFoldProbe()
  }

  /// 半開きの折り目の位置を Dart へ渡す(受け側は lib/ui/widgets/fold.dart)。
  /// Flutter が iOS で MediaQuery.displayFeatures を埋めるようになったら
  /// (flutter/flutter の PR #193025)、FoldProbeView ごと消してよい。
  private func installFoldProbe() {
    guard let controller = window?.rootViewController as? FlutterViewController,
      let root = controller.view
    else { return }
    let channel = FlutterEventChannel(
      name: "mahjong_taku/fold", binaryMessenger: controller.binaryMessenger)
    foldChannel = channel
    guard #available(iOS 27.1, *) else {
      // 折り目の API が無い OS。受け口だけ用意し、何も送らない
      channel.setStreamHandler(NoFoldStreamHandler())
      return
    }
    let probe = FoldProbeView(frame: root.bounds)
    probe.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    root.addSubview(probe)
    channel.setStreamHandler(probe)
  }
}

private final class NoFoldStreamHandler: NSObject, FlutterStreamHandler {
  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  { nil }

  func onCancel(withArguments arguments: Any?) -> FlutterError? { nil }
}

/// Flutter の画面に重ねる、透明で操作を受けないビュー。layoutSubviews で読んだ
/// 折り目の領域は UIKit が監視し、変わると layoutSubviews を呼び直す。
@available(iOS 27.1, *)
private final class FoldProbeView: UIView, FlutterStreamHandler {
  private var sink: FlutterEventSink?
  private var fold: CGRect?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    backgroundColor = .clear
    isAccessibilityElement = false
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // 有効な領域だけが返る(平らに開いているときの折り目は無効なので含まれない)
    let current = reservedRegions(kind: .division).first?.frame
    guard current != fold else { return }
    fold = current
    send()
  }

  private func send() {
    // [左, 上, 幅, 高さ]。折り目が無ければ空
    sink?(fold.map { [$0.minX, $0.minY, $0.width, $0.height].map(Double.init) } ?? [Double]())
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    sink = events
    send()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }
}

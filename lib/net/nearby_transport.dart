/// 近距離P2Pトランスポート(nearby_service)。
///
/// 共通のWi-Fiがなくても接続できる:
/// * iOS同士: Multipeer Connectivity(Bluetooth/直接Wi-Fi)。
///   生メッセージストリームを送信者IDで振り分けることで、
///   ホストは複数クライアントと同時通信できる。
/// * Android同士: Wi-Fi Direct。プラグインの制約(1対1ソケット)により
///   ホストが近距離で受けられるのは1人まで。
/// * iOS⇔Androidの近距離直結はプラットフォーム制約で不可
///   (その場合はテザリングでWi-Fi経由に)。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nearby_service/nearby_service.dart';

import 'transport.dart';

bool get nearbySupported => Platform.isIOS || Platform.isAndroid;

NearbyService? _instance;

NearbyService get _service => _instance ??= NearbyService.getInstance();

/// 近距離ピアを部屋として表示するための情報
class NearbyRoom {
  final String id;
  final String name;

  const NearbyRoom({required this.id, required this.name});
}

/// 受信した内容を、送信者 ID ごとの受け手に振り分ける。
///
/// 受け手がまだいない送信者の分は預かっておき、[register] で順に渡す。
/// ホストが接続に気づくのは端末の一覧が届いたとき(iOS は 2 秒おき)で、参加者は
/// その前に最初のメッセージ(hello)を 1 度だけ送ってくる。捨てると参加できない。
class SenderDemux<T> {
  static const _maxPending = 64;

  final _sinks = <String, void Function(T)>{};
  final _pending = <String, List<T>>{};

  void push(String sender, T content) {
    final sink = _sinks[sender];
    if (sink != null) {
      sink(content);
      return;
    }
    final waiting = _pending[sender] ??= [];
    if (waiting.length < _maxPending) waiting.add(content);
  }

  void register(String sender, void Function(T) sink) {
    _sinks[sender] = sink;
    _pending.remove(sender)?.forEach(sink);
  }

  void unregister(String sender, void Function(T) sink) {
    if (_sinks[sender] == sink) _sinks.remove(sender);
  }

  /// 預かっている分を捨てる(前の接続の残りを次の接続に渡さない)。
  void forget(String sender) => _pending.remove(sender);
}

/// iOS: 全員分が 1 本で届く生ストリームの振り分け
final _darwinDemux = SenderDemux<Object?>();
StreamSubscription<dynamic>? _darwinSub;

void _listenDarwinMessages() {
  if (!(Platform.isIOS || Platform.isMacOS)) return;
  _darwinSub ??= NearbyServiceIOSPlatform.instance.messagesStream.listen((
    event,
  ) {
    try {
      final map = event is String
          ? jsonDecode(event) as Map<String, dynamic>
          : (event as Map).cast<String, dynamic>();
      final message = ReceivedNearbyMessage.fromJson(map);
      _darwinDemux.push(message.sender.id, message.content);
    } catch (_) {
      // 解釈できないイベントは無視
    }
  });
}

/// nearby_service 上のバイトリンク。テキストしか運べないので
/// 宣言は「上限なし・圧縮なし・テキストのみ」(整形層が base64 で包む)。
class NearbyLink implements ByteLink {
  final NearbyDeviceInfo peer;
  final _incoming = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  StreamSubscription<NearbyDevice?>? _deviceSub;

  @override
  LinkProfile get profile => LinkProfile.textOnly;

  NearbyLink(this.peer) {
    // 相手のロストを監視
    _deviceSub = _service.getConnectedDeviceStreamById(peer.id).listen((d) {
      if (d == null || !d.status.isConnected) {
        _finish();
      }
    });
  }

  /// 受信を始める(iOS)。[incoming] を聞く側の用意ができてから呼ぶ。
  void startReceiving() {
    if (Platform.isIOS || Platform.isMacOS) {
      _darwinDemux.register(peer.id, pushContent);
    }
  }

  /// 受信した内容を流し込む(テキスト以外は対象外)
  void pushContent(Object? content) {
    if (content is NearbyMessageTextRequest && !_incoming.isClosed) {
      _incoming.add(Uint8List.fromList(latin1.encode(content.value)));
    }
  }

  void _finish() {
    if (!_done.isCompleted) _done.complete();
    if (!_incoming.isClosed) _incoming.close();
    _deviceSub?.cancel();
    if (Platform.isIOS || Platform.isMacOS) {
      _darwinDemux.unregister(peer.id, pushContent);
    }
  }

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> send(Uint8List chunk) async {
    await _service.send(
      OutgoingNearbyMessage(
        content: NearbyMessageTextRequest.create(value: latin1.decode(chunk)),
        receiver: peer,
      ),
    );
  }

  @override
  Future<void> close() async {
    _finish();
    try {
      await _service.disconnectById(peer.id);
    } catch (_) {}
  }
}

/// Android: 接続済みの相手と通信チャネルを開き、受信を [link] に流す
Future<void> _openAndroidChannel(String deviceId, NearbyLink link) async {
  await _service.startCommunicationChannel(
    NearbyCommunicationChannelData(
      deviceId,
      messagesListener: NearbyServiceMessagesListener(
        onData: (message) => link.pushContent(message.content),
      ),
    ),
  );
}

/// 初期化と(Androidの)権限確認。失敗理由を文字列で返す(nullなら成功)
Future<String?> prepareNearby({String? deviceName}) async {
  if (!nearbySupported) return 'この端末では近距離接続を利用できません';
  try {
    await _service.initialize(
      data: NearbyInitializeData(darwinDeviceName: deviceName),
    );
    final android = _service.android;
    if (android != null) {
      final granted = await android.requestPermissions();
      if (!(granted)) return '近距離接続には位置情報などの権限が必要です';
      final wifiOn = await android.checkWifiService();
      if (!(wifiOn)) return 'Wi-FiをONにしてください(接続先は不要です)';
    }
    return null;
  } catch (e) {
    return '近距離接続を初期化できませんでした: $e';
  }
}

/// 近距離の相手ごとに、いつ接続を引き受け、いつ切れたとみなすかを決める(純粋な状態)。
///
/// 端末の一覧(数秒おきに全員分が届く)だけで判定する。相手 1 台ごとの接続状態の
/// 通知は、iOS のプラグインでは最後に購読した 1 台分しか届かず、先に入った参加者の
/// 切断に気づけない。
class NearbyPeerGate {
  /// 引き受けた相手 → こちらの通信路がもう終わっているか
  final _held = <String, bool>{};

  /// 一覧 [connected](端末 ID → つながっているか)を受け取り、次を返す。
  /// - attach: 新しくつながった(入り直しを含む)相手
  /// - lost: 切れた相手
  /// - waiting: まだつながっていない相手
  ({List<String> attach, List<String> lost, List<String> waiting}) update(
    Map<String, bool> connected,
  ) {
    final attach = <String>[], lost = <String>[], waiting = <String>[];
    // 一覧から消えただけでは切れたとみなさない(Android は一時的に欠けることがある)
    _held.removeWhere((id, ended) => ended && !connected.containsKey(id));
    connected.forEach((id, isConnected) {
      if (!isConnected) {
        if (_held.remove(id) == false) lost.add(id);
        waiting.add(id);
      } else if (!_held.containsKey(id)) {
        _held[id] = false;
        attach.add(id);
      }
    });
    return (attach: attach, lost: lost, waiting: waiting);
  }

  /// こちらの通信路が終わった。端末の接続が切れるまでの間は、まだ「つながっている」と
  /// 届くので、切れたのを見てから次の接続を引き受ける。
  void ended(String id) {
    if (_held.containsKey(id)) _held[id] = true;
  }
}

/// ホスト側: 近距離の待ち受けを開始する。
/// クライアントがつながるたびに [onChannel] を呼ぶ。
class NearbyHost {
  final void Function(MessageChannel channel) onChannel;
  StreamSubscription<List<NearbyDevice>>? _peersSub;
  final _gate = NearbyPeerGate();
  final _links = <String, NearbyLink>{};
  bool _androidBusy = false;

  NearbyHost({required this.onChannel});

  Future<String?> start({required String roomName}) async {
    final error = await prepareNearby(deviceName: roomName);
    if (error != null) return error;

    _listenDarwinMessages();
    // iOS: ホストは広告側(Advertiser)
    _service.darwin?.setIsBrowser(value: false);
    await _service.discover();

    _peersSub = _service.getPeersStream().listen((peers) {
      final byId = {for (final d in peers) d.info.id: d};
      final change = _gate.update({
        for (final d in peers) d.info.id: d.status.isConnected,
      });
      for (final id in change.lost) {
        _links.remove(id)?._finish();
      }
      for (final id in change.attach) {
        _attach(byId[id]!);
      }
      if (Platform.isIOS || Platform.isMacOS) {
        // Browserからの接続要求を自動で受け入れる
        for (final id in change.waiting) {
          _darwinDemux.forget(id);
          _service.connectById(id).catchError((_) => false);
        }
      }
    });
    return null;
  }

  Future<void> _attach(NearbyDevice device) async {
    final id = device.info.id;
    final android = _service.android != null;
    // Androidは通信チャネルが1本しか張れない
    if (android && _androidBusy) {
      await _service.disconnectById(id).catchError((_) => false);
      return;
    }
    final link = NearbyLink(device.info);
    _links[id] = link;
    if (android) _androidBusy = true;
    link.done.then((_) {
      if (android) _androidBusy = false;
      // 入り直した後の新しい通信路を巻き込まない
      if (identical(_links[id], link)) {
        _links.remove(id);
        _gate.ended(id);
      }
    });
    if (android) {
      try {
        await _openAndroidChannel(id, link);
      } catch (_) {
        await link.close();
        return;
      }
    }
    onChannel(FramedChannel(link));
    link.startReceiving();
  }

  Future<void> stop() async {
    await _peersSub?.cancel();
    try {
      await _service.stopDiscovery();
    } catch (_) {}
  }
}

/// クライアント側: 近距離の部屋を探す
class NearbyBrowser {
  final _rooms = StreamController<List<NearbyRoom>>.broadcast();
  StreamSubscription<List<NearbyDevice>>? _peersSub;
  List<NearbyDevice> _lastPeers = const [];

  Stream<List<NearbyRoom>> get rooms => _rooms.stream;

  Future<String?> start() async {
    final error = await prepareNearby();
    if (error != null) return error;

    _listenDarwinMessages();
    _service.darwin?.setIsBrowser(value: true);
    await _service.discover();

    _peersSub = _service.getPeersStream().listen((peers) {
      _lastPeers = peers;
      if (!_rooms.isClosed) {
        _rooms.add([
          for (final d in peers)
            NearbyRoom(id: d.info.id, name: d.info.displayName),
        ]);
      }
    });
    return null;
  }

  /// 部屋(=ホスト端末)に接続してチャネルを返す
  Future<MessageChannel> join(String deviceId) async {
    final device = _lastPeers.where((d) => d.info.id == deviceId).firstOrNull;
    if (device == null) {
      throw Exception('接続先が見つかりません');
    }
    _darwinDemux.forget(deviceId);
    await _service.connectById(deviceId);

    // 接続完了を待つ
    final connected = await _service
        .getConnectedDeviceStreamById(deviceId)
        .firstWhere((d) => d != null && d.status.isConnected)
        .timeout(const Duration(seconds: 20));

    final channel = NearbyLink(connected!.info);
    if (_service.android != null) {
      await _openAndroidChannel(deviceId, channel);
    }
    final framed = FramedChannel(channel);
    channel.startReceiving();
    return framed;
  }

  Future<void> stop() async {
    await _peersSub?.cancel();
    await _rooms.close();
    try {
      await _service.stopDiscovery();
    } catch (_) {}
  }
}

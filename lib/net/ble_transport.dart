/// BLE(Bluetooth Low Energy)リンク。Wi-Fi が無い場所でも iOS/Android 混合で
/// 接続できる経路(docs/transport-design.md §3)。
///
/// 構成: 卓役(ホスト)がペリフェラル=GATTサーバとして広告し、参加者が
/// セントラルとして接続する星型。
/// * TX 特性(notify): 卓→参加者(局面配信)
/// * RX 特性(write with response): 参加者→卓(操作)
///
/// 整形層(framing.dart)には「上限 = 交渉した通知/書き込み長・圧縮あり・
/// バイナリ可」の [LinkProfile] を宣言する。送信の直列化は整形層が守る。
/// 通知キュー満杯の待ち合わせはプラグインが行う(iOS は isReadyToUpdateSubscribers
/// を待って再送、Android は onNotificationSent / onCharacteristicWrite を待つ)。
///
/// プラグインに触れる部分(BleHost / BleBrowser)は PeripheralManager /
/// CentralManager のインタフェース経由なので、テストでは偽物を差し込める。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';
import 'package:flutter/foundation.dart';

import 'protocol.dart';
import 'transport.dart';

/// サービス/特性の UUID。**一度決めたら変えない**(バージョン間互換そのもの)。
/// プロトコル改定は protocol.dart の protocolVersion で扱う。
final UUID bleServiceUuid = UUID.fromString(
  '94a49276-9037-492e-9e63-0679116336d3',
);

/// 卓→参加者(notify)
final UUID bleTxUuid = UUID.fromString('bd0d86e2-dced-41c6-8e56-8ca029ec1956');

/// 参加者→卓(write)
final UUID bleRxUuid = UUID.fromString('61e75bf3-8e09-4105-b5fd-af8ef65078b2');

/// 参加者側が要求する MTU(Android のみ有効。iOS は OS が決める)
const int bleRequestedMtu = 512;

/// BLE で必ず運べる長さ(既定の ATT_MTU 23 からヘッダ 3 を引いた値)
const int bleMinLength = 20;

/// 交渉した「1件で運べる長さ」から整形層への宣言を作る(純粋関数)。
/// 不明・異常値のときは BLE 最小の 20 バイトに落として必ず届く側に倒す。
LinkProfile bleProfileFor(int maxLength) {
  final n = maxLength < bleMinLength || maxLength > 4096
      ? bleMinLength
      : maxLength;
  return LinkProfile(maxChunkBytes: n, compress: true);
}

/// 部屋の識別値を載せるメーカー固有データの ID(0xFFFF は社内試験用の予約値)。
/// サービス UUID と同じく、変えると版の違う端末どうしで照合できなくなる。
const int bleRoomTagId = 0xFFFF;

/// 部屋名から作る 4 バイトの識別値(UTF-8 の FNV-1a 32bit、ビッグエンディアン)。
/// 広告の 31 バイトは flags 3 + 128bit UUID 18 で残り 10 しかなく、部屋名は
/// 入らない。メーカー固有データの見出し 4 バイトを足して 8 バイトで収まる。
Uint8List bleRoomTag(String roomName) {
  var h = 0x811C9DC5;
  for (final b in utf8.encode(roomName)) {
    h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF;
  }
  return Uint8List(4)..buffer.asByteData().setUint32(0, h);
}

/// 卓役の広告。
///
/// Android では部屋名を載せず、識別値だけを載せる。プラグイン
/// (bluetooth_low_energy_android 6.2.1)は name があると端末の Bluetooth 名
/// そのものを部屋名に書き換え(BluetoothAdapter.setName)、名前変更の通知を
/// 待ってから広告を始める。利用者の端末名を勝手に変える上、既に同じ名前だと
/// 通知が来ず永久に待つ(2026-11-09 Pixel 6 で部屋作成のインジケータが
/// 止まらなかった原因)。参加者側は「BLEの卓」と表示し、入室後に本当の
/// 部屋名を受け取る。iOS は逆に、名前とサービス UUID しか載せられない。
Advertisement bleAdvertisementFor(String roomName, {required bool android}) =>
    Advertisement(
      name: android ? null : roomName,
      serviceUUIDs: [bleServiceUuid],
      manufacturerSpecificData: [
        if (android)
          ManufacturerSpecificData(
            id: bleRoomTagId,
            data: bleRoomTag(roomName),
          ),
      ],
    );

bool get bleSupported =>
    bleSupportedOverride ?? (Platform.isIOS || Platform.isAndroid);

/// テスト用: 偽のマネージャで動かすときに対応可否を上書きする
@visibleForTesting
bool? bleSupportedOverride;

/// BLE 上のバイトリンク。送る/切る手段は役割(ホスト側・参加者側)ごとに
/// 注入する。受信はプラグインのイベントから [pushIncoming] で流し込む。
class BleLink implements ByteLink {
  @override
  final LinkProfile profile;
  final Future<void> Function(Uint8List chunk) sender;
  final Future<void> Function() disconnect;
  final _incoming = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();

  BleLink({
    required this.profile,
    required this.sender,
    required this.disconnect,
  });

  bool get isClosed => _done.isCompleted;

  void pushIncoming(Uint8List chunk) {
    if (!_incoming.isClosed) _incoming.add(chunk);
  }

  /// 相手が切れた(または自分から切った)
  void finish() {
    if (!_done.isCompleted) _done.complete();
    if (!_incoming.isClosed) _incoming.close();
  }

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> send(Uint8List chunk) => sender(chunk);

  @override
  Future<void> close() async {
    finish();
    try {
      await disconnect();
    } catch (_) {}
  }
}

/// 卓役(ホスト)側: ペリフェラルとして広告し、購読してきた参加者ごとに
/// 通信路を作って [onChannel] へ渡す。
class BleHost {
  final void Function(MessageChannel channel) onChannel;
  final PeripheralManager Function() _managerFactory;
  PeripheralManager? _manager;
  final _links = <UUID, BleLink>{};
  final _subs = <StreamSubscription<dynamic>>[];
  late final GATTCharacteristic _tx;
  late final GATTCharacteristic _rx;
  bool _running = false;
  bool _stopped = false;

  BleHost({required this.onChannel, PeripheralManager Function()? manager})
    : _managerFactory = manager ?? PeripheralManager.new;

  /// 接続中の参加者数(表示用)
  int get connectedCount => _links.length;

  /// 待ち受けを開始する。失敗理由を文字列で返す(null なら成功)
  Future<String?> start({required String roomName}) async {
    if (!bleSupported) return linkUnsupported;
    final manager = _manager ??= _managerFactory();
    final ready = await _waitPoweredOn(manager);
    if (ready != null) return ready;
    if (_stopped) return null; // 許可を待つ間に部屋が閉じられた

    _tx = GATTCharacteristic.mutable(
      uuid: bleTxUuid,
      properties: [GATTCharacteristicProperty.notify],
      permissions: [GATTCharacteristicPermission.read],
      descriptors: [],
    );
    _rx = GATTCharacteristic.mutable(
      uuid: bleRxUuid,
      properties: [
        GATTCharacteristicProperty.write,
        GATTCharacteristicProperty.writeWithoutResponse,
      ],
      permissions: [GATTCharacteristicPermission.write],
      descriptors: [],
    );
    final service = GATTService(
      uuid: bleServiceUuid,
      isPrimary: true,
      includedServices: [],
      characteristics: [_tx, _rx],
    );

    _subs.add(
      manager.characteristicNotifyStateChanged.listen((e) {
        if (e.characteristic.uuid != bleTxUuid) return;
        if (e.state) {
          _attach(manager, e.central);
        } else {
          _detach(e.central.uuid);
        }
      }),
    );
    _subs.add(
      manager.characteristicWriteRequested.listen((e) async {
        if (e.characteristic.uuid == bleRxUuid) {
          _links[e.central.uuid]?.pushIncoming(e.request.value);
        }
        try {
          await manager.respondWriteRequest(e.request);
        } catch (_) {}
      }),
    );
    // Android のみ流れる(iOS は購読解除で検知する)。iOS のプラグイン
    // (bluetooth_low_energy_darwin 6.2.1)はこの getter 自体が UnsupportedError を
    // 投げるので、購読できなければ黙って使わない(2026-11-09 iPhone 12 Pro で
    // 「BLE を開始できませんでした」になっていた原因)。
    try {
      _subs.add(
        manager.connectionStateChanged.listen((e) {
          if (e.state == ConnectionState.disconnected) _detach(e.central.uuid);
        }),
      );
    } on UnsupportedError {
      // iOS: 切断は characteristicNotifyStateChanged(購読解除)で検知する
    }

    try {
      await manager.removeAllServices();
      await manager.addService(service);
      await manager
          .startAdvertising(
            bleAdvertisementFor(roomName, android: Platform.isAndroid),
          )
          .timeout(bleAdvertiseTimeout);
    } catch (e) {
      await stop();
      return 'BLE の待ち受けを開始できませんでした: $e';
    }
    _running = true;
    return null;
  }

  Future<void> _attach(PeripheralManager manager, Central central) async {
    if (_links.containsKey(central.uuid)) return;
    int maxLen;
    try {
      maxLen = await manager.getMaximumNotifyLength(central);
    } catch (_) {
      maxLen = bleMinLength;
    }
    final link = BleLink(
      profile: bleProfileFor(maxLen),
      sender: (chunk) =>
          manager.notifyCharacteristic(central, _tx, value: chunk),
      disconnect: () async {
        // iOS のペリフェラルは相手を切断できない(購読解除を待つ)
        if (Platform.isAndroid) await manager.disconnect(central);
      },
    );
    _links[central.uuid] = link;
    link.done.then((_) {
      if (identical(_links[central.uuid], link)) _links.remove(central.uuid);
    });
    onChannel(FramedChannel(link));
  }

  void _detach(UUID uuid) {
    _links.remove(uuid)?.finish();
  }

  Future<void> stop() async {
    _stopped = true;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    for (final l in _links.values.toList()) {
      l.finish();
    }
    _links.clear();
    final manager = _manager;
    if (manager != null && _running) {
      try {
        await manager.stopAdvertising();
      } catch (_) {}
      try {
        await manager.removeAllServices();
      } catch (_) {}
    }
    _running = false;
  }
}

/// 参加者から見た BLE の部屋
class BleRoom {
  final String id;
  final String name;

  /// 広告に載っていた部屋の識別値(Android の卓のみ)
  final Uint8List? tag;

  const BleRoom({required this.id, required this.name, this.tag});

  /// [roomName] の部屋か(中断した対局への自動合流で使う)。
  /// 識別値があればそれで決める。無ければ名前で比べる。iOS の広告は名前に
  /// 使える長さが短く、途中で切れて届くことがあるので、部屋名の末尾(の卓)が
  /// 欠けている名前は、先頭が一致すれば同じ部屋とみなす。
  bool isRoom(String roomName) {
    final t = tag;
    if (t != null) return listEquals(t, bleRoomTag(roomName));
    if (name == roomName) return true;
    // 文字の途中で切れた残りは置換文字になる
    final head = name.replaceFirst(RegExp('\uFFFD+\$'), '');
    return head.isNotEmpty &&
        !head.endsWith(roomNameOf('')) &&
        roomName.startsWith(head);
  }
}

/// 参加者側: サービス UUID で卓を探し、接続して通信路を返す。
class BleBrowser {
  final CentralManager Function() _managerFactory;
  CentralManager? _manager;
  final _rooms = StreamController<List<BleRoom>>.broadcast();
  final _found = <String, ({Peripheral peripheral, BleRoom room})>{};
  StreamSubscription<dynamic>? _discoverSub;

  BleBrowser({CentralManager Function()? manager})
    : _managerFactory = manager ?? CentralManager.new;

  Stream<List<BleRoom>> get rooms => _rooms.stream;

  /// 探索を開始する。失敗理由を文字列で返す(null なら成功)
  Future<String?> start() async {
    if (!bleSupported) return linkUnsupported;
    final manager = _manager ??= _managerFactory();
    final ready = await _waitPoweredOn(manager);
    if (ready != null) return ready;
    _discoverSub = manager.discovered.listen((e) {
      if (!e.advertisement.serviceUUIDs.contains(bleServiceUuid)) return;
      final id = e.peripheral.uuid.toString();
      final before = _found[id]?.room;
      if (before == null) {
        debugPrint(
          '[BLE browser] 発見 $id name=${e.advertisement.name} '
          'mfg=${[for (final m in e.advertisement.manufacturerSpecificData) '${m.id}:${m.data}']}',
        );
      }
      _found[id] = (
        peripheral: e.peripheral,
        room: BleRoom(
          id: id,
          name: e.advertisement.name ?? before?.name ?? 'BLEの卓',
          tag:
              e.advertisement.manufacturerSpecificData
                  .where((m) => m.id == bleRoomTagId)
                  .firstOrNull
                  ?.data ??
              before?.tag,
        ),
      );
      if (!_rooms.isClosed) {
        _rooms.add([for (final f in _found.values) f.room]);
      }
    });
    try {
      await manager.startDiscovery(serviceUUIDs: [bleServiceUuid]);
    } catch (e) {
      return 'BLE の探索を開始できませんでした: $e';
    }
    return null;
  }

  /// 探し直す。入室で探索は止まるので、部屋が閉じた後や入室に失敗した後に使う。
  /// 閉じた部屋の古い広告は忘れる。
  Future<void> restart() async {
    final manager = _manager;
    debugPrint(
      '[BLE browser] 探し直し manager=${manager != null} '
      'closed=${_rooms.isClosed} state=${manager?.state}',
    );
    if (manager == null || _rooms.isClosed) return;
    _found.clear();
    _rooms.add(const []);
    try {
      await manager.stopDiscovery();
    } catch (e) {
      debugPrint('[BLE browser] 探索の停止に失敗: $e');
    }
    try {
      await manager.startDiscovery(serviceUUIDs: [bleServiceUuid]);
      debugPrint('[BLE browser] 探索を再開');
    } catch (e) {
      debugPrint('[BLE browser] 探索の再開に失敗: $e');
    }
  }

  /// 部屋(=卓役の端末)に接続して通信路を返す
  Future<MessageChannel> join(String id) async {
    debugPrint('[BLE browser] 接続開始 $id');
    final manager = _manager;
    final found = _found[id];
    if (manager == null || found == null) {
      throw Exception('接続先が見つかりません');
    }
    final peripheral = found.peripheral;
    try {
      await manager.stopDiscovery();
    } catch (_) {}
    try {
      await manager.connect(peripheral).timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('[BLE browser] 接続に失敗: $e');
      await _drop(manager, peripheral);
      rethrow;
    }
    debugPrint('[BLE browser] 接続した。サービスを調べる');
    // 相手が部屋を閉じる途中だと応答が返らないことがあるので上限を付ける
    final List<GATTService> services;
    try {
      services = await manager.discoverGATT(peripheral).timeout(bleGattTimeout);
    } catch (e) {
      debugPrint('[BLE browser] サービスの取得に失敗: $e');
      await _drop(manager, peripheral);
      rethrow;
    }
    final service = services.where((s) => s.uuid == bleServiceUuid).firstOrNull;
    if (service == null) {
      debugPrint('[BLE browser] 卓のサービスが無い');
      await _drop(manager, peripheral);
      throw Exception('麻雀卓のサービスが見つかりません');
    }
    final tx = service.characteristics.where((c) => c.uuid == bleTxUuid).first;
    final rx = service.characteristics.where((c) => c.uuid == bleRxUuid).first;
    if (Platform.isAndroid) {
      try {
        await manager.requestMTU(peripheral, mtu: bleRequestedMtu);
      } catch (_) {}
    }
    int maxLen;
    try {
      maxLen = await manager.getMaximumWriteLength(
        peripheral,
        type: GATTCharacteristicWriteType.withResponse,
      );
    } catch (_) {
      maxLen = bleMinLength;
    }
    final link = BleLink(
      profile: bleProfileFor(maxLen),
      sender: (chunk) => manager.writeCharacteristic(
        peripheral,
        rx,
        value: chunk,
        type: GATTCharacteristicWriteType.withResponse,
      ),
      disconnect: () => manager.disconnect(peripheral),
    );
    final notifySub = manager.characteristicNotified.listen((e) {
      if (e.peripheral.uuid == peripheral.uuid &&
          e.characteristic.uuid == bleTxUuid) {
        link.pushIncoming(e.value);
      }
    });
    final stateSub = manager.connectionStateChanged.listen((e) {
      if (e.peripheral.uuid == peripheral.uuid &&
          e.state == ConnectionState.disconnected) {
        link.finish();
      }
    });
    link.done.then((_) {
      notifySub.cancel();
      stateSub.cancel();
    });
    // 購読してから hello を送る(整形層が最初のメッセージを送る前に確立する)
    try {
      await manager
          .setCharacteristicNotifyState(peripheral, tx, state: true)
          .timeout(bleGattTimeout);
    } catch (e) {
      debugPrint('[BLE browser] 購読に失敗: $e');
      link.finish();
      await _drop(manager, peripheral);
      rethrow;
    }
    debugPrint('[BLE browser] 購読した');
    return FramedChannel(link);
  }

  /// 失敗した接続を片付ける(後から接続だけ成立して残らないようにする)。
  /// iOS は未接続の相手の取り消しに応答を返さないことがあるので、長くは待たない。
  Future<void> _drop(CentralManager manager, Peripheral peripheral) async {
    try {
      await manager.disconnect(peripheral).timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  Future<void> stop() async {
    await _discoverSub?.cancel();
    _discoverSub = null;
    await _rooms.close();
    final manager = _manager;
    if (manager != null) {
      try {
        await manager.stopDiscovery();
      } catch (_) {}
    }
  }
}

/// 状態が unknown のまま待つ上限。初回は Bluetooth 許可のアラートが出ている間
/// unknown が続く(iOS は許可するまで CoreBluetooth が状態を返さない)ので、
/// 利用者がアラートを読んで答える時間を十分に取る(2026-11-09: 3秒だと
/// アラートを押す前にタイムアウトして「状態を取得できません」になっていた)。
@visibleForTesting
Duration bleUnknownStateTimeout = const Duration(seconds: 60);

/// 広告開始の応答を待つ上限。プラグインがコールバックを待ったまま返って来ない
/// 事例(上記 setName)があるので、部屋作成の画面を道連れにしないために切る。
@visibleForTesting
Duration bleAdvertiseTimeout = const Duration(seconds: 10);

/// 接続後のサービス取得・購読の応答を待つ上限。
@visibleForTesting
Duration bleGattTimeout = const Duration(seconds: 10);

/// Bluetooth が使える状態になるまで待つ(Android は権限要求も行う)。
/// 使えない理由があれば文字列で返す。
Future<String?> _waitPoweredOn(BluetoothLowEnergyManager manager) async {
  var state = manager.state;
  final role = manager is PeripheralManager ? 'host' : 'browser';
  debugPrint('[BLE $role] 初期状態: $state');
  if (state == BluetoothLowEnergyState.unknown) {
    try {
      state = await manager.stateChanged
          .map((e) {
            debugPrint('[BLE $role] 状態変化: ${e.state}');
            return e.state;
          })
          .firstWhere((s) => s != BluetoothLowEnergyState.unknown)
          .timeout(bleUnknownStateTimeout);
    } catch (e) {
      debugPrint('[BLE $role] unknown のまま諦めた: $e');
      return 'Bluetooth の状態を取得できません';
    }
  }
  if (state == BluetoothLowEnergyState.unauthorized && Platform.isAndroid) {
    try {
      final ok = await manager.authorize();
      if (!ok) return 'Bluetooth の権限が必要です';
      state = manager.state;
      if (state == BluetoothLowEnergyState.unauthorized) {
        state = await manager.stateChanged
            .map((e) => e.state)
            .firstWhere((s) => s != BluetoothLowEnergyState.unauthorized)
            .timeout(const Duration(seconds: 3), onTimeout: () => state);
      }
    } catch (_) {
      return 'Bluetooth の権限が必要です';
    }
  }
  switch (state) {
    case BluetoothLowEnergyState.poweredOn:
      return null;
    case BluetoothLowEnergyState.poweredOff:
      return 'Bluetooth を ON にしてください';
    case BluetoothLowEnergyState.unauthorized:
      return 'Bluetooth の権限が必要です';
    case BluetoothLowEnergyState.unsupported:
      return 'この端末は BLE に対応していません';
    case BluetoothLowEnergyState.unknown:
      return 'Bluetooth の状態を取得できません';
  }
}

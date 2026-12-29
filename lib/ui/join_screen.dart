import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../net/client.dart';
import '../net/discovery.dart';
import '../net/ble_transport.dart';
import '../net/nearby_transport.dart';
import '../net/protocol.dart';
import '../net/transport.dart';
import '../session/suspend.dart';
import '../session/suspend_store.dart';
import 'game_screen.dart';
import 'widgets/fold_layout.dart';
import 'widgets/resume_banner.dart';

class JoinScreen extends StatefulWidget {
  final String playerName;

  /// 動作確認用: 指定があれば画面表示直後にこのアドレスへ自動接続する
  final String? autoConnectHost;

  /// テスト用: BLE の探索の差し替え
  final BleBrowser? bleBrowser;

  const JoinScreen({
    super.key,
    required this.playerName,
    this.autoConnectHost,
    @visibleForTesting this.bleBrowser,
  });

  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  final RoomScanner _scanner = RoomScanner();
  final NearbyBrowser _nearby = NearbyBrowser();
  final TextEditingController _ipController = TextEditingController();
  List<RoomInfo> _lanRooms = [];
  List<NearbyRoom> _nearbyRooms = [];
  String? _nearbyError;
  late final BleBrowser _ble = widget.bleBrowser ?? BleBrowser();
  List<BleRoom> _bleRooms = [];
  String? _bleError;
  StreamSubscription<List<BleRoom>>? _bleSub;
  StreamSubscription<List<RoomInfo>>? _roomSub;
  StreamSubscription<List<NearbyRoom>>? _nearbySub;

  ClientSession? _session; // 接続済み(ロビー待機中)
  LobbyState? _lobby;
  StreamSubscription<LobbyState>? _lobbySub;
  bool _connecting = false;
  bool _navigated = false;

  /// 観戦(ギャラリー)フローの状態表示(null=通常のロビー待機)
  String? _spectateState;

  /// 中断された対局のゲスト復帰情報(あれば復帰ボタンを出す)
  SuspendedGuestGame? _guestSaved;

  /// 復帰ボタンが押され、中断された部屋を探して自動合流する状態
  bool _resumeArmed = false;

  StreamSubscription<bool>? _connectionSub;
  Timer? _searchTimer;

  @override
  void initState() {
    super.initState();
    _scanner.start().catchError((_) {
      // mDNSが使えなくても手動入力で参加できる
    });
    _roomSub = _scanner.rooms.listen((rooms) {
      if (mounted) {
        setState(() => _lanRooms = rooms);
        _tryResumeConnect();
      }
    });
    _startNearby();
    _startBle();
    SuspendStore.loadGuest().then((saved) {
      if (mounted && saved != null) setState(() => _guestSaved = saved);
    });
    final auto = widget.autoConnectHost;
    if (auto != null && auto.isNotEmpty) {
      _ipController.text = auto;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _connectManual();
      });
    }
  }

  Future<void> _startNearby() async {
    final error = await startLink(
      '近距離接続',
      supported: nearbySupported,
      start: _nearby.start,
    );
    if (!mounted) return;
    setState(() => _nearbyError = error);
    if (error == null) {
      _nearbySub = _nearby.rooms.listen((rooms) {
        if (mounted) {
          setState(() => _nearbyRooms = rooms);
          _tryResumeConnect();
        }
      });
    }
  }

  Future<void> _startBle() async {
    final error = await startLink(
      'BLE',
      supported: bleSupported,
      start: _ble.start,
    );
    if (!mounted) return;
    setState(() => _bleError = error);
    if (error == null) {
      _bleSub = _ble.rooms.listen((rooms) {
        if (mounted) {
          setState(() => _bleRooms = rooms);
          _tryResumeConnect();
        }
      });
    }
  }

  /// 入室で名乗る名前。復帰待ち中は、自動でも手動でも中断時の名前で合流する
  /// (復帰ロビーは名前で本人を照合する)
  String get _joinName =>
      (_resumeArmed ? _guestSaved?.playerName : null) ?? widget.playerName;

  /// 復帰モード中: 中断された部屋(名前一致)が見つかったら自動で合流する
  void _tryResumeConnect() {
    final saved = _guestSaved;
    if (!_resumeArmed || saved == null || _connecting || _session != null) {
      return;
    }
    // 探し直しを待つ間は動かない。一覧に残った閉じた部屋へつなぎに行くと、
    // 接続中を理由に探し直しが見送られ、それを繰り返す(2026-12-29 実機)
    if (_searchTimer?.isActive ?? false) return;
    for (final room in _lanRooms) {
      if (room.name == saved.roomName) {
        _connectLan(room.host, room.port);
        return;
      }
    }
    for (final room in _nearbyRooms) {
      if (room.name == saved.roomName) {
        _connectNearby(room);
        return;
      }
    }
    for (final room in _bleRooms) {
      if (room.isRoom(saved.roomName)) {
        _connectBle(room);
        return;
      }
    }
  }

  /// 入室前に戻り、[after] だけ待ってから探し直す(復帰待ち中なら合流も試す)。
  /// Android は探索の開始が 30 秒に 5 回までなので、失敗の繰り返しは間隔を空ける。
  void _searchAgain(Duration after) {
    debugPrint('[復帰] ${after.inSeconds}秒後に探し直す');
    _searchTimer?.cancel();
    // 閉じた部屋は二度とつながらない(ホストは開き直すたびに別の端末に見える)
    setState(() => _bleRooms = const []);
    _searchTimer = Timer(after, () async {
      debugPrint(
        '[復帰] 探し直す mounted=$mounted session=${_session != null} '
        'connecting=$_connecting armed=$_resumeArmed',
      );
      if (!mounted || _session != null || _connecting) return;
      await _ble.restart();
      if (mounted) _tryResumeConnect();
    });
  }

  /// 待機中の部屋から離れる
  void _leaveLobby(ClientSession session) {
    _lobbySub?.cancel();
    _connectionSub?.cancel();
    setState(() {
      _session = null;
      _lobby = null;
      _spectateState = null;
    });
    unawaited(session.dispose());
  }

  void _showMessage(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  void dispose() {
    _searchTimer?.cancel();
    _connectionSub?.cancel();
    _roomSub?.cancel();
    _scanner.stop();
    _nearbySub?.cancel();
    _nearby.stop();
    _bleSub?.cancel();
    _ble.stop();
    _lobbySub?.cancel();
    if (!_navigated) _session?.dispose();
    _ipController.dispose();
    super.dispose();
  }

  Future<void> _connectWith(Future<ClientSession> Function() connector) async {
    if (_connecting) return;
    setState(() => _connecting = true);
    try {
      final session = await connector();
      if (!mounted) {
        await session.dispose();
        return;
      }
      setState(() {
        _session = session;
        _lobby = session.latestLobby;
        _spectateState = null;
      });
      _lobbySub = session.lobbyStream.listen((state) {
        if (mounted) setState(() => _lobby = state);
      });
      // 開始前に部屋が閉じた・切れた → 探す画面に戻る。復帰待ち中なら探し続ける
      // (ホストが通常ロビーから復帰ロビーへ切り替えると、一度ここを通る)
      _connectionSub = session.connectionState.listen((connected) {
        if (connected || !mounted || _navigated) return;
        if (!identical(session, _session)) return;
        debugPrint('[復帰] 待機中の部屋が閉じた');
        _leaveLobby(session);
        if (!_resumeArmed) _showMessage('部屋が閉じられました');
        _searchAgain(const Duration(seconds: 2));
      });
      // 開始通知で対局画面へ
      unawaited(
        session.started.then((_) {
          if (!mounted || _navigated) return;
          _navigated = true;
          // 復帰合流が成立したら保存情報は消費済み(中断すればまた保存される)
          if (_resumeArmed) SuspendStore.clearGuest();
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => GameScreen(session: session)),
          );
        }),
      );
      // 部屋が対局中: 観戦(ギャラリー)フローに入る
      unawaited(
        session.spectatePending.then((_) {
          if (!mounted || _navigated || !identical(session, _session)) return;
          setState(() => _spectateState = 'ホストの観戦許可を待っています…');
        }),
      );
      unawaited(
        session.spectateOffered.then((players) async {
          if (!mounted || _navigated || !identical(session, _session)) return;
          setState(() => _spectateState = '観戦する席を選んでください');
          final watch = await _pickSpectateTarget(players);
          if (!mounted || !identical(session, _session)) return;
          if (watch == null) {
            // 選ばずに閉じた → 観戦をやめる
            await session.dispose();
            setState(() {
              _session = null;
              _spectateState = null;
            });
            return;
          }
          session.chooseSpectate(watch);
          setState(() => _spectateState = '観戦を開始しています…');
        }),
      );
      unawaited(
        session.kicked.then((reason) {
          if (!mounted || _navigated) return;
          _resumeArmed = false; // 断られた部屋へ自動で入り直さない
          _leaveLobby(session);
          _showMessage(reason);
          _searchAgain(const Duration(seconds: 2));
        }),
      );
    } catch (e) {
      debugPrint('[復帰] 接続できなかった: $e');
      if (mounted) {
        _showMessage(_resumeArmed ? '接続できませんでした。探し直します' : '接続できませんでした');
        _searchAgain(const Duration(seconds: 7));
      }
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  void _connectLan(String host, int port) {
    debugPrint('[復帰] Wi-Fi 経由で接続');
    _connectWith(
      () =>
          ClientSession.connect(host: host, port: port, playerName: _joinName),
    );
  }

  void _connectNearby(NearbyRoom room) {
    _connectWith(() async {
      final channel = await _nearby.join(room.id);
      return ClientSession.overChannel(
        channel: channel,
        playerName: _joinName,
        reconnector: () => _rejoinNearby(room.id),
      );
    });
  }

  void _connectBle(BleRoom room) {
    _connectWith(() async {
      final channel = await _ble.join(room.id);
      return ClientSession.overChannel(
        channel: channel,
        playerName: _joinName,
        reconnector: () => _rejoinBle(room.id),
      );
    });
  }

  /// 切断後の BLE 再接続(再探索してつなぎ直す)
  static Future<MessageChannel> _rejoinBle(String id) async {
    final browser = BleBrowser();
    final error = await browser.start();
    if (error != null) throw Exception(error);
    try {
      await browser.rooms
          .firstWhere((rooms) => rooms.any((r) => r.id == id))
          .timeout(const Duration(seconds: 15));
      return await browser.join(id);
    } finally {
      unawaited(browser.stop());
    }
  }

  /// 切断後の近距離再接続(再探索してつなぎ直す)
  static Future<MessageChannel> _rejoinNearby(String deviceId) async {
    final browser = NearbyBrowser();
    final error = await browser.start();
    if (error != null) throw Exception(error);
    try {
      await browser.rooms
          .firstWhere((rooms) => rooms.any((r) => r.id == deviceId))
          .timeout(const Duration(seconds: 15));
      return await browser.join(deviceId);
    } finally {
      unawaited(browser.stop());
    }
  }

  void _connectManual() {
    final parsed = parseHostPort(_ipController.text);
    if (parsed == null) {
      _showMessage('IPアドレスの形式が正しくありません');
      return;
    }
    _connectLan(parsed.host, parsed.port);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_session == null ? '部屋に入る' : '開始を待っています…'),
        backgroundColor: Colors.transparent,
      ),
      body: SafeArea(
        child: _session != null
            ? FoldSide(child: _waitingBody())
            : _searchBody(),
      ),
    );
  }

  /// 観戦する席(プレイヤー)を選ぶダイアログ
  Future<String?> _pickSpectateTarget(List<LobbyPlayer> players) {
    return showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('どの席を観戦しますか?'),
        children: [
          for (final p in players)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, p.name),
              child: Row(
                children: [
                  Icon(
                    p.isCpu ? Icons.smart_toy : Icons.person,
                    size: 18,
                    color: p.isCpu ? Colors.white38 : const Color(0xFFFFE082),
                  ),
                  const SizedBox(width: 8),
                  Text(p.name),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _waitingBody() {
    final lobby = _lobby;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 14),
          Text(
            _spectateState ??
                (lobby == null
                    ? '入室しました'
                    : '${lobby.roomName} — ホストの開始を待っています'),
            style: const TextStyle(fontSize: 16),
          ),
          const SizedBox(height: 10),
          if (lobby != null)
            Wrap(
              spacing: 10,
              children: [
                for (final p in lobby.players)
                  Chip(
                    avatar: Icon(
                      p.isCpu
                          ? Icons.smart_toy
                          : p.gallery
                          ? Icons.visibility
                          : Icons.person,
                      size: 16,
                    ),
                    label: Text(
                      p.isCpu
                          ? 'CPU'
                          : p.gallery
                          ? '${p.name}(観戦)'
                          : p.name,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  /// 中断された対局への復帰カード。
  /// タップで復帰モードになり、部屋が見つかり次第、中断時の名前で自動合流する。
  Widget _resumeCard() {
    final saved = _guestSaved!;
    return SuspendedGameCard(
      leading: _resumeArmed
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      title: _resumeArmed
          ? '「${saved.roomName}」を探しています…'
          : '中断した対局: ${saved.roomName}',
      subtitle: _resumeArmed
          ? 'ホストが復帰待機を始めると自動で合流します'
          : '「${saved.playerName}」として復帰できます',
      onResume: _connecting
          ? null
          : () {
              setState(() => _resumeArmed = true);
              _tryResumeConnect();
            },
      showResume: !_resumeArmed,
      onDiscard: () async {
        await SuspendStore.clearGuest();
        if (mounted) {
          setState(() {
            _guestSaved = null;
            _resumeArmed = false;
          });
        }
      },
    );
  }

  Widget _searchBody() {
    final hasAny =
        _lanRooms.isNotEmpty || _nearbyRooms.isNotEmpty || _bleRooms.isNotEmpty;
    return TwoPanes(
      first: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_guestSaved != null) _resumeCard(),
            const Row(
              children: [
                Text(
                  '見つかった部屋',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                SizedBox(width: 10),
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: !hasAny
                  ? Center(
                      child: Text(
                        '同じWi-Fi内・近く(${nearbySupported ? '同じOS同士' : '非対応'})・BLE の部屋を探しています…\n'
                        '見つからないときはIP入力かテザリングを使ってください',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white54),
                      ),
                    )
                  : ListView(
                      children: [
                        for (final room in _lanRooms)
                          Card(
                            color: const Color(0xFF1B4D2B),
                            child: ListTile(
                              leading: const Icon(
                                Icons.wifi,
                                color: Color(0xFFFFE082),
                              ),
                              title: Text(room.name),
                              subtitle: Text(
                                'Wi-Fi経由 ${room.host}:${room.port}',
                                style: const TextStyle(
                                  color: Colors.white38,
                                  fontSize: 11,
                                ),
                              ),
                              trailing: const Icon(Icons.login),
                              onTap: _connecting
                                  ? null
                                  : () => _connectLan(room.host, room.port),
                            ),
                          ),
                        for (final room in _nearbyRooms)
                          Card(
                            color: const Color(0xFF13424E),
                            child: ListTile(
                              leading: const Icon(
                                Icons.bluetooth_searching,
                                color: Color(0xFF80DEEA),
                              ),
                              title: Text(room.name),
                              subtitle: const Text(
                                '近距離接続(Wi-Fi不要・同じOS同士)',
                                style: TextStyle(
                                  color: Colors.white38,
                                  fontSize: 11,
                                ),
                              ),
                              trailing: const Icon(Icons.login),
                              onTap: _connecting
                                  ? null
                                  : () => _connectNearby(room),
                            ),
                          ),
                        for (final room in _bleRooms)
                          Card(
                            color: const Color(0xFF1E3A5F),
                            child: ListTile(
                              leading: const Icon(
                                Icons.bluetooth,
                                color: Color(0xFF82B1FF),
                              ),
                              title: Text(room.name),
                              subtitle: const Text(
                                'BLE接続(Wi-Fi不要・iPhone/Android混合可)',
                                style: TextStyle(
                                  color: Colors.white38,
                                  fontSize: 11,
                                ),
                              ),
                              trailing: const Icon(Icons.login),
                              onTap: _connecting
                                  ? null
                                  : () => _connectBle(room),
                            ),
                          ),
                      ],
                    ),
            ),
            if (_nearbyError != null)
              Text(
                '近距離接続: $_nearbyError',
                style: const TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 11,
                ),
              ),
            if (_bleError != null)
              Text(
                'BLE接続: $_bleError',
                style: const TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 11,
                ),
              ),
          ],
        ),
      ),
      second: Padding(
        padding: const EdgeInsets.all(12),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'IPアドレスで接続',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text(
                'ホスト画面に表示されているアドレスを入力',
                style: TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _ipController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  hintText: '例: 192.168.1.23',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _connectManual(),
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: _connecting ? null : _connectManual,
                child: Text(_connecting ? '接続中…' : '接続'),
              ),
              const SizedBox(height: 16),
              const Divider(color: Colors.white12),
              const Text(
                'つながらないときは',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              const Text(
                '・共通のWi-Fiがない場合は、誰か1人のスマホで「テザリング(インターネット共有)」をONにして、全員そのWi-Fiに接続してください(通信はその場で完結し、データはほぼ消費しません)\n'
                '・iPhone同士/Android同士なら「近距離接続」でWi-Fiなしでも接続できます(iPhoneとAndroidの近距離直結はOSの制約で不可)',
                style: TextStyle(color: Colors.white54, fontSize: 11.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

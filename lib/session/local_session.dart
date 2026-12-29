/// ソロプレイ(自分+CPU3人)のセッション
library;

import '../engine/ai.dart';
import '../engine/game_engine.dart';
import '../engine/display_text.dart';
import '../engine/models.dart';
import '../net/protocol.dart';
import '../paifu/my_paifu_store.dart';
import 'game_session.dart';
import 'suspend.dart';

class LocalSession extends EngineSideSession {
  late final GameEngine _engine;
  final String _playerName;

  LocalSession({
    required String playerName,
    required GameConfig config,
    int cpuThinkMillis = 550,
    int autoPlayDelayMs = 500,
    int advanceDelayMs = 3000,
    int? seed,
  }) : _playerName = playerName,
       super(UiAgent(), NextGameGate()) {
    _engine = GameEngine(
      config: config,
      names: [playerName, ...cpuPlayerNames.take(3)],
      isCpu: const [false, true, true, true],
      waitNextGame: nextGameGate.wait,
      autoPlayDelayMs: autoPlayDelayMs,
      advanceDelayMs: advanceDelayMs,
      seed: seed,
    );
    _engine.setAgent(0, ui);
    for (var i = 1; i < 4; i++) {
      _engine.seatCpu(
        i,
        thinkMillis: cpuThinkMillis,
        seed: seed == null ? null : seed + i,
      );
    }
    runWithPaifu(_engine);
  }

  /// 中断したソロ対局の復帰(ホスト用の復帰情報から再構築する)
  LocalSession.resume(
    SuspendedHostGame saved, {
    int cpuThinkMillis = 550,
    int autoPlayDelayMs = 500,
    int advanceDelayMs = 3000,
    int? seed,
  }) : _playerName = saved.hostName,
       super(UiAgent(), NextGameGate()) {
    final data = saved.resumeData;
    _engine = GameEngine.fromResume(
      data,
      waitNextGame: nextGameGate.wait,
      autoPlayDelayMs: autoPlayDelayMs,
      advanceDelayMs: advanceDelayMs,
      seed: seed,
    );
    for (var seat = 0; seat < 4; seat++) {
      if (data.names[seat] == saved.hostName) {
        _engine.setAgent(seat, ui, connected: true);
      } else {
        _engine.seatCpu(
          seat,
          thinkMillis: cpuThinkMillis,
          seed: seed == null ? null : seed + seat,
        );
      }
    }
    runWithPaifu(_engine, paifuGameId: saved.paifuGameId);
  }

  @override
  bool get isSpectator => false;

  @override
  Stream<SpectateRequest> get spectateRequests => const Stream.empty();

  @override
  void sendEmote(int emoji) => _engine.castEmote(youSeat, emoji);

  @override
  void advance() => _engine.ackAdvance(youSeat);

  @override
  Future<SuspendedHostGame?> suspend() async {
    final data = _engine.suspendAndCapture();
    return SuspendedHostGame.capture(
      roomName: roomNameOf(_playerName),
      hostName: _playerName,
      data: data,
      savedAt: DateTime.now(),
      paifuGameId: MyPaifuStore.instance.currentGameId,
    );
  }
}

/// 手動牌譜記録の状態機械(docs/manual-paifu-design.md)。
///
/// 対戦用GameEngineとは独立(あちらは配牌先決前提で遅延配牌と相性が悪い)。
/// 記録はイベントソーシング: 操作を [RecEvent] として積み、状態は畳み込みで
/// 導出する。取消は末尾を捨てて畳み直し、「?」の後埋めはイベントを書き換えて
/// 畳み直すだけで済む。
///
/// 配牌は全員「未知13枚」から始め、手出し・鳴き・開示で判明した牌を
/// 「その人の手にあった牌」の集合(resolved)として貯める。保存時に配牌
/// イベントへ割り付ける(あふれた分は不明ツモの中身へ順に割り当てる)。
/// 点数・役・親移動・積み棒はすべてMリーグルール実装(engine部品)が自動処理。
///
/// 対戦エンジンなら起こり得ない操作(リーチ後の鳴き・喰い替え・フリテンのロンなど)は、
/// 入力の誤りとして操作のメソッドが [StateError] で断る。畳み込み([_apply])では
/// 調べないので、以前に保存したイベント列はそのまま読める。
library;

import '../engine/hand.dart';
import '../engine/kuikae.dart';
import '../engine/kyoku_progress.dart';
import '../engine/meld.dart';
import '../engine/models.dart' show relativeSeatOf;
import '../engine/display_text.dart';
import '../engine/paifu_record.dart';
import '../engine/payout.dart';
import '../engine/score.dart';
import '../engine/tile.dart';
import '../engine/yaku.dart';

/// 記録イベント。typeごとに使うフィールドが違う(JSONライクな可変体)。
/// - dora: tile=ドラ牌そのもの
/// - draw: seat, tile(null=不明), rinshan
/// - discard: seat, tile(null=不明), riichi, tsumogiri
/// - pon / daiminkan: seat(鳴いた人), red(ポンで赤を晒すか)
/// - chi: seat, tiles=手から出す2枚
/// - ankan / kakan: seat, tile=牌種
/// - hand: seat, tiles=いま手にあると確認できた牌(配牌編集)
/// - tsumoWin / ronWin: seat, tiles=手の内13枚(null=欠損→手動点数),
///     ronWinのtargetは放銃者。uraTiles=裏ドラ表示牌。manual*=手動点数
/// - ryukyoku: tenpaiSeats, revealedHands(開示された手牌)
class RecEvent {
  final String type;
  int seat;
  int? tile;
  List<int>? tiles;
  int target;
  bool riichi;
  bool tsumogiri;
  bool rinshan;
  bool red;
  List<int>? uraTiles;
  List<int>? tenpaiSeats;
  Map<int, List<int>>? revealedHands;
  int? manualRon; // ロン申告点(手牌欠損時)
  int? manualTsumoChild; // ツモ子払い
  int? manualTsumoDealer; // ツモ親払い

  RecEvent(
    this.type, {
    this.seat = -1,
    this.tile,
    this.tiles,
    this.target = -1,
    this.riichi = false,
    this.tsumogiri = false,
    this.rinshan = false,
    this.red = false,
    this.uraTiles,
    this.tenpaiSeats,
    this.revealedHands,
    this.manualRon,
    this.manualTsumoChild,
    this.manualTsumoDealer,
  });

  /// 保存用JSON(既定値は省く)。後日の編集・再開(構想③)の布石。
  Map<String, dynamic> toJson() => {
    't': type,
    if (seat != -1) 's': seat,
    if (tile != null) 'k': tile,
    if (tiles != null) 'ks': tiles,
    if (target != -1) 'tg': target,
    if (riichi) 'ri': true,
    if (tsumogiri) 'tsu': true,
    if (rinshan) 'rin': true,
    if (red) 'red': true,
    if (uraTiles != null && uraTiles!.isNotEmpty) 'ura': uraTiles,
    if (tenpaiSeats != null) 'ten': tenpaiSeats,
    if (revealedHands != null && revealedHands!.isNotEmpty)
      'rev': {for (final e in revealedHands!.entries) '${e.key}': e.value},
    if (manualRon != null) 'mr': manualRon,
    if (manualTsumoChild != null) 'mc': manualTsumoChild,
    if (manualTsumoDealer != null) 'md': manualTsumoDealer,
  };

  factory RecEvent.fromJson(Map<String, dynamic> j) => RecEvent(
    j['t'] as String,
    seat: j['s'] as int? ?? -1,
    tile: j['k'] as int?,
    tiles: (j['ks'] as List?)?.cast<int>(),
    target: j['tg'] as int? ?? -1,
    riichi: j['ri'] == true,
    tsumogiri: j['tsu'] == true,
    rinshan: j['rin'] == true,
    red: j['red'] == true,
    uraTiles: (j['ura'] as List?)?.cast<int>(),
    tenpaiSeats: (j['ten'] as List?)?.cast<int>(),
    revealedHands: j['rev'] == null
        ? null
        : {
            for (final e in (j['rev'] as Map).entries)
              int.parse(e.key as String): (e.value as List).cast<int>(),
          },
    manualRon: j['mr'] as int?,
    manualTsumoChild: j['mc'] as int?,
    manualTsumoDealer: j['md'] as int?,
  );
}

String _roundHonba(int roundWind, int kyokuNum, int honba) => kyokuLabel(
  roundWind,
  kyokuNum,
  honba: honba,
  alwaysHonba: true,
  honbaSep: ' ',
);

/// 確定済みの1局(遡り編集用のアーカイブ)。
/// [events] は保存時のイベント列で、後埋め編集で書き換わる。
class RecKyokuArchive {
  final int roundWind;
  final int kyokuNum;
  final int honba;
  final int carriedSticks;
  final List<int> startScores;
  List<RecEvent> events;

  RecKyokuArchive({
    required this.roundWind,
    required this.kyokuNum,
    required this.honba,
    required this.carriedSticks,
    required this.startScores,
    required this.events,
  });

  String get label => _roundHonba(roundWind, kyokuNum, honba);

  Map<String, dynamic> toJson() => {
    'round_wind': roundWind,
    'kyoku': kyokuNum,
    'honba': honba,
    'sticks': carriedSticks,
    'start_scores': startScores,
    'events': [for (final e in events) e.toJson()],
  };

  factory RecKyokuArchive.fromJson(Map<String, dynamic> j) => RecKyokuArchive(
    roundWind: j['round_wind'] as int,
    kyokuNum: j['kyoku'] as int,
    honba: j['honba'] as int,
    carriedSticks: j['sticks'] as int,
    startScores: (j['start_scores'] as List).cast<int>(),
    events: [
      for (final e in j['events'] as List)
        RecEvent.fromJson((e as Map).cast<String, dynamic>()),
    ],
  );
}

/// 河の1牌(tile=null は不明打牌)
class RecRiverTile {
  final int? tile;
  final bool riichi;
  final bool tsumogiri;
  final int eventIndex; // 後埋め用: この牌を作った discard イベントの位置
  bool called = false;

  RecRiverTile(this.tile, this.riichi, this.tsumogiri, this.eventIndex);
}

/// 1人分の畳み込み状態
class RecSeat {
  final List<int> known = []; // いま手にあると分かっている牌
  int unknown = 13; // 未知スロット数
  final List<int> resolved = []; // 配牌割り付け用: 未知から確定した牌(確定順)
  final List<Meld> melds = [];
  final List<int> meldEventIdx = []; // meldsと同順: 作成イベントの位置
  final Map<int, int> kakanAt = {}; // 加槓イベント位置 → meldsインデックス
  final List<RecRiverTile> river = [];
  bool riichi = false;
  bool doubleRiichi = false;
  int riichiEventIndex = -1;

  // 責任払い(包): 該当役満を確定させた放銃者の席(-1=なし)
  int paoDaisangen = -1;
  int paoDaisuushi = -1;
  int paoSuukantsu = -1;

  int get handSize => known.length + unknown;
}

/// 局結果(結果画面表示用)
class RecKyokuResult {
  final String type; // 'win' | 'ryukyoku'
  final List<RecWinInfo> wins;
  final List<int> tenpaiSeats;
  final List<int> scoreChanges;
  final List<int> endScores;
  final bool dealerContinues;

  const RecKyokuResult({
    required this.type,
    this.wins = const [],
    this.tenpaiSeats = const [],
    required this.scoreChanges,
    required this.endScores,
    required this.dealerContinues,
  });
}

class RecWinInfo {
  final int seat;
  final int fromSeat; // ツモは -1
  final WinScore? score; // null = 手動点数入力
  final String label; // '満貫' など(手動時は '手動入力')
  final int declared; // 申告点(本場を含み、供託を含まない)
  const RecWinInfo(
    this.seat,
    this.fromSeat,
    this.score,
    this.label,
    this.declared,
  );
}

class RecordEngine {
  final List<String> names; // 席順(席0=起家)

  // 局をまたぐ状態
  int roundWind; // 0=東 1=南 2=西 3=北
  int kyokuNum; // 1..4
  int honba;
  int carriedSticks; // 局開始時の供託
  List<int> scores; // 局開始時の点数(席順)
  final List<Map<String, dynamic>> exportedKyokus = [];

  /// 確定済み局のイベント列(遡っての穴埋め編集に使う)。
  /// exportedKyokus と同順・同数。
  final List<RecKyokuArchive> archives = [];

  // 現在局のイベント列と畳み込み状態
  final List<RecEvent> events = [];
  late List<RecSeat> seats;
  final List<int> doraIndicators = [];
  final List<int> doraTiles = []; // 表示用(ドラ牌そのもの)
  int wallRemaining = 70;
  int currentSeat = 0;
  String phase = 'dora'; // 'dora' | 'draw' | 'discard' | 'exhausted' | 'ended'
  int? drawnTile;
  bool hasDrawn = false;
  bool drawnUnknown = false;
  bool rinshanPending = false; // 直前がカン(次のツモは嶺上)
  int acceptedRiichis = 0; // この局で成立したリーチ本数
  bool anyCall = false;
  RecKyokuResult? result;

  RecordEngine({
    required this.names,
    this.roundWind = 0,
    this.kyokuNum = 1,
    this.honba = 0,
    this.carriedSticks = 0,
    List<int>? startScores,
  }) : scores = startScores ?? List.filled(4, mleagueStartScore) {
    _reset();
  }

  /// 確定済み局のアーカイブから、遡り編集用のエンジンを作る。
  /// 「?」の後埋め(resolveUnknown)と手牌の写し(editHand)だけを行う前提。
  /// 編集後は [exportKyokuJson] で再エクスポートし、archives へ書き戻す。
  factory RecordEngine.replay(RecKyokuArchive a, List<String> names) {
    final eng = RecordEngine(
      names: names,
      roundWind: a.roundWind,
      kyokuNum: a.kyokuNum,
      honba: a.honba,
      carriedSticks: a.carriedSticks,
      startScores: List.of(a.startScores),
    );
    for (final e in a.events) {
      // 以前の牌譜も開けるように、枚数の上限は確かめない
      eng._push(e, checkLimit: false);
    }
    return eng;
  }

  /// 現在の畳み込み状態を1局分のDB互換JSONへ(遡り編集の再エクスポート用)。
  Map<String, dynamic> exportKyokuJson() {
    if (result == null) throw StateError('局が終わっていない');
    return _exportKyoku();
  }

  /// 未確定(「?」と伏せ牌)の数。一覧表示・「完全牌譜」判定に使う。
  ({int marks, int hidden}) get unknownCounts {
    var marks = 0;
    for (final e in events) {
      if ((e.type == 'draw' || e.type == 'discard') && e.tile == null) marks++;
    }
    var hidden = 0;
    for (final s in seats) {
      hidden += s.unknown;
    }
    return (marks: marks, hidden: hidden);
  }

  int get dealer => (kyokuNum - 1) % 4;
  String get roundLabel => kyokuLabel(roundWind, kyokuNum);

  /// 「東1局 0本場」。
  String get roundHonbaLabel => _roundHonba(roundWind, kyokuNum, honba);
  bool get canUndo => events.isNotEmpty;
  int get sticksOnTable => carriedSticks + acceptedRiichis;

  /// 終わった局の後に場に残る供託(和了なら和了者が受け取るので 0)
  int get _sticksAfterKyoku => result!.type == 'win' ? 0 : sticksOnTable;

  int get _kanCount =>
      seats.expand((s) => s.melds).where((m) => m.isKan).length;

  /// 席の現在表示点(成立リーチ分を引く)
  int displayScore(int seat) => scores[seat] - (seats[seat].riichi ? 1000 : 0);

  /// どこにあるか分かっている牌(ドラ表示牌を除く。鳴かれた牌は副露の側だけ)
  List<int> _knownTiles() => [
    for (final s in seats) ...[
      for (final r in s.river)
        if (!r.called) ?r.tile,
      ...meldTilesOf(s.melds),
      ...s.known,
    ],
    if (hasDrawn) ?drawnTile,
    for (final e in events) ...?e.uraTiles,
  ];

  /// 見えている枚数。赤は normalize して数える。
  int visibleCount(int kind) => [
    ..._knownTiles(),
    ...doraIndicators,
  ].where((t) => Tile.normalize(t) == kind).length;

  /// 赤5が場に出たか
  bool redSeen(int red) => _knownTiles().contains(red);

  /// 上限を超えた枚数。牌種は4枚、赤5は1枚、通常の5は3枚まで。
  /// ドラ表示牌の5は赤か通常かを記録していないので、牌種の4枚にだけ数える。
  static Map<String, int> _overLimit(List<int> tiles, List<int> indicators) {
    final kinds = <int, int>{};
    final fives = <int, int>{};
    for (final t in [...tiles, ...indicators]) {
      kinds.update(Tile.normalize(t), (n) => n + 1, ifAbsent: () => 1);
    }
    for (final t in tiles) {
      if (_isFive(Tile.normalize(t))) {
        fives.update(t, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    String name(int t) => Tile.displayName(t);
    return {
      for (final MapEntry(key: t, value: n) in kinds.entries)
        if (n > 4) '${name(t)}は4枚とも記録済みです。前の入力を確認してください': n - 4,
      for (final MapEntry(key: t, value: n) in fives.entries)
        if (Tile.isRed(t) && n > 1)
          '${name(t)}は1枚だけで、記録済みです。前の入力を確認してください': n - 1
        else if (!Tile.isRed(t) && n > 3)
          '通常の${name(t)}は3枚とも記録済みです(残りは赤5)。前の入力を確認してください': n - 3,
    };
  }

  /// [before] から [after] で新しく上限を超えた牌の説明。無ければ null。
  /// 以前の牌譜には超えたままの局があり得るので、増えた分だけを問題にする。
  static String? _newlyOver(Map<String, int> before, Map<String, int> after) {
    for (final MapEntry(key: text, value: n) in after.entries) {
      if (n > (before[text] ?? 0)) return text;
    }
    return null;
  }

  Map<String, int> _overLimitNow() => _overLimit(_knownTiles(), doraIndicators);

  /// [tile] をもう1枚記録できない理由。記録できるなら null(画面の表示用。
  /// 断るのは各操作)。[asIndicator] はドラ表示牌として足すとき。
  /// 手牌を写す画面では、[handOf] の席の手牌を [copied](写した牌と裏ドラ)に置き換えて数える。
  String? tileLimitProblem(
    int tile, {
    bool asIndicator = false,
    int? handOf,
    List<int> copied = const [],
  }) {
    final tiles = _knownTiles();
    if (handOf != null) seats[handOf].known.forEach(tiles.remove);
    tiles.addAll(copied);
    return _newlyOver(
      _overLimit(tiles, doraIndicators),
      asIndicator
          ? _overLimit(tiles, [...doraIndicators, tile])
          : _overLimit([...tiles, tile], doraIndicators),
    );
  }

  /// 手番の人が [kind] の4枚をそろえられないか(他の場所に見えている)
  bool kindSeenElsewhere(int kind) {
    final s = seats[currentSeat];
    final own = [
      ...s.known,
      if (hasDrawn) ?drawnTile,
      ...meldTilesOf(s.melds.where((m) => m.type == MeldType.pon)),
    ].where((t) => Tile.normalize(t) == kind).length;
    return visibleCount(kind) > own;
  }

  /// 赤5 [red] を [seat] が持っていることがあり得ないか(他の場所に見えている)。
  /// 自分の手牌に写してあるだけなら false。
  bool redSeenElsewhere(int seat, int red) =>
      !seats[seat].known.contains(red) && redSeen(red);

  /// 直前の打牌に鳴き・ロンが可能か(UIのボタン活性用)
  bool get canReactToLastDiscard => _lastDiscard() != null;

  /// 直前の打牌(席と牌)。鳴き・ロンの対象をUIが表示・列挙するために使う。
  /// 河のリストを席順に走査すると時系列にならないので、必ずこれを使うこと。
  ({int seat, int? tile})? get lastDiscardInfo {
    final last = _lastDiscard();
    return last == null ? null : (seat: last.$1, tile: last.$2.tile);
  }

  /// 搶槓ロンが可能か(直前が加槓)
  bool get canChankan => _ronSource()?.chankan ?? false;

  /// [tile] がいまのツモ牌そのものか(同じ牌を続けてタップ=ツモ切り)。
  /// 赤5と通常の5は別の牌なので、片方をツモってもう片方を切れば手出し。
  bool isDrawnTile(int? tile) =>
      tile != null && hasDrawn && !drawnUnknown && tile == drawnTile;

  // ---------------- 操作(検証して積む) ----------------

  void tapDora(int doraTile) {
    if (phase == 'ended') throw StateError('局が終わっている');
    // 表ドラは局頭の1枚+カンごとに1枚(最大5枚)。
    // 「槓ドラは槓子の開示が確認された時点で発生」— カンより先には増えない。
    if (doraTiles.length >= 1 + _kanCount) {
      throw StateError('表ドラはカンごとに1枚(先にカンを記録して)');
    }
    _push(RecEvent('dora', tile: doraTile));
  }

  void draw(int? tile) {
    if (phase != 'draw') throw StateError('ツモ待ちではない');
    _push(
      RecEvent('draw', seat: currentSeat, tile: tile, rinshan: rinshanPending),
    );
  }

  void discard(int? tile, {bool riichi = false, bool tsumogiri = false}) {
    if (phase != 'discard') throw StateError('打牌待ちではない');
    // Mリーグ「海底牌を摸した者はリーチを掛ける事はできない」
    // (対戦エンジンのリーチ候補条件と同じ: 山0=海底牌を摸した状態)
    final s = seats[currentSeat];
    if (riichi) {
      if (s.riichi) throw StateError('すでにリーチしている');
      if (wallRemaining == 0) throw StateError('海底牌ではリーチできない');
      if (!isMenzenWith(s.melds)) throw StateError('副露しているのでリーチできない');
    }
    if (tile != null && _kuikaeForbidden().contains(Tile.normalize(tile))) {
      throw StateError('喰い替えになる牌は切れない');
    }
    // ツモ切り指定はツモ牌そのもののときだけ有効(不明ツモのツモ切りも可)
    final effTsumogiri =
        tsumogiri && hasDrawn && (drawnUnknown || isDrawnTile(tile));
    // リーチ中はツモ切りのみ(手出しはあり得ない)
    if (s.riichi && !effTsumogiri) throw StateError('リーチ中はツモ切りのみ');
    if (riichi && !_canBeTenpaiAfter(effTsumogiri ? drawnTile : tile)) {
      throw StateError('聴牌にならない打牌ではリーチできない');
    }
    if (effTsumogiri && drawnUnknown && tile != null) {
      // 不明ツモの既知牌ツモ切り: ツモ牌=打牌なので、ツモイベントも同時確定
      resolveUnknown(events.lastIndexWhere((e) => e.type == 'draw'), tile);
    }
    _push(
      RecEvent(
        'discard',
        seat: currentSeat,
        tile: effTsumogiri && !drawnUnknown ? drawnTile : tile,
        riichi: riichi,
        tsumogiri: effTsumogiri,
      ),
    );
  }

  /// 直前の打牌に対するポン。[seat] は鳴いた人。
  void pon(int seat, {bool red = false}) {
    _requireCallable(seat);
    _push(RecEvent('pon', seat: seat, red: red));
  }

  /// 直前の打牌に対するチー(下家固定)。[handTiles] は手から出す2枚。
  void chi(List<int> handTiles) {
    final last = _lastDiscard();
    if (last == null) throw StateError('鳴ける打牌がない');
    final caller = (last.$1 + 1) % 4;
    _requireCallable(caller);
    _push(RecEvent('chi', seat: caller, tiles: List.of(handTiles)));
  }

  void daiminkan(int seat) {
    _requireCallable(seat);
    _push(RecEvent('daiminkan', seat: seat));
  }

  void ankan(int kind) {
    if (phase != 'discard') throw StateError('打牌待ちではない');
    if (!_ankanAllowed(Tile.normalize(kind))) {
      throw StateError('リーチ後の暗槓は、ツモった牌で待ちと面子構成が変わらないときだけ');
    }
    _push(RecEvent('ankan', seat: currentSeat, tile: kind));
  }

  /// 手番の人のカン。[kind] をポンしていれば加槓、そうでなければ暗槓。
  void selfKan(int kind) => _hasPon(kind) ? kakan(kind) : ankan(kind);

  bool _hasPon(int kind) => seats[currentSeat].melds.any(
    (m) =>
        m.type == MeldType.pon &&
        Tile.normalize(m.calledTile) == Tile.normalize(kind),
  );

  void kakan(int kind) {
    if (phase != 'discard') throw StateError('打牌待ちではない');
    if (!_hasPon(kind)) throw StateError('その牌のポンがない');
    _push(RecEvent('kakan', seat: currentSeat, tile: kind));
  }

  /// 配牌編集: [tiles] がいま手にあると確認できた(部分でも良い)。
  void editHand(int seat, List<int> tiles) {
    _push(RecEvent('hand', seat: seat, tiles: List.of(tiles)));
  }

  /// 手牌の写し: [tile] を1枚足す。同じ牌を続けて足すと、その枚数だけ手にあるとみなす
  /// ([editHand] は「この牌がある」の確認なので、1枚ずつ渡すと2枚目が増えない)。
  void addHandTile(int seat, int tile) {
    final s = seats[seat];
    if (s.unknown <= 0) throw StateError('手牌はすべて分かっている');
    editHand(seat, [...s.known.where((t) => t == tile), tile]);
  }

  /// ツモ和了。ツモ牌(和了牌)は確定済みであること(不明なら先に後埋め)。
  /// [hand13] は手の内(和了牌を除く)。null なら手牌欠損 → 手動点数
  /// ([childPay]/[dealerPay]。親の和了は childPay を全員払いとする)。
  void tsumoWin({
    List<int>? hand13,
    List<int> uraIndicators = const [],
    int? childPay,
    int? dealerPay,
  }) {
    if (phase != 'discard') throw StateError('打牌待ちではない');
    if (!hasDrawn || drawnUnknown) {
      throw StateError('ツモ牌(和了牌)を先に確定して');
    }
    if (hand13 == null && _paoMarked(currentSeat)) {
      throw StateError('責任払い(包)が確定している和了は手牌を写して自動計算で記録して');
    }
    if (hand13 == null) {
      _requireScoreTable(
        currentSeat,
        isTsumo: true,
        child: childPay,
        dealer: dealerPay,
      );
    }
    _requireUraCount(uraIndicators);
    _push(
      RecEvent(
        'tsumoWin',
        seat: currentSeat,
        tiles: hand13 == null ? null : List.of(hand13),
        uraTiles: List.of(uraIndicators),
        manualTsumoChild: childPay,
        manualTsumoDealer: dealerPay,
      ),
    );
  }

  /// ロン和了。和了牌は直前の打牌(搶槓は加槓牌)。
  /// Mリーグは「アガリ者は一局に1人」(頭ハネ)なのでダブロンは存在しない。
  /// [hand13] は手の内13枚(null=手牌欠損→ [manualPoints] で手動点数)。
  void ronWin({
    required int winner,
    List<int>? hand13,
    List<int> ura = const [],
    int? manualPoints,
  }) {
    final source = _ronSource();
    if (source?.tile == null) throw StateError('ロン牌が確定していない');
    if (winner == source!.from) throw StateError('自分の牌ではロンできない');
    // 搶槓では槓が成立しないので、その槓のドラは増えない
    if (source.chankan && doraTiles.length > _kanCount) {
      throw StateError('搶槓では新ドラは増えない(新ドラを取り消して)');
    }
    if (hand13 == null) {
      _requireScoreTable(winner, isTsumo: false, ron: manualPoints);
    }
    _requireUraCount(ura);
    if (hand13 != null && _isFuriten(winner, hand13, source.index)) {
      throw StateError('フリテンなのでロンできない(手牌か河の入力誤り?)');
    }
    if (hand13 == null && _paoMarked(winner)) {
      throw StateError('責任払い(包)が確定している和了は手牌を写して自動計算で記録して');
    }
    _push(
      RecEvent(
        'ronWin',
        seat: winner,
        target: source.from,
        tiles: hand13 == null ? null : List.of(hand13),
        uraTiles: List.of(ura),
        manualRon: manualPoints,
      ),
    );
  }

  /// 流局。[revealedHands] はテンパイ開示された手牌(逆算に使う)。
  void ryukyoku(
    List<int> tenpaiSeats, {
    Map<int, List<int>> revealedHands = const {},
  }) {
    // Mリーグに途中流局は無い
    if (phase != 'exhausted') throw StateError('流局は最後の打牌の後だけ');
    if ([for (var i = 0; i < 4; i++) i]
        .any((i) => seats[i].riichi && !tenpaiSeats.contains(i))) {
      throw StateError('リーチ者はノーテンにできない');
    }
    _push(
      RecEvent(
        'ryukyoku',
        tenpaiSeats: List.of(tenpaiSeats),
        revealedHands: {
          for (final e in revealedHands.entries) e.key: List.of(e.value),
        },
      ),
    );
  }

  void undo() {
    if (events.isEmpty) return;
    events.removeLast();
    _refold();
  }

  /// 「?」の後埋め: [eventIndex] の draw/discard の牌を確定する。
  /// ツモ切りはツモと打牌が同じ牌なので、対になるイベントも一緒に埋める。
  void resolveUnknown(int eventIndex, int tile) {
    final e = events[eventIndex];
    if (e.type != 'draw' && e.type != 'discard') {
      throw StateError('埋められるのはツモ・打牌のみ');
    }
    RecEvent? pair;
    if (e.type == 'discard' && e.tsumogiri) {
      for (var i = eventIndex - 1; i >= 0; i--) {
        if (events[i].type == 'draw') {
          if (events[i].seat == e.seat && events[i].tile == null) {
            pair = events[i];
          }
          break;
        }
      }
    } else if (e.type == 'draw' &&
        eventIndex + 1 < events.length &&
        events[eventIndex + 1].type == 'discard' &&
        events[eventIndex + 1].tsumogiri &&
        events[eventIndex + 1].tile == null) {
      pair = events[eventIndex + 1];
    }
    final old = e.tile;
    final oldPair = pair?.tile;
    final over = _overLimitNow();
    e.tile = tile;
    pair?.tile = tile;
    try {
      _refold();
      _requireTileLimit(over);
    } catch (_) {
      e.tile = old;
      pair?.tile = oldPair;
      _refold();
      rethrow;
    }
  }

  // ---------------- 局送り・保存 ----------------

  /// 局結果を確定して次局の状態へ進める(exportedKyokus に1局分を追加)
  void nextKyoku() {
    final r = result;
    if (r == null) throw StateError('局が終わっていない');
    if (isGameOver) {
      throw StateError('南4局で親が流れたら半荘終了(西入は無い)');
    }
    archives.add(
      RecKyokuArchive(
        roundWind: roundWind,
        kyokuNum: kyokuNum,
        honba: honba,
        carriedSticks: carriedSticks,
        startScores: List.of(scores),
        events: List.of(events),
      ),
    );
    exportedKyokus.add(_exportKyoku());
    scores = r.endScores;
    carriedSticks = _sticksAfterKyoku;
    final next = nextKyokuOf(
      (roundWind: roundWind, kyokuNum: kyokuNum, honba: honba),
      isWin: r.type == 'win',
      dealerContinues: r.dealerContinues,
    );
    roundWind = next.roundWind;
    kyokuNum = next.kyokuNum;
    honba = next.honba;
    _reset();
  }

  /// 終わった局で半荘が終わったか。親の連荘(和了・聴牌)は規定により強制なので、
  /// 南4局で親が流れたときだけ終わる(アガリやめ・テンパイやめ・西入は無い)。
  bool get isGameOver => isAllLastEnd && !result!.dealerContinues;

  /// いま終わった局で半荘が終わりうるか(南4局以降)
  bool get isAllLastEnd => result != null && isFinalKyoku(roundWind, kyokuNum);

  /// 保存用JSON(MyPaifuStore と同じ形)。[settle] で順位・ポイント確定。
  /// 進行中の局が終わっていれば含める(nextKyoku 前でも保存できる)。
  Map<String, dynamic> buildGameJson({required bool settle}) {
    final kyokus = List<Map<String, dynamic>>.of(exportedKyokus);
    var lastScores = scores;
    if (result != null) {
      kyokus.add(_exportKyoku());
      lastScores = result!.endScores;
    }
    final game = <String, dynamic>{
      'names': names,
      'kyokus': kyokus,
      'finished': settle,
      // 生イベント列(遡り編集の元データ)。保存後の編集・記録再開(将来)の布石。
      // ビューア(MyPaifuSource)は未知キーとして無視する。
      'rec_kyokus': [
        for (final a in archives) a.toJson(),
        if (result != null)
          RecKyokuArchive(
            roundWind: roundWind,
            kyokuNum: kyokuNum,
            honba: honba,
            carriedSticks: carriedSticks,
            startScores: List.of(scores),
            events: events,
          ).toJson(),
      ],
    };
    if (settle) {
      // 局の途中で終える場合、その局は保存されないので、成立リーチ棒
      // (acceptedRiichis)は無かったことにする(carriedSticksだけが場の供託)。
      final pot = result != null ? _sticksAfterKyoku : carriedSticks;
      game['results'] = gameResultsJson(
        settleGame(scores: lastScores, pot: pot),
      );
    }
    return game;
  }

  // ---------------- 内部: 畳み込み ----------------

  void _push(RecEvent e, {bool checkLimit = true}) {
    final over = checkLimit ? _overLimitNow() : null;
    events.add(e);
    try {
      _apply(e, events.length - 1);
      if (over != null) _requireTileLimit(over);
    } catch (_) {
      events.removeLast();
      _refold();
      rethrow;
    }
  }

  /// 操作の前([before])より、上限を超えた牌が増えていないこと
  void _requireTileLimit(Map<String, int> before) {
    final problem = _newlyOver(before, _overLimitNow());
    if (problem != null) throw StateError(problem);
  }

  void _reset() {
    events.clear();
    seats = List.generate(4, (_) => RecSeat());
    doraIndicators.clear();
    doraTiles.clear();
    wallRemaining = 70;
    currentSeat = dealer;
    phase = 'dora';
    hasDrawn = false;
    drawnTile = null;
    drawnUnknown = false;
    rinshanPending = false;
    acceptedRiichis = 0;
    anyCall = false;
    result = null;
  }

  void _refold() {
    final saved = List.of(events);
    _reset();
    for (var i = 0; i < saved.length; i++) {
      events.add(saved[i]);
      _apply(saved[i], i);
    }
  }

  void _apply(RecEvent e, int index) {
    switch (e.type) {
      case 'dora':
        doraTiles.add(e.tile!);
        doraIndicators.add(Tile.indicatorFromDora(e.tile!));
        if (phase == 'dora') phase = 'draw';
      case 'draw':
        if (phase != 'draw') throw StateError('ツモ待ちではない');
        if (wallRemaining <= 0 && !e.rinshan) throw StateError('山が無い');
        hasDrawn = true;
        drawnTile = e.tile;
        drawnUnknown = e.tile == null;
        if (!e.rinshan) wallRemaining--;
        currentSeat = e.seat;
        phase = 'discard';
      case 'discard':
        _applyDiscard(e, index);
      case 'pon' || 'daiminkan':
        _applyPonKan(e, index);
      case 'chi':
        _applyChi(e, index);
      case 'ankan':
        _applyAnkan(e, index);
      case 'kakan':
        _applyKakan(e, index);
      case 'hand':
        _resolveInto(seats[e.seat], e.tiles!);
      case 'tsumoWin':
        _applyTsumoWin(e);
      case 'ronWin':
        _applyRonWin(e);
      case 'ryukyoku':
        _applyRyukyoku(e);
    }
  }

  void _applyDiscard(RecEvent e, int index) {
    final s = seats[e.seat];
    if (e.tsumogiri) {
      // ツモ牌がそのまま出る(手は不変)
    } else {
      _removeFromHand(s, e.tile);
      _mergeDrawn(s);
    }
    hasDrawn = false;
    drawnTile = null;
    drawnUnknown = false;
    rinshanPending = false;
    if (e.riichi) {
      s.riichi = true;
      s.doubleRiichi = s.river.isEmpty && !anyCall;
      s.riichiEventIndex = index;
      acceptedRiichis++; // 宣言牌ロンなら _applyRonWin で倒す
    }
    s.river.add(RecRiverTile(e.tile, e.riichi, e.tsumogiri, index));
    currentSeat = (e.seat + 1) % 4;
    phase = wallRemaining > 0 ? 'draw' : 'exhausted';
  }

  void _applyPonKan(RecEvent e, int index) {
    final last = _takeLastDiscard(index);
    if (last.tile == null) throw StateError('不明打牌は鳴けない(先に後埋めして)');
    final called = last.tile!;
    final kind = Tile.normalize(called);
    final s = seats[e.seat];
    final List<int> expose;
    if (e.type == 'pon') {
      final exposeRed = e.red && !Tile.isRed(called) && _isFive(kind);
      expose = [exposeRed ? Tile.redOf(kind) : kind, kind];
    } else {
      // 大明槓: 残り3枚すべて(5なら赤も必ず含む)
      _requireKanAllowed();
      expose = [kind, kind, kind];
      if (_isFive(kind) && !Tile.isRed(called)) expose[0] = Tile.redOf(kind);
    }
    for (final t in expose) {
      _removeFromHand(s, t);
    }
    final taken = [...expose, called]..sort(Tile.compare);
    s.melds.add(
      Meld(
        type: e.type == 'pon' ? MeldType.pon : MeldType.minkan,
        tiles: taken,
        fromSeat: last.from,
        calledTile: called,
      ),
    );
    s.meldEventIdx.add(index);
    _checkPao(s, last.from, kind);
    anyCall = true;
    currentSeat = e.seat;
    if (e.type == 'pon') {
      phase = 'discard'; // 鳴き後はツモなしで打牌
      hasDrawn = false;
    } else {
      wallRemaining--; // 王牌補充
      phase = 'draw';
      rinshanPending = true;
    }
  }

  void _applyChi(RecEvent e, int index) {
    final last = _takeLastDiscard(index);
    if (last.tile == null) throw StateError('不明打牌は鳴けない(先に後埋めして)');
    final s = seats[e.seat];
    final run = [last.tile!, ...e.tiles!]..sort(Tile.compare);
    // 順子の検証(同色の連続3枚でなければ不正)
    final norm = run.map(Tile.normalize).toList();
    if (run.length != 3 ||
        Tile.isHonor(norm[0]) ||
        Tile.suit(norm[0]) != Tile.suit(norm[2]) ||
        norm[1] != norm[0] + 1 ||
        norm[2] != norm[0] + 2) {
      throw StateError('チーの形になっていない');
    }
    for (final t in e.tiles!) {
      _removeFromHand(s, t);
    }
    s.melds.add(
      Meld(
        type: MeldType.chi,
        tiles: run,
        fromSeat: last.from,
        calledTile: last.tile!,
      ),
    );
    s.meldEventIdx.add(index);
    anyCall = true;
    currentSeat = e.seat;
    phase = 'discard';
    hasDrawn = false;
  }

  void _applyAnkan(RecEvent e, int index) {
    _requireKanAllowed();
    if (!hasDrawn) throw StateError('カンは自分のツモ番のみ(鳴き直後は不可)');
    final s = seats[e.seat];
    final kind = Tile.normalize(e.tile!);
    var need = 4;
    final tiles = <int>[];
    // ツモ牌が同種ならそれを1枚に充てる(不明ツモも1枚に充てる)。
    // 別種のツモ牌は手に戻してから4枚取る(戻さないと1枚消えてしまう)。
    if (!drawnUnknown && Tile.normalize(drawnTile!) == kind) {
      tiles.add(drawnTile!);
      need--;
    } else if (drawnUnknown) {
      tiles.add(kind);
      need--;
    } else {
      _mergeDrawn(s);
    }
    hasDrawn = false;
    drawnTile = null;
    drawnUnknown = false;
    final withRed = _isFive(kind) && !tiles.any(Tile.isRed);
    for (var i = 0; i < need; i++) {
      final t = withRed && i == 0 ? Tile.redOf(kind) : kind;
      _removeFromHand(s, t);
      tiles.add(t);
    }
    tiles.sort(Tile.compare);
    s.melds.add(
      Meld(
        type: MeldType.ankan,
        tiles: tiles,
        fromSeat: -1,
        calledTile: tiles[0],
      ),
    );
    s.meldEventIdx.add(index);
    anyCall = true;
    wallRemaining--;
    phase = 'draw';
    rinshanPending = true;
  }

  void _applyKakan(RecEvent e, int index) {
    _requireKanAllowed();
    if (!hasDrawn) throw StateError('カンは自分のツモ番のみ(鳴き直後は不可)');
    final s = seats[e.seat];
    final kind = Tile.normalize(e.tile!);
    final i = s.melds.indexWhere(
      (m) => m.type == MeldType.pon && Tile.normalize(m.calledTile) == kind,
    );
    if (i < 0) throw StateError('その牌のポンがない');
    final pon = s.melds[i];
    // 加える1枚: 赤は各色1枚なので、5はポンに赤が無ければ残りは必ず赤
    // (入力牌の赤/通常には従わない — 従うと「赤なし5が4枚」があり得てしまう)
    final added = _isFive(kind) && !pon.tiles.any(Tile.isRed)
        ? Tile.redOf(kind)
        : kind;
    if (!drawnUnknown && Tile.normalize(drawnTile!) == kind) {
      // ツモ牌を充てる(手は減らない)
    } else if (drawnUnknown) {
      // 不明ツモを加槓牌に充てる(未知スロットは消費しない)
    } else {
      _removeFromHand(s, added);
      _mergeDrawn(s);
    }
    hasDrawn = false;
    drawnTile = null;
    drawnUnknown = false;
    s.melds[i] = Meld(
      type: MeldType.kakan,
      tiles: [...pon.tiles, added],
      fromSeat: pon.fromSeat,
      calledTile: pon.calledTile,
    );
    s.kakanAt[index] = i;
    anyCall = true;
    wallRemaining--;
    phase = 'draw';
    rinshanPending = true;
  }

  void _applyTsumoWin(RecEvent e) {
    final s = seats[e.seat];
    final winTile = drawnTile!;
    final isDealerWin = e.seat == dealer;
    if (e.tiles != null) {
      _resolveInto(s, e.tiles!);
      final score = _evaluate(e, e.tiles!, winTile, isTsumo: true);
      // 供託・本場・責任払い込みの点数移動(payout.dart、対戦エンジンと共有)
      final (paoSeat, paoCount) = _paoFor(e.seat, score);
      final payout = winPayout(
        score: score,
        seat: e.seat,
        dealer: dealer,
        honba: honba,
        riichiSticks: sticksOnTable,
        paoSeat: paoSeat,
        paoCount: paoCount,
      );
      _finishWin([
        RecWinInfo(e.seat, -1, score, payout.label, payout.declared),
      ], payout.changes);
      return;
    }
    // 手動点数: childPay/dealerPay + 本場100点ずつ + 供託
    final changes = List<int>.filled(4, 0);
    final child = e.manualTsumoChild ?? 0;
    final dealerPay = isDealerWin ? child : (e.manualTsumoDealer ?? child);
    var total = 0;
    for (var i = 0; i < 4; i++) {
      if (i == e.seat) continue;
      final pay =
          ((isDealerWin || i != dealer) ? child : dealerPay) + honba * 100;
      changes[i] -= pay;
      total += pay;
    }
    changes[e.seat] = total + sticksOnTable * 1000;
    _finishWin([
      // 申告点表示は自動計算(calcPayment.declared)に合わせて本場込み
      RecWinInfo(e.seat, -1, null, '手動入力', total),
    ], changes);
  }

  void _applyRonWin(RecEvent e) {
    // Mリーグ「アガリ者は一局に1人」(頭ハネ)— 2人目のロンは受け付けない
    if (phase == 'ended') throw StateError('アガリ者は1人(頭ハネ)');
    final source = _ronSource(before: events.length - 1);
    final winTile = source?.tile;
    if (source == null || winTile == null) throw StateError('ロン牌が不明');
    // リーチ宣言牌へのロンならそのリーチは不成立(供託にならない)
    if (!source.chankan) {
      final t = seats[e.target];
      if (t.riichi &&
          t.river.isNotEmpty &&
          t.river.last.riichi &&
          !t.river.last.called) {
        t.riichi = false;
        acceptedRiichis--;
      }
    }
    final s = seats[e.seat];
    if (e.tiles != null) {
      _resolveInto(s, e.tiles!);
      final score = _evaluate(e, e.tiles!, winTile, isTsumo: false);
      // 供託・本場・責任払いの折半込み(payout.dart、対戦側と共有)
      final (paoSeat, paoCount) = _paoFor(e.seat, score);
      final payout = winPayout(
        score: score,
        seat: e.seat,
        dealer: dealer,
        fromSeat: e.target,
        honba: honba,
        riichiSticks: sticksOnTable,
        paoSeat: paoSeat,
        paoCount: paoCount,
      );
      _finishWin([
        RecWinInfo(e.seat, e.target, score, payout.label, payout.declared),
      ], payout.changes);
      return;
    }
    final declared = e.manualRon ?? 0;
    final changes = List<int>.filled(4, 0);
    changes[e.seat] = declared + honba * 300 + sticksOnTable * 1000;
    changes[e.target] = -(declared + honba * 300);
    _finishWin([
      // 申告点表示は自動計算(calcPayment.declared)に合わせて本場込み
      RecWinInfo(e.seat, e.target, null, '手動入力', declared + honba * 300),
    ], changes);
  }

  void _finishWin(List<RecWinInfo> wins, List<int> changes) {
    final endScores = [
      for (var i = 0; i < 4; i++) displayScore(i) + changes[i],
    ];
    result = RecKyokuResult(
      type: 'win',
      wins: wins,
      scoreChanges: changes,
      endScores: endScores,
      dealerContinues: dealerContinuesAfter(
        dealer: dealer,
        winners: [for (final w in wins) w.seat],
      ),
    );
    phase = 'ended';
  }

  void _applyRyukyoku(RecEvent e) {
    for (final entry in (e.revealedHands ?? const <int, List<int>>{}).entries) {
      _resolveInto(seats[entry.key], entry.value);
    }
    final tenpai = e.tenpaiSeats ?? const <int>[];
    final changes = ryukyokuChanges(tenpai); // ノーテン罰符(対戦側と共有)
    final endScores = [
      for (var i = 0; i < 4; i++) displayScore(i) + changes[i],
    ];
    result = RecKyokuResult(
      type: 'ryukyoku',
      tenpaiSeats: List.of(tenpai)..sort(),
      scoreChanges: changes,
      endScores: endScores,
      dealerContinues: dealerContinuesAfter(
        dealer: dealer,
        tenpaiSeats: tenpai,
      ),
    );
    phase = 'ended';
  }

  WinScore _evaluate(
    RecEvent e,
    List<int> hand13,
    int winTile, {
    required bool isTsumo,
  }) {
    final s = seats[e.seat];
    // 海底・河底・嶺上・搶槓・天和・地和・自風の判定は buildWinContext に
    // 一元化(対戦エンジンと共有)
    final score = evaluateWin(
      buildWinContext(
        concealed: [...hand13, winTile],
        melds: s.melds,
        winTile: winTile,
        isTsumo: isTsumo,
        isRiichi: s.riichi,
        isDoubleRiichi: s.riichi && s.doubleRiichi,
        isIppatsu: s.riichi && _isIppatsu(e.seat, s.riichiEventIndex),
        wallEmpty: wallRemaining == 0,
        isRinshan: rinshanPending,
        isChankan: rinshanPending,
        firstTurn: s.river.isEmpty && !anyCall,
        seat: e.seat,
        dealer: dealer,
        roundWind: roundWind,
        doraIndicators: doraIndicators,
        uraIndicators: s.riichi ? e.uraTiles ?? const [] : const [],
      ),
    );
    if (score == null) {
      throw StateError('和了形になっていない(役なし・牌の入力誤り?)');
    }
    return score;
  }

  /// 包が確定している席か(3副露の三元牌などは和了役が確定するため、
  /// 手動点数では責任払いを表現できない → 手牌入力を必須にする)
  bool _paoMarked(int seat) {
    final s = seats[seat];
    return s.paoDaisangen >= 0 || s.paoDaisuushi >= 0 || s.paoSuukantsu >= 0;
  }

  /// 責任払いのマーク(payout.dart の共有判定を席状態へ反映)
  void _checkPao(RecSeat s, int discarder, int calledKind) {
    final marks = paoMarks(s.melds, calledKind);
    if (marks.daisangen) s.paoDaisangen = discarder;
    if (marks.daisuushi) s.paoDaisuushi = discarder;
    if (marks.suukantsu) s.paoSuukantsu = discarder;
  }

  /// 和了者の役に包対象役満があれば (包の席, 役満数)。無ければ (-1, 0)。
  (int, int) _paoFor(int seat, WinScore score) {
    final s = seats[seat];
    return paoFor(
      score,
      paoDaisangen: s.paoDaisangen,
      paoDaisuushi: s.paoDaisuushi,
      paoSuukantsu: s.paoSuukantsu,
    );
  }

  /// 一発: リーチ宣言打牌の後、和了までに鳴きが無く、和了者の打牌も無い。
  /// 搶槓された加槓は成立していないので、鳴きに数えない。
  bool _isIppatsu(int seat, int riichiIdx) {
    if (riichiIdx < 0) return false;
    final source = _ronSource(before: events.length - 1);
    final chankanAt = source != null && source.chankan ? source.index : -1;
    for (var i = riichiIdx + 1; i < events.length; i++) {
      if (i == chankanAt) continue;
      final e = events[i];
      switch (e.type) {
        case 'pon' || 'chi' || 'daiminkan' || 'ankan' || 'kakan':
          return false;
        case 'discard':
          if (e.seat == seat) return false;
      }
    }
    return true;
  }

  // ---------------- 内部: 手牌モデル ----------------

  /// 手から [tile] を取り除く。既知に無ければ未知スロットを消費して
  /// resolved(配牌割り付け)へ積む。[tile] が null(不明打牌)なら未知を1消費。
  void _removeFromHand(RecSeat s, int? tile) {
    if (tile == null) {
      if (s.unknown <= 0) throw StateError('手牌が全て既知なので不明打牌はできない');
      s.unknown--;
      return;
    }
    if (s.known.remove(tile)) return;
    if (s.unknown > 0) {
      s.unknown--;
      s.resolved.add(tile);
      return;
    }
    // 未知が残っていなければ、赤/通常の取り違えは同種でゆるく受ける
    if (Tile.takeFrom(s.known, tile) == null) throw StateError('手に無い牌は切れない');
  }

  void _mergeDrawn(RecSeat s) {
    if (!hasDrawn) return;
    if (drawnUnknown) {
      s.unknown++;
    } else if (drawnTile != null) {
      s.known.add(drawnTile!);
      s.known.sort(Tile.compare);
    }
  }

  /// [tiles] がいま手にあると確認できた: 既知に無い分を未知から確定する
  void _resolveInto(RecSeat s, List<int> tiles) {
    final pool = List.of(s.known);
    final rest = [
      for (final t in tiles)
        if (!pool.remove(t)) t,
    ];
    // 未知の枚数に収まらない分だけ、赤/通常の取り違えとみなして同種と対応させる
    var over = rest.length - s.unknown;
    for (final t in rest) {
      if (over > 0 && Tile.takeFrom(pool, t) != null) {
        over--;
        continue;
      }
      if (s.unknown <= 0) continue; // 入力過多はゆるく無視
      s.unknown--;
      s.known.add(t);
      s.resolved.add(t);
    }
    s.known.sort(Tile.compare);
  }

  static bool _isFive(int kind) =>
      !Tile.isHonor(kind) && Tile.number(kind) == 5;

  /// カンの前提(payout.dart の kanAllowed、対戦エンジンと同条件)
  void _requireKanAllowed() {
    if (!kanAllowed(kanCount: _kanCount, wallRemaining: wallRemaining)) {
      throw StateError('カンは4回まで・山が無いときは不可');
    }
  }

  // ---------------- 内部: 鳴き・ロンの対象 ----------------

  void _requireCallable(int seat) {
    final last = _lastDiscard();
    if (last == null) throw StateError('鳴ける打牌がない(次のツモ入力済みなら取消して)');
    if (last.$1 == seat) throw StateError('自分の打牌は鳴けない');
    if (wallRemaining == 0) throw StateError('河底牌は鳴けない');
    if (seats[seat].riichi) throw StateError('リーチ後は鳴けない');
  }

  /// 鳴いた直後に切れない牌種(喰い替え)。ツモ番の打牌なら空。
  List<int> _kuikaeForbidden() {
    final melds = seats[currentSeat].melds;
    if (hasDrawn || melds.isEmpty) return const [];
    final m = melds.last;
    final called = Tile.normalize(m.calledTile);
    return m.isRun
        ? chiKuikaeForbidden(m.tiles.map(Tile.normalize).toList(), called)
        : ponKuikaeForbidden(called);
  }

  /// 手番の人が [tile] を切って聴牌になり得るか。手牌に不明があれば true。
  bool _canBeTenpaiAfter(int? tile) {
    final s = seats[currentSeat];
    if (tile == null || drawnUnknown || s.unknown > 0) return true;
    final hand = [...s.known, ?drawnTile];
    if (Tile.takeFrom(hand, tile) == null) return true;
    return _waitsOf(s, hand).isNotEmpty;
  }

  List<int> _waitsOf(RecSeat s, List<int> hand) => calcLiveWaits(
    toCounts(hand),
    toCounts(meldTilesOf(s.melds)),
    meldCount: s.melds.length,
  );

  /// リーチ者の暗槓の条件。不明な牌があって決められない条件は問わない。
  bool _ankanAllowed(int kind) {
    final s = seats[currentSeat];
    if (!s.riichi || drawnUnknown || drawnTile == null) return true;
    final drawnKind = Tile.normalize(drawnTile!);
    if (kind != drawnKind) return false;
    final counts = toCounts([...s.known, drawnTile!]);
    if (s.unknown > 0 || counts[kind] != 4) return true;
    return riichiAnkanAllowed(
      counts: counts,
      meldCounts: toCounts(meldTilesOf(s.melds)),
      meldCount: s.melds.length,
      kind: kind,
      drawnKind: drawnKind,
      waits: _waitsOf(s, s.known),
    );
  }

  /// [hand13] で待っている [seat] がフリテンか。[ronIndex] はロン牌のイベント位置。
  /// 見逃しは、リーチ者なら宣言から、それ以外は自分の最後の打牌から数える。
  bool _isFuriten(int seat, List<int> hand13, int ronIndex) {
    final s = seats[seat];
    final waits = _waitsOf(s, hand13);
    if (isDiscardFuriten(waits, [for (final r in s.river) ?r.tile])) {
      return true;
    }
    final from = s.riichi
        ? s.riichiEventIndex
        : events.lastIndexWhere((e) => e.type == 'discard' && e.seat == seat);
    return events
        .sublist(from + 1, ronIndex)
        .any(
          (e) =>
              (e.type == 'discard' || e.type == 'kakan') &&
              e.seat != seat &&
              e.tile != null &&
              waits.contains(Tile.normalize(e.tile!)),
        );
  }

  /// 裏ドラ表示牌は、表ドラ表示牌と同じ枚数まで。
  /// 裏ドラ表示牌の上限(表ドラと同じ枚数)
  int get uraLimit => doraTiles.length;

  /// 手動入力の点数(本場・供託を除く)が点数表にあること
  void _requireScoreTable(
    int winner, {
    required bool isTsumo,
    int? ron,
    int? child,
    int? dealer,
  }) {
    if (!isScoreTablePayment(
      isDealer: winner == this.dealer,
      isTsumo: isTsumo,
      ron: ron,
      child: child,
      dealer: dealer,
    )) {
      throw StateError('点数表に無い点数(本場・供託を除いて入力して)');
    }
  }

  void _requireUraCount(List<int> ura) {
    if (ura.length > uraLimit) {
      throw StateError('裏ドラは表ドラと同じ枚数まで(カンの新ドラを先に入力して)');
    }
  }

  /// 直前の打牌 (seat, riverTile)。次のツモが入力済みなら null。
  (int, RecRiverTile)? _lastDiscard() => _lastDiscardBefore(events.length);

  /// [before] より前のイベントだけを見た直前の打牌(畳み込み中は
  /// 適用中のイベント自身が末尾に積まれているため、それを除いて探す)。
  (int, RecRiverTile)? _lastDiscardBefore(int before) {
    if (hasDrawn || phase == 'ended' || phase == 'dora') return null;
    for (var i = before - 1; i >= 0; i--) {
      final e = events[i];
      if (e.type == 'hand' || e.type == 'dora') continue;
      if (e.type == 'discard') {
        final r = seats[e.seat].river.last;
        if (r.called) return null;
        return (e.seat, r);
      }
      return null;
    }
    return null;
  }

  ({int from, int? tile}) _takeLastDiscard(int index) {
    final last = _lastDiscardBefore(index);
    if (last == null) throw StateError('鳴ける打牌がない');
    last.$2.called = true;
    return (from: last.$1, tile: last.$2.tile);
  }

  /// ロンの対象になる牌(直前の打牌か、搶槓なら加槓した牌)と出した席。
  /// [before] を渡すと、そのイベントより前だけを見る(ロン自身を適用・出力するとき)。
  /// 渡さなければ「いまロンできるか」なので、次のツモの後・局の終了後は null。
  ({int from, int? tile, int index, bool chankan})? _ronSource({int? before}) {
    if (before == null && (hasDrawn || phase == 'ended')) return null;
    for (var i = (before ?? events.length) - 1; i >= 0; i--) {
      final e = events[i];
      if (e.type == 'hand' || e.type == 'dora') continue;
      if (e.type == 'discard') {
        return (from: e.seat, tile: e.tile, index: i, chankan: false);
      }
      if (e.type == 'kakan') {
        final s = seats[e.seat];
        final tile = s.melds[s.kakanAt[i]!].addedTile;
        return (from: e.seat, tile: tile, index: i, chankan: true);
      }
      return null;
    }
    return null;
  }

  // ---------------- 内部: DB互換エクスポート ----------------

  Map<String, dynamic> _exportKyoku() {
    final r = result!;
    // 配牌割り付け: resolved を先頭から配牌へ(あふれは不明ツモの中身へ)
    final haipai = <int, List<int>>{};
    final drawFill = <int, List<int>>{}; // 席ごとの不明ツモへ割り当てる牌
    for (var i = 0; i < 4; i++) {
      final resolved = seats[i].resolved;
      haipai[i] = resolved.take(13).toList()..sort(Tile.compare);
      drawFill[i] = resolved.skip(13).toList();
    }

    var order = 0;
    final out = <Map<String, dynamic>>[];
    void emit(Map<String, dynamic> ev) {
      out.add({...ev, 'event_order': order++});
    }

    // 局頭: 表ドラ → 配牌(親から反時計回り)
    if (doraIndicators.isNotEmpty) {
      emit(doraIndicatorEvent(doraIndicators[0]));
    }
    for (var i = 0; i < 4; i++) {
      final seat = (dealer + i) % 4;
      if (haipai[seat]!.isEmpty) continue; // 全欠損は本家の欠損局と同じ扱い
      emit({
        'type': 'haipai',
        'player_id': seat,
        'hand': tilesToDbString(haipai[seat]!),
      });
    }

    var doraSeen = 0;
    for (var idx = 0; idx < events.length; idx++) {
      final e = events[idx];
      switch (e.type) {
        case 'dora':
          doraSeen++;
          if (doraSeen == 1) break; // 最初の表ドラは局頭で出力済み
          emit(doraIndicatorEvent(doraIndicators[doraSeen - 1]));
        case 'draw':
          var t = e.tile;
          if (t == null && drawFill[e.seat]!.isNotEmpty) {
            t = drawFill[e.seat]!.removeAt(0); // 逆算で埋まった不明ツモ
          }
          if (t == null) break; // 埋まらない不明ツモはイベント欠落として省く
          emit({
            'type': 'draw',
            'actor_player_id': e.seat,
            'tile': Tile.dbNotation(t),
            'is_rinshan': e.rinshan,
          });
        case 'discard':
          if (e.riichi) {
            emit({
              'type': 'reach',
              'actor_player_id': e.seat,
              'is_accepted': seats[e.seat].riichi, // 宣言牌ロンなら false
            });
          }
          if (e.tile == null) break; // 不明打牌はイベント欠落
          emit({
            'type': 'discard',
            'actor_player_id': e.seat,
            'tile': Tile.dbNotation(e.tile!),
            'is_reach_declaration': e.riichi,
            'is_tsumogiri': e.tsumogiri,
          });
        case 'pon' || 'daiminkan':
          final m = _meldOfEvent(e.seat, idx);
          emit({
            'type': e.type,
            'actor_player_id': e.seat,
            'target_player_id': m.fromSeat,
            'tile': Tile.dbNotation(m.calledTile),
            'block': callBlock(
              tiles: e.type == 'pon' && m.type == MeldType.kakan
                  ? m
                        .ponTiles // 後に加槓されたポン
                  : m.tiles,
              calledTile: m.calledTile,
              relative: relativeSeatOf(m.fromSeat, e.seat),
            ),
          });
        case 'chi':
          final m = _meldOfEvent(e.seat, idx);
          emit({
            'type': 'chi',
            'actor_player_id': e.seat,
            'target_player_id': m.fromSeat,
            'tile': Tile.dbNotation(m.calledTile),
            'block': chiBlock(tiles: m.tiles, calledTile: m.calledTile),
          });
        case 'ankan':
          final m = _meldOfEvent(e.seat, idx);
          emit({
            'type': 'ankan',
            'actor_player_id': e.seat,
            'block': ankanBlock(m.tiles),
          });
        case 'kakan':
          final m = seats[e.seat].melds[seats[e.seat].kakanAt[idx]!];
          emit({
            'type': 'shominkan',
            'actor_player_id': e.seat,
            'tile': Tile.dbNotation(m.addedTile),
            'block': shominkanBlock(meld: m, actorSeat: e.seat),
          });
        case 'tsumoWin' || 'ronWin':
          if (seats[e.seat].riichi) {
            for (final u in e.uraTiles ?? const <int>[]) {
              emit(doraIndicatorEvent(u, ura: true));
            }
          }
          final win = r.wins.firstWhere((w) => w.seat == e.seat);
          final isTsumo = e.type == 'tsumoWin';
          emit(
            agariEvent(
              seat: e.seat,
              fromSeat: isTsumo ? null : e.target,
              winTile: isTsumo
                  ? _drawnTileBefore(idx)
                  : _ronSource(before: idx)!.tile!,
              points: r.scoreChanges[e.seat], // 供託本場込みの総取得点
              score: win.score,
              label: win.label,
              declared: win.declared,
            ),
          );
        case 'ryukyoku':
          emit(
            ryukyokuEvent(
              tenpaiSeats: r.tenpaiSeats,
              scoreChanges: r.scoreChanges,
            ),
          );
        case 'hand':
          break;
      }
    }

    return {
      'round': roundNotation(roundWind, kyokuNum),
      'honba_count': honba,
      'reach_stick_count': carriedSticks,
      'parent_player_id': dealer,
      'start_scores': List.of(scores),
      'end_scores': List.of(r.endScores),
      'events': out,
    };
  }

  /// [idx] のイベントで作られた副露(加槓で上書きされていてもその位置の面子)
  Meld _meldOfEvent(int seat, int idx) =>
      seats[seat].melds[seats[seat].meldEventIdx.indexOf(idx)];

  /// [idx] の tsumoWin の和了牌 = 直前の draw の牌(確定済み前提)
  int _drawnTileBefore(int idx) {
    for (var i = idx - 1; i >= 0; i--) {
      if (events[i].type == 'draw') return events[i].tile!;
    }
    throw StateError('ツモ牌が見つからない');
  }
}

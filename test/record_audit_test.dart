import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/meld.dart';
import 'package:mahjong_taku/engine/tile.dart';
import 'package:mahjong_taku/record/record_engine.dart';

import 'helpers.dart' show recordToExhaustion, t, tiles;

/// 記録エンジンが、対戦エンジンなら起こり得ない操作を受け付けないこと、
/// 同じ状況で対戦エンジンと同じ役・牌譜になることを確かめる。
RecordEngine _start([String dora = '1z']) =>
    RecordEngine(names: const ['A', 'B', 'C', 'D'])..tapDora(t(dora));

/// 現在の手番が [tile] をツモ切りする
void _tsumogiri(RecordEngine e, String tile, {bool riichi = false}) {
  e.draw(t(tile));
  e.discard(t(tile), tsumogiri: true, riichi: riichi);
}

List<String> _yaku(RecordEngine e) =>
    e.result!.wins.single.score!.yaku.map((y) => y.name).toList();

List<Map> _events(RecordEngine e) =>
    (e.exportKyokuJson()['events'] as List).cast<Map>();

String _haipai(RecordEngine e, int seat) =>
    _events(e).firstWhere(
          (ev) => ev['type'] == 'haipai' && ev['player_id'] == seat,
        )['hand']
        as String;

void main() {
  group('リーチ', () {
    test('副露していたらリーチできない(暗槓だけなら可)', () {
      final e = _start();
      e.draw(t('9m'));
      e.discard(t('3p'));
      e.pon(1);
      e.discard(t('1z'));
      for (var i = 0; i < 3; i++) {
        _tsumogiri(e, '9s');
      }
      e.draw(t('9p'));
      expect(
        () => e.discard(t('9p'), riichi: true, tsumogiri: true),
        throwsStateError,
      );

      final f = _start();
      f.draw(t('9m'));
      f.ankan(t('2z'));
      f.draw(t('9p'));
      f.discard(t('9p'), riichi: true, tsumogiri: true);
      expect(f.seats[0].riichi, isTrue);
    });

    test('2度目のリーチはできない', () {
      final e = _start();
      _tsumogiri(e, '9p', riichi: true);
      for (var i = 0; i < 3; i++) {
        _tsumogiri(e, '9s');
      }
      e.draw(t('1m'));
      expect(
        () => e.discard(t('1m'), riichi: true, tsumogiri: true),
        throwsStateError,
      );
    });

    test('手牌が全部分かっていて聴牌でなければリーチできない', () {
      final e = _start();
      e.editHand(0, tiles('147m258p369s1234z'));
      e.draw(t('9p'));
      expect(
        () => e.discard(t('9p'), riichi: true, tsumogiri: true),
        throwsStateError,
      );
    });

    test('リーチ後は鳴けない', () {
      final e = _start();
      _tsumogiri(e, '9p', riichi: true);
      _tsumogiri(e, '3s');
      expect(() => e.pon(0), throwsStateError);
      expect(() => e.daiminkan(0), throwsStateError);
      _tsumogiri(e, '3s');
      _tsumogiri(e, '3s');
      expect(() => e.chi(tiles('45s')), throwsStateError);
    });

    test('リーチ後の暗槓はツモった牌だけ(送り槓の禁止)', () {
      final e = _start();
      _tsumogiri(e, '9p', riichi: true);
      for (var i = 0; i < 3; i++) {
        _tsumogiri(e, '9s');
      }
      e.draw(t('1m'));
      expect(() => e.ankan(t('2z')), throwsStateError);
      e.ankan(t('1m'));
      expect(e.seats[0].melds.single.type, MeldType.ankan);
    });

    test('リーチ後、面子構成が変わる暗槓はできない(手牌が分かっている場合)', () {
      final e = _start();
      e.editHand(0, tiles('222333444m567p9s'));
      _tsumogiri(e, '9p', riichi: true);
      for (var i = 0; i < 3; i++) {
        _tsumogiri(e, '8s');
      }
      e.draw(t('2m'));
      expect(() => e.ankan(t('2m')), throwsStateError);
    });

    test('ツモ牌が分かっているとき、不明牌の手出しとして記録できない', () {
      final e = _start();
      _tsumogiri(e, '9p', riichi: true);
      for (var i = 0; i < 3; i++) {
        _tsumogiri(e, '9s');
      }
      e.draw(t('1m'));
      expect(() => e.discard(null, tsumogiri: true), throwsStateError);
    });
  });

  group('鳴き', () {
    test('喰い替えになる牌は切れない', () {
      final e = _start();
      e.draw(t('9m'));
      e.discard(t('3p'));
      e.chi(tiles('45p'));
      expect(() => e.discard(t('3p')), throwsStateError); // 現物
      expect(() => e.discard(t('6p')), throwsStateError); // スジ
      e.discard(t('9s'));

      final f = _start();
      f.draw(t('9m'));
      f.discard(t('5p'));
      f.pon(2);
      expect(() => f.discard(t('0p')), throwsStateError);
      f.discard(t('9s'));
    });

    test('河底牌は鳴けない', () {
      final e = _start();
      recordToExhaustion(e, last: t('3p'));
      expect(e.wallRemaining, 0);
      expect(() => e.pon(0), throwsStateError);
      expect(() => e.chi(tiles('45p')), throwsStateError);
    });
  });

  group('和了と流局', () {
    test('山が残っている間は流局にできない(途中流局は無い)', () {
      final e = _start();
      _tsumogiri(e, '9p');
      expect(() => e.ryukyoku(const []), throwsStateError);
    });

    test('リーチ者をノーテンにした流局は記録できない', () {
      final e = _start();
      _tsumogiri(e, '9p', riichi: true);
      recordToExhaustion(e);
      expect(() => e.ryukyoku(const []), throwsStateError);
      e.ryukyoku([0]);
      expect(e.phase, 'ended');
    });

    test('自分の打牌ではロンできない', () {
      final e = _start();
      _tsumogiri(e, '7z');
      expect(
        () => e.ronWin(winner: 0, hand13: tiles('234m567m345p66s77z')),
        throwsStateError,
      );
    });

    test('捨て牌フリテンの人はロンできない', () {
      final e = _start();
      _tsumogiri(e, '6s'); // 席0 が待ちの 6s を切る
      _tsumogiri(e, '7z');
      expect(
        () => e.ronWin(winner: 0, hand13: tiles('234m567m345p66s77z')),
        throwsStateError,
      );
    });

    test('同巡の見逃しのあとはロンできず、自分の打牌の後は戻る', () {
      final hand = tiles('234m567m345p66s77z');
      final e = _start();
      _tsumogiri(e, '1m');
      _tsumogiri(e, '6s'); // 席0 が見逃し
      _tsumogiri(e, '7z');
      expect(() => e.ronWin(winner: 0, hand13: hand), throwsStateError);
      _tsumogiri(e, '9p');
      _tsumogiri(e, '1m'); // 席0 の打牌
      _tsumogiri(e, '7z');
      e.ronWin(winner: 0, hand13: hand);
      expect(e.phase, 'ended');
    });

    test('リーチ後の見逃しは、自分の打牌の後もロンできない', () {
      final e = _start();
      _tsumogiri(e, '1m', riichi: true);
      _tsumogiri(e, '6s');
      _tsumogiri(e, '9p');
      _tsumogiri(e, '9p');
      _tsumogiri(e, '1m');
      _tsumogiri(e, '7z');
      expect(
        () => e.ronWin(winner: 0, hand13: tiles('234m567m345p66s77z')),
        throwsStateError,
      );
    });

    test('一発の間の加槓を搶槓でロンすると一発が付く', () {
      final e = _start();
      _tsumogiri(e, '9m'); // 席0
      _tsumogiri(e, '6s'); // 席1
      e.pon(3);
      e.discard(t('9m'));
      _tsumogiri(e, '1p', riichi: true); // 席0
      _tsumogiri(e, '9p'); // 席1
      _tsumogiri(e, '9p'); // 席2
      e.draw(t('6s')); // 席3
      e.kakan(t('6s'));
      e.ronWin(winner: 0, hand13: tiles('234m567m345p99s78s'));
      expect(_yaku(e), containsAll(['立直', '一発', '搶槓']));
    });

    test('搶槓のとき、成立しない槓のドラは増やせない', () {
      final e = _start();
      _tsumogiri(e, '9m');
      _tsumogiri(e, '6s');
      e.pon(3);
      e.discard(t('9m'));
      _tsumogiri(e, '1p');
      _tsumogiri(e, '9p');
      _tsumogiri(e, '9p');
      e.draw(t('6s'));
      e.kakan(t('6s'));
      e.tapDora(t('2m'));
      expect(
        () => e.ronWin(winner: 0, hand13: tiles('234m567m345p99s78s')),
        throwsStateError,
      );
    });

    test('裏ドラ表示牌が同じ牌でも、枚数どおり牌譜に残る', () {
      final e = _start();
      e.draw(t('9m'));
      e.ankan(t('2z'));
      e.tapDora(t('2s'));
      e.draw(t('9m'));
      e.discard(t('9m'), tsumogiri: true);
      _tsumogiri(e, '9p', riichi: true);
      _tsumogiri(e, '7z');
      e.ronWin(
        winner: 1,
        hand13: tiles('234m567m345p66s77z'),
        ura: tiles('22p'),
      );
      expect(_events(e).where((ev) => ev['dora_type'] == 'ura').length, 2);
    });

    test('裏ドラ表示牌は表ドラより多くできない', () {
      final e = _start();
      _tsumogiri(e, '1m');
      _tsumogiri(e, '9p', riichi: true);
      _tsumogiri(e, '7z');
      expect(
        () => e.ronWin(
          winner: 1,
          hand13: tiles('234m567m345p66s77z'),
          ura: tiles('22p'),
        ),
        throwsStateError,
      );
    });
  });

  group('赤5と通常の5を取り違えない', () {
    test('手に通常の5があるとき、開示された赤5が牌譜の配牌に残る', () {
      final e = _start();
      e.draw(t('5p'));
      e.discard(t('1z')); // 5p が手に残る
      _tsumogiri(e, '9m');
      _tsumogiri(e, '9m');
      _tsumogiri(e, '9m');
      e.draw(t('9s'));
      e.tsumoWin(hand13: tiles('234m567m05p789p99s'));
      expect(e.seats[0].known.where(Tile.isRed), hasLength(1));
      expect(_haipai(e, 0), contains('0'));
    });

    test('手に通常の5があるとき、手出しの赤5は未知の1枚から出る', () {
      final e = _start();
      e.draw(t('5p'));
      e.discard(t('1z'));
      _tsumogiri(e, '9m');
      _tsumogiri(e, '9m');
      _tsumogiri(e, '9m');
      e.draw(t('9s'));
      e.discard(t('0p'));
      expect(e.seats[0].known, contains(t('5p')));
    });
  });

  test('通常の5をツモって赤5を切るのは手出し', () {
    final e = _start();
    e.draw(t('5p'));
    expect(e.isDrawnTile(t('5p')), isTrue);
    expect(e.isDrawnTile(t('0p')), isFalse);
  });

  test('手牌の写しで、同じ牌を続けて入れると枚数が増える', () {
    final e = _start();
    e.addHandTile(0, t('6s'));
    e.addHandTile(0, t('6s'));
    expect(e.seats[0].known, tiles('66s'));
    expect(e.seats[0].unknown, 11);
  });
}

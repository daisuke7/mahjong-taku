import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/net/nearby_transport.dart';

void main() {
  test('つながった相手は 1 度だけ引き受ける', () {
    final gate = NearbyPeerGate();
    expect(gate.update({'a': false}).waiting, ['a']);
    expect(gate.update({'a': true}).attach, ['a']);
    expect(gate.update({'a': true}).attach, isEmpty);
  });

  test('抜けた参加者は切断と判定され、入り直せる。ほかの参加者は影響を受けない', () {
    final gate = NearbyPeerGate()..update({'a': true, 'b': true});
    final gone = gate.update({'a': false, 'b': true});
    expect(gone.lost, ['a']);
    expect(gone.waiting, ['a']);
    expect(gone.attach, isEmpty);
    expect(gate.update({'a': true, 'b': true}).attach, ['a']);
  });

  test('こちらから閉じた相手は、端末の接続が切れるのを見てから引き受ける', () {
    final gate = NearbyPeerGate()..update({'a': true});
    gate.ended('a');
    expect(gate.update({'a': true}).attach, isEmpty, reason: 'まだ切れていない');
    expect(gate.update({'a': false}).lost, isEmpty, reason: '通信路は終わっている');
    expect(gate.update({'a': true}).attach, ['a']);
  });

  test('一覧から一時的に欠けても、通信中の相手を二重に引き受けない', () {
    final gate = NearbyPeerGate()..update({'a': true});
    expect(gate.update({}).lost, isEmpty);
    expect(gate.update({'a': true}).attach, isEmpty);
    // 通信路が終わった相手なら、消えた後の接続は入り直し
    gate.ended('a');
    gate.update({});
    expect(gate.update({'a': true}).attach, ['a']);
  });

  test('引き受ける前に届いた hello は、引き受けたときに順に渡す', () {
    final demux = SenderDemux<String>();
    final got = <String>[];
    demux
      ..push('a', 'hello')
      ..push('a', '2')
      ..push('b', 'other')
      ..register('a', got.add)
      ..push('a', '3');
    expect(got, ['hello', '2', '3']);
  });

  test('前の接続の残りは、入り直した相手に渡さない', () {
    final demux = SenderDemux<String>();
    final first = <String>[], second = <String>[];
    void a(String s) => first.add(s);
    void b(String s) => second.add(s);
    demux
      ..register('a', a)
      ..unregister('a', a)
      ..push('a', 'late')
      ..forget('a')
      ..push('a', 'hello')
      ..register('a', b)
      ..unregister('a', a) // 古い通信路の後片付けは、新しい受け手に触らない
      ..push('a', 'next');
    expect(first, isEmpty);
    expect(second, ['hello', 'next']);
  });
}

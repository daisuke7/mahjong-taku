import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_taku/engine/tile.dart';

void main() {
  test('redOf: 5 だけ赤5になり、それ以外は変わらない', () {
    for (var k = 0; k < Tile.kindCount; k++) {
      final red = Tile.redOf(k);
      expect(Tile.normalize(red), k);
      expect(Tile.isRed(red), Tile.number(k) == 5);
    }
  });

  test('takeFrom: 実物を優先し、無ければ同種、どちらも無ければ null', () {
    final both = Tile.parse('05m1z');
    expect(Tile.takeFrom(both, 4), 4);
    expect(both, Tile.parse('0m1z'));
    expect(Tile.takeFrom(both, 4), Tile.red5m); // 通常が無いので赤で代える
    expect(both, Tile.parse('1z'));
    expect(Tile.takeFrom(both, 4), isNull);
    expect(both, Tile.parse('1z'));

    final plain = Tile.parse('5p');
    expect(Tile.takeFrom(plain, Tile.red5p), 13); // 赤が無いので通常で代える
    expect(plain, isEmpty);
  });
}

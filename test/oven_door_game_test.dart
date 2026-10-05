import 'package:exo_tablet_app_v6/games/games/oven_door_game.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('withHeartbeat는 각도가 들어올 때마다 onData를 부르고 값은 그대로 넘긴다', () async {
    var beats = 0;
    final received =
        await withHeartbeat(Stream.fromIterable([10.0, 20.0, 30.0]), () => beats++).toList();

    expect(received, [10.0, 20.0, 30.0]);
    expect(beats, 3); // 워치독이 3초 뒤 모터를 끄지 않도록 수신마다 알린다
  });
}

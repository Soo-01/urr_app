import 'package:exo_tablet_app_v6/games/game_hub.dart';
import 'package:exo_tablet_app_v6/games/games/trot_rhythm_game.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const beat = 60.0 / 136.0;
  // 한 박자마다 큐가 있는 맵 (5초부터 190초까지)
  final everyBeat = [for (var t = 5.0; t < 190.0; t += beat) t];

  test('난이도별 동작 간격: 1단계 8박(약 3.5초), 2단계 6박, 3단계 이상 4박', () {
    expect(trotBeatsPerMove(1), 8);
    expect(trotBeatsPerMove(2), 6);
    expect(trotBeatsPerMove(3), 4);
    expect(trotBeatsPerMove(5), 4);
  });

  test('큐를 솎아 내면 이웃 큐 사이가 정한 박 수보다 짧지 않다', () {
    for (final level in [1, 2, 3, 5]) {
      final times = thinTrotCueTimes(everyBeat, level);
      final minGap = trotBeatsPerMove(level) * beat - 0.05;
      for (var i = 1; i < times.length; i++) {
        expect(times[i] - times[i - 1], greaterThanOrEqualTo(minGap),
            reason: 'level $level, index $i');
      }
    }
  });

  test('1단계는 3분 남짓한 곡에서 동작이 60번 이하다', () {
    final times = thinTrotCueTimes(everyBeat, 1);
    expect(times.length, lessThanOrEqualTo(60));
    expect(times.first, closeTo(5.0, 1e-9));
  });

  test('트롯 게임은 측정한 가동범위로 정규화해야 한다', () {
    expect(gameNeedsMeasuredRom('trot_rhythm'), isTrue);
  });
}

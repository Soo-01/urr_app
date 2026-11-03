import 'package:exo_tablet_app_v6/games/shield_iso_hold.dart';
import 'package:exo_tablet_app_v6/robot_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

/// 0.05초 간격으로 [seconds] 동안 tau를 넣는다.
void _feed(ShieldIsoHoldJudge judge, DateTime start, double seconds,
    double Function(double t) tau) {
  for (var t = 0.0; t <= seconds; t += 0.05) {
    judge.add(start.add(Duration(milliseconds: (t * 1000).round())), tau(t));
  }
}

void main() {
  test('제자리 명령 문자열', () {
    expect(RobotProtocol.aromHere, 'arom,here');
    expect(RobotProtocol.isometricInPlace(holdSeconds: 3), 'isometric,3');
    expect(RobotProtocol.isometricInPlace(holdSeconds: 2.5), 'isometric,2.5');
    expect(() => RobotProtocol.isometricInPlace(holdSeconds: 0),
        throwsArgumentError);
  });

  test('버티기 시간은 4초를 넘지 않는다', () {
    for (var d = 1; d <= 5; d++) {
      expect(shieldIsoHoldSeconds(d), lessThanOrEqualTo(4.0));
    }
  });

  group('ShieldIsoHoldJudge', () {
    final t0 = DateTime(2026, 10, 23, 10);

    ShieldIsoHoldJudge judge({required bool pushUp}) => ShieldIsoHoldJudge(
          upSign: 1,
          pushUp: pushUp,
          thresholdNm: 2.0,
          holdSeconds: 3.0,
        );

    test('기준 토크(중력)를 빼고, 위로 충분히 밀면 성공', () {
      final j = judge(pushUp: true);
      // 처음 0.2초는 5 Nm(중력·고정 토크), 그 뒤 위로 3 Nm 더 민다 → 기준 대비 +3 Nm
      _feed(j, t0, 3.0, (t) => t < 0.2 ? 5.0 : 8.0);
      expect(j.baselineNm, closeTo(5.0, 1e-9));
      expect(j.effort, closeTo(1.5, 1e-9));
      expect(j.success, isTrue);
    });

    test('기준보다 조금만 밀면 실패', () {
      final j = judge(pushUp: true);
      _feed(j, t0, 3.0, (t) => t < 0.2 ? 5.0 : 6.0); // +1 Nm < 기준 2 Nm
      expect(j.success, isFalse);
      expect(j.progress, 0);
    });

    test('반대 방향으로 밀면 실패', () {
      final j = judge(pushUp: true);
      _feed(j, t0, 3.0, (t) => t < 0.2 ? 5.0 : 2.0); // 아래로 −3 Nm
      expect(j.effort, lessThan(0));
      expect(j.success, isFalse);
    });

    test('아래로 눌러야 하는 화살은 tau가 줄어야 성공', () {
      final j = judge(pushUp: false);
      _feed(j, t0, 3.0, (t) => t < 0.2 ? 5.0 : 2.0);
      expect(j.success, isTrue);
    });

    test('유지 시간의 절반 이상 밀어야 성공', () {
      final j = judge(pushUp: true);
      // 기준 구간 뒤 2.8초 중 1.0초만 민다 → 필요 시간 1.4초에 못 미침
      _feed(j, t0, 3.0, (t) => t < 0.2 ? 5.0 : (t < 1.2 ? 8.0 : 5.0));
      expect(j.success, isFalse);
      expect(j.progress, greaterThan(0.5));
    });

    test('upSign이 -1이면 방향이 뒤집힌다', () {
      final j = ShieldIsoHoldJudge(
          upSign: -1, pushUp: true, thresholdNm: 2.0, holdSeconds: 3.0);
      _feed(j, t0, 3.0, (t) => t < 0.2 ? 5.0 : 2.0);
      expect(j.success, isTrue);
    });
  });

  test('rShoulderEF는 위로 밀 때 tau가 커진다고 추정 (실기기 확인 필요)', () {
    expect(shieldIsoUpSign('rShoulderEF'), 1);
    expect(shieldIsoUpSign('rShoulderRo'), -1);
  });
}

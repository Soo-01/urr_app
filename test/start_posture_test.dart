import 'dart:math' as math;

import 'package:exo_tablet_app_v6/robot_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

RobotTelemetryFrame _frame(List<(double deg, double degPerSec, bool online)> joints,
    {String arm = 'RIGHT'}) {
  return RobotTelemetryFrame(
    arm: arm,
    joints: [
      for (var i = 0; i < joints.length; i++)
        JointTelemetry(
          id: i,
          online: joints[i].$3,
          positionRad: joints[i].$1 * math.pi / 180,
          velocityRadPerSec: joints[i].$2 * math.pi / 180,
          commandedTorqueNm: 0,
          measuredTorqueNm: 0,
        ),
    ],
    receivedAt: DateTime.now(),
  );
}

void main() {
  test('start posture matches M7 firmware table', () {
    expect(RobotProtocol.startPostureDegrees('rShoulderEF'), [0, 0, 0, 0]);
    expect(RobotProtocol.startPostureDegrees('rElbow'), [0, 0, 0, 0]);
    expect(RobotProtocol.startPostureDegrees('rShoulderRo'), [-90, 0, -90, 0]);
    expect(RobotProtocol.startPostureDegrees('rWrist'), [0, 0, -90, 0]);
  });

  group('isNearStartPosture (rShoulderEF, target all 0°)', () {
    test('all joints near 0 → near', () {
      final f = _frame([(3, 0.5, true), (-2, 0, true), (4, 1, true), (0, 0, true)]);
      expect(f.isNearStartPosture('rShoulderEF'), isTrue);
    });

    test('selected joint still raised → not near', () {
      final f = _frame([(40, -8, true), (0, 0, true), (0, 0, true), (0, 0, true)]);
      expect(f.isNearStartPosture('rShoulderEF'), isFalse);
    });

    test('another joint away from posture → not near', () {
      final f = _frame([(0, 0, true), (0, 0, true), (30, 0, true), (0, 0, true)]);
      expect(f.isNearStartPosture('rShoulderEF'), isFalse);
    });

    test('offline joints other than the selected one are ignored', () {
      final f = _frame([(0, 0, true), (0, 0, false), (60, 0, false), (0, 0, false)]);
      expect(f.isNearStartPosture('rShoulderEF'), isTrue);
    });

    test('selected joint offline → not near', () {
      final f = _frame([(0, 0, false), (0, 0, true), (0, 0, true), (0, 0, true)]);
      expect(f.isNearStartPosture('rShoulderEF'), isFalse);
    });

    test('wrong arm → not near', () {
      final f = _frame([(0, 0, true)], arm: 'LEFT');
      expect(f.isNearStartPosture('rShoulderEF'), isFalse);
    });
  });

  group('isStillAtStartPosture', () {
    test('10/21 실기: 4.8°에 멈춰 있고 vel 값이 흔들려도 완료', () {
      final frames = [
        for (final v in [9.0, -7.5, 12.0, -10.0, 6.0])
          _frame([(4.8, v, true), (0.1, 0, true), (-0.1, 0, true), (0.1, 0, true)]),
      ];
      expect(RobotTelemetryFrame.isStillAtStartPosture(frames, 'rShoulderEF'), isTrue);
    });

    test('허용오차 안이지만 아직 내려오는 중이면 미완료', () {
      final frames = [
        for (final p in [5.5, 4.5, 3.5, 2.5])
          _frame([(p, -8.6, true), (0, 0, true), (0, 0, true), (0, 0, true)]),
      ];
      expect(RobotTelemetryFrame.isStillAtStartPosture(frames, 'rShoulderEF'), isFalse);
    });

    test('한 프레임이라도 허용오차 밖이면 미완료', () {
      final frames = [
        _frame([(8, 0, true), (0, 0, true), (0, 0, true), (0, 0, true)]),
        _frame([(1, 0, true), (0, 0, true), (0, 0, true), (0, 0, true)]),
      ];
      expect(RobotTelemetryFrame.isStillAtStartPosture(frames, 'rShoulderEF'), isFalse);
    });

    test('빈 구간은 미완료', () {
      expect(RobotTelemetryFrame.isStillAtStartPosture(const [], 'rShoulderEF'), isFalse);
    });
  });

  test('rShoulderRo needs shoulder and elbow at -90°', () {
    final atPose = _frame([(-88, 0, true), (2, 0, true), (-91, 0, true), (0, 0, true)]);
    final armDown = _frame([(0, 0, true), (0, 0, true), (0, 0, true), (0, 0, true)]);
    expect(atPose.isNearStartPosture('rShoulderRo'), isTrue);
    expect(armDown.isNearStartPosture('rShoulderRo'), isFalse);
  });
}

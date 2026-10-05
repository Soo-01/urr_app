import 'package:exo_tablet_app_v6/dev_preview.dart';
import 'package:exo_tablet_app_v6/main.dart' show UserProvider;
import 'package:exo_tablet_app_v6/robot_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('테스트 사용자는 게임 탭·허브의 입장 조건을 모두 통과한다', () {
    final user = UserProvider();
    seedDevelopmentUser(user);

    expect(user.hasRegisteredProfile, isTrue); // 프로필 등록
    expect(user.hasAnyRomMeasurement, isTrue); // ROM 측정 기록
    for (final part in RobotProtocol.currentlySupportedParts) {
      expect(user.measuredRomForPart(part), isNotNull, reason: part); // 관절별 측정값
    }
  });

  test('오븐 굽기용 rShoulderRo 가동범위는 측정값 형식(min < max)을 지킨다', () {
    final user = UserProvider();
    seedDevelopmentUser(user);
    final rom = user.measuredRomForPart('rShoulderRo')!;
    expect((rom['minAngle'] as num) < (rom['maxAngle'] as num), isTrue);
  });
}

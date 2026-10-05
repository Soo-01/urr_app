// 개발용 프리뷰 진입점 — 디버그 빌드에서만 쓴다.
// 실행: flutter run -d <device> -t lib/dev_preview.dart
//
// 게임 탭과 허브는 프로필 등록 + ROM 측정이 있어야 열린다(navi.dart, game_hub.dart).
// 이 진입점은 메모리에만 테스트 사용자와 측정값을 넣고 바로 게임 허브를 연다.
// SharedPreferences 등 실제 저장소에는 아무것도 쓰지 않는다.
// BT 미연결이면 각 게임이 슬라이더(시뮬) 입력으로 동작한다.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'bluetooth.dart';
import 'games/game_hub.dart';
import 'generated/l10n.dart';
import 'main.dart' show UserProvider;
import 'robot_protocol.dart';

/// 테스트 사용자의 관절별 가동범위(도). 실제 환자 값이 아니라 화면 확인용이다.
const Map<String, (double, double)> _previewRom = {
  'rShoulderEF': (0, 150),
  'rShoulderRo': (-30, 60),
  'rElbow': (0, 130),
};

/// 하드웨어가 지원하는 관절마다 PROM 측정값을 가진 테스트 사용자를 넣는다.
void seedDevelopmentUser(UserProvider user) {
  final measurements = <String, Map<String, dynamic>>{
    for (final part in RobotProtocol.currentlySupportedParts)
      part: {
        'part': part,
        'minAngle': (_previewRom[part] ?? (0.0, 90.0)).$1,
        'maxAngle': (_previewRom[part] ?? (0.0, 90.0)).$2,
        'velocity': 0.05,
        'mode': 'PROM',
      },
  };
  final data = <String, dynamic>{
    'name': '테스트 환자',
    'gender': 'Male',
    'age': 65.0,
    'height': 170.0,
    'weight': 65.0,
    'arm': 'Right',
    'armLength': 0.0,
    'forearmLength': 0.0,
    'password': '',
    'records': <Map<String, dynamic>>[],
    'promData': null,
    'aromData': null,
    'romMeasurements': measurements,
    'promMeasurements': measurements,
    'aromMeasurements': <String, Map<String, dynamic>>{},
  };
  user.allSavedUsers[data['name'] as String] = data;
  user.loadUser(data);
}

void main() {
  if (!kDebugMode) {
    throw StateError('dev_preview.dart는 디버그 빌드 전용입니다. 배포에는 lib/main.dart를 쓰세요.');
  }
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(
    ChangeNotifierProvider(
      create: (_) {
        final user = UserProvider();
        seedDevelopmentUser(user);
        return user;
      },
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ko'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: GameHubScreen(bluetoothService: BluetoothService()),
      ),
    ),
  );
}

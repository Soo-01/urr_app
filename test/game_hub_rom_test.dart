import 'package:exo_tablet_app_v6/games/game_hub.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('오븐 굽기와 방패 수비대는 측정한 가동범위로 정규화해야 한다', () {
    expect(gameNeedsMeasuredRom('oven_door'), isTrue);
    expect(gameNeedsMeasuredRom('shield_guard'), isTrue);
    expect(gameNeedsMeasuredRom('safe_cracker'), isFalse);
  });
}

// 예전 프리뷰 진입점 — 이제 lib/dev_preview.dart를 그대로 쓴다.
// 게임 탭·허브가 프로필 + ROM 측정을 요구하게 바뀌어, 테스트 사용자를 넣는
// dev_preview로 옮겼다. 기존 실행 명령이 깨지지 않도록 이름만 남겨 둔다.
// 실행: flutter run -d <device> -t lib/trot_preview.dart
import 'dev_preview.dart' as dev_preview;

void main() => dev_preview.main();

import '../robot_protocol.dart';

/// 방패게임 "부딪히면 버티기" 모드: 난이도별 버티기 시간(초).
/// 발살바(숨 참기로 인한 혈압 상승)를 고려해 4초를 넘기지 않는다.
double shieldIsoHoldSeconds(int difficulty) =>
    const {1: 2.0, 2: 2.5, 3: 3.0, 4: 3.5, 5: 4.0}[difficulty.clamp(1, 5)]!;

/// 난이도별 판정 기준 토크(Nm). 기준 토크 대비 화살 반대 방향으로 이만큼 더 밀어야 한다.
/// 실기기에서 부호·크기를 확인한 뒤 조정할 초기값이다.
double shieldIsoThresholdNm(int difficulty) =>
    const {1: 1.0, 2: 1.5, 3: 2.0, 4: 2.5, 5: 3.0}[difficulty.clamp(1, 5)]!;

/// 위로(굽힘 쪽) 밀 때 `tau_meas`가 커지는 쪽의 부호.
/// 로봇이 자리를 지키려고 밀린 반대쪽으로 토크를 내므로, 앱 각도와 모터 각도의 부호가
/// 반대인 관절(rShoulderEF 등)은 +1이 된다고 추정한다. **실기기에서 확인할 것.**
int shieldIsoUpSign(String partCode) =>
    RobotProtocol.usesInvertedAngle(partCode) ? 1 : -1;

/// 화살 하나에 대한 버티기 판정. 토크 센서가 없으므로 전류 기반 `tau_meas`의 **변화량**을 쓴다.
///
/// - 기준값: 힘주기(holding)가 시작된 뒤 [baselineWindow] 동안의 평균. 환자가 반응하기 전이라
///   중력과 고정 토크가 대부분이다. 같은 자세이므로 중력은 상쇄된다.
/// - 그 뒤 화살 반대 방향으로 기준보다 [thresholdNm] 이상 민 시간을 모은다.
/// - 모은 시간이 (유지 시간 − 기준 구간) × [requiredRatio] 이상이면 성공.
class ShieldIsoHoldJudge {
  ShieldIsoHoldJudge({
    required this.upSign,
    required this.pushUp,
    required this.thresholdNm,
    required this.holdSeconds,
    this.baselineWindow = const Duration(milliseconds: 200),
    this.requiredRatio = 0.5,
  });

  /// [shieldIsoUpSign] 값.
  final int upSign;

  /// 화살 반대 방향이 위인가. (위에서 누르는 ↓ 화살이면 위로 밀어야 한다.)
  final bool pushUp;

  final double thresholdNm;
  final double holdSeconds;
  final Duration baselineWindow;
  final double requiredRatio;

  DateTime? _start;
  DateTime? _last;
  double _baselineSum = 0;
  int _baselineCount = 0;
  double? _baseline;
  double _pushedSeconds = 0;
  double _effort = 0;

  double? get baselineNm => _baseline;

  /// 지금 화살 반대 방향으로 민 힘 ÷ 판정 기준. 1.0 이상이면 기준을 넘은 것이다.
  double get effort => _effort;

  double get _requiredSeconds =>
      ((holdSeconds - baselineWindow.inMilliseconds / 1000.0) * requiredRatio)
          .clamp(0.1, double.infinity);

  /// 0~1. 성공까지 얼마나 찼는지.
  double get progress => (_pushedSeconds / _requiredSeconds).clamp(0.0, 1.0);

  bool get success => progress >= 1.0;

  /// 힘주기 단계에서 받은 토크 샘플을 넣는다.
  void add(DateTime t, double tauNm) {
    _start ??= t;
    if (_baseline == null) {
      if (t.difference(_start!) < baselineWindow || _baselineCount == 0) {
        _baselineSum += tauNm;
        _baselineCount++;
        _last = t;
        return;
      }
      // 기준 구간이 끝났다. 이 샘플부터는 판정에 쓴다.
      _baseline = _baselineSum / _baselineCount;
    }
    final direction = (pushUp ? 1 : -1) * upSign;
    _effort = (tauNm - _baseline!) * direction / thresholdNm;
    final dt = t.difference(_last ?? t).inMicroseconds / 1e6;
    if (_effort >= 1.0 && dt > 0 && dt < 0.5) _pushedSeconds += dt;
    _last = t;
  }
}

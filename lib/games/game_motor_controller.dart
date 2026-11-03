import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../bluetooth.dart';
import '../robot_protocol.dart';

/// 게임↔모터 브리지 클래스.
/// 게임에서 모터 명령을 안전하게 전송하고, BT 연결 상태를 감시한다.
class GameMotorController {
  final BluetoothService bt;
  Timer? _watchdog;
  DateTime? _lastDataReceived;
  bool _motorActive = false;
  String _currentJoint = '';
  String _currentMode = ''; // 'cpm', 'isometric', 'isotonic', ''

  /// BT 데이터 수신 없이 이 시간이 지나면 자동 정지 (밀리초)
  static const int watchdogTimeoutMs = 3000;

  /// 모터 저항/속도 상한선 (하드코딩 안전 제한)
  static const double maxResistance = 5.0;
  static const double minCpmVelocity = 0.01;
  static const double maxCpmVelocity = 0.10;
  static const double maxIsometricHoldTime = 10.0;

  GameMotorController({required this.bt});

  bool get isConnected => bt.isConnected();
  bool get isMotorActive => _motorActive;
  String get currentJoint => _currentJoint;

  // ─── 관절 선택 ───

  Future<bool> selectJoint(String jointCode) async {
    _currentJoint = jointCode;
    return _send('PART:$jointCode\n');
  }

  // ─── 모터 모드 시작 ───

  Future<bool> startCPM(double maxAngle, double minAngle,
      {double velocity = 0.05}) async {
    velocity = velocity.clamp(minCpmVelocity, maxCpmVelocity);
    _currentMode = 'cpm';
    _motorActive = true;
    return _send('${RobotProtocol.cpmForPart(
      partCode: _currentJoint,
      minDegrees: minAngle,
      maxDegrees: maxAngle,
      speedRadPerSec: velocity,
    )}\n');
  }

  Future<bool> startIsometric(double targetAngle, double holdTime) async {
    holdTime = holdTime.clamp(1.0, maxIsometricHoldTime);
    _currentMode = 'isometric';
    _motorActive = true;
    return _send('${RobotProtocol.isometricForPart(
      partCode: _currentJoint,
      targetDegrees: targetAngle,
      holdSeconds: holdTime,
    )}\n');
  }

  Future<bool> startIsotonic(double resistance,
      {double targetAngle = 0.0}) async {
    resistance = resistance.clamp(0.0, maxResistance);
    _currentMode = 'isotonic';
    _motorActive = true;
    return _send('${RobotProtocol.isotonicForPart(
      partCode: _currentJoint,
      targetDegrees: targetAngle,
      resistanceKg: resistance,
    )}\n');
  }

  Future<bool> startArom() async {
    _currentMode = 'arom';
    _motorActive = true;
    return _send('${RobotProtocol.arom}\n');
  }

  /// 호밍 없이 지금 각도에서 AROM을 다시 시작한다 (`arom,here`).
  Future<bool> resumeAromInPlace() async {
    _currentMode = 'arom';
    _motorActive = true;
    return _send('${RobotProtocol.aromHere}\n');
  }

  /// 호밍 없이 지금 자리에서 버티기를 시작한다 (`isometric,<유지초>`).
  /// 관절은 이미 선택되어 있어야 한다(PART는 보내지 않는다).
  Future<bool> startIsometricInPlace(double holdSeconds) async {
    holdSeconds = holdSeconds.clamp(1.0, maxIsometricHoldTime);
    _currentMode = 'isometric';
    _motorActive = true;
    return _send(
        '${RobotProtocol.isometricInPlace(holdSeconds: holdSeconds)}\n');
  }

  // ─── 호밍 ───

  Completer<bool>? _homing;

  /// 모드 명령 직후 펌웨어가 하는 호밍(모든 관절을 시작자세로 이동)이 끝날 때까지 기다린다.
  /// 최근 [settle] 동안의 프레임이 [RobotTelemetryFrame.isStillAtStartPosture]이면
  /// (모든 관절이 시작자세 근처에서 멈춰 있으면) 끝난 것으로 본다.
  /// [timeout] 안에 못 끝나거나, 그사이 비상정지·dispose가 되면 false.
  /// [onAngle]에는 선택 관절의 현재 각도(UI 기준 도)를 넘긴다.
  Future<bool> waitForStartPosture(
    String part, {
    Duration timeout = const Duration(seconds: 30),
    Duration settle = const Duration(seconds: 1),
    void Function(double uiDegrees)? onAngle,
  }) async {
    final done = Completer<bool>();
    _homing = done;
    final window = <RobotTelemetryFrame>[];
    final sub = bt.telemetryStream.listen((frame) {
      notifyDataReceived();
      final joint = frame.jointForPart(part);
      if (joint != null && joint.online) {
        onAngle?.call(RobotProtocol.toUiDegrees(part, joint.positionDegrees));
      }
      if (!frame.isNearStartPosture(part)) {
        window.clear();
        return;
      }
      window.add(frame);
      // settle보다 오래된 프레임은 버리되, 구간 길이를 잴 수 있게 맨 앞 하나는 settle 경계 밖에 남긴다.
      while (window.length > 1 &&
          frame.receivedAt.difference(window[1].receivedAt) >= settle) {
        window.removeAt(0);
      }
      final spanOk = frame.receivedAt.difference(window.first.receivedAt) >= settle;
      if (spanOk &&
          RobotTelemetryFrame.isStillAtStartPosture(window, part) &&
          !done.isCompleted) {
        done.complete(true);
      }
    });
    final timer = Timer(timeout, () {
      if (!done.isCompleted) done.complete(false);
    });

    final ok = await done.future;
    timer.cancel();
    await sub.cancel();
    if (identical(_homing, done)) _homing = null;
    debugPrint(ok
        ? '[MOTOR] 호밍 완료: $part'
        : '[MOTOR] 호밍 실패 (${timeout.inSeconds}s 안에 시작자세 도착 못 함 또는 중단): $part');
    return ok;
  }

  /// 게임이 끝난 뒤 팔을 시작자세로 되돌리고 그 자리에 고정한다.
  /// `PART` → `arom`(펌웨어가 시작자세로 옮김) → 도착 확인 → `stop`.
  /// 시간 안에 못 가거나 비상정지로 중단되면 false. 어느 경우든 마지막에 고정한다.
  Future<bool> returnToStartPosture(
    String part, {
    Duration timeout = const Duration(seconds: 30),
    void Function(double uiDegrees)? onAngle,
  }) async {
    var ok = false;
    if (await selectJoint(part)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (await startArom()) {
        ok = await waitForStartPosture(part, timeout: timeout, onAngle: onAngle);
      }
    }
    await safeStop();
    debugPrint('[MOTOR] 게임 종료 후 시작자세 복귀: ${ok ? '완료' : '실패'}');
    return ok;
  }

  void _abortHoming() {
    final homing = _homing;
    if (homing != null && !homing.isCompleted) homing.complete(false);
  }

  // ─── 정지 ───

  /// 긴급 정지 — 어떤 상황에서든 즉시 실행
  Future<bool> emergencyStop() async {
    _abortHoming();
    _motorActive = false;
    _currentMode = '';
    stopWatchdog();
    return _send('x\n');
  }

  /// 현재 모드에 맞는 안전 정지
  Future<bool> safeStop() async {
    _abortHoming();
    bool result;
    switch (_currentMode) {
      case 'isometric':
        result = await _send('isom_stop\n');
        break;
      case 'cpm':
      case 'isotonic':
      default:
        result = await _send('x\n');
    }
    _motorActive = false;
    _currentMode = '';
    return result;
  }

  // ─── 워치독 (BT 연결 감시) ───

  /// 게임 시작 시 호출. BT 데이터가 일정 시간 없으면 자동 정지.
  void startWatchdog() {
    _lastDataReceived = DateTime.now();
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!bt.isConnected()) {
        debugPrint('[MOTOR] 워치독 비상정지: 블루투스 끊김');
        emergencyStop();
        return;
      }
      if (_motorActive && _lastDataReceived != null) {
        final elapsed =
            DateTime.now().difference(_lastDataReceived!).inMilliseconds;
        if (elapsed > watchdogTimeoutMs) {
          debugPrint('[MOTOR] 워치독 비상정지: 데이터 $elapsed ms 동안 없음');
          emergencyStop();
        }
      }
    });
  }

  void stopWatchdog() {
    _watchdog?.cancel();
    _watchdog = null;
  }

  /// BT 데이터 수신 시마다 호출하여 워치독 리셋
  void notifyDataReceived() {
    _lastDataReceived = DateTime.now();
  }

  // ─── 각도 스트림 (정규화 전 raw) ───

  /// 게임용 raw 각도 스트림 (String → double)
  Stream<double> get angleStream => bt.telemetryStream
      .map((frame) => frame.jointForPart(_currentJoint))
      .where((joint) => joint != null && joint.online)
      .map((joint) =>
          RobotProtocol.toUiDegrees(_currentJoint, joint!.positionDegrees));

  // ─── 내부 ───

  Future<bool> _send(String cmd) async {
    if (!bt.isConnected()) {
      debugPrint('[MOTOR TX] skipped (Bluetooth disconnected): ${cmd.trim()}');
      return false;
    }
    final ok = await bt.sendBytes(Uint8List.fromList(utf8.encode(cmd)));
    debugPrint('[MOTOR TX] ${ok ? 'sent' : 'failed'}: ${cmd.trim()}');
    return ok;
  }

  void dispose() {
    _abortHoming();
    stopWatchdog();
  }
}

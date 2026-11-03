import 'dart:convert';
import 'dart:math' as math;

/// Command and telemetry contract shared by the Flutter UI and
/// motor_control_v5_2.cpp through a Jetson Bluetooth-ROS bridge.
class RobotProtocol {
  RobotProtocol._();

  /// The right shoulder flexion/extension and right elbow encoders use the
  /// opposite sign convention from the angles shown in the tablet UI.
  static const Set<String> invertedAngleParts = {
    'rShoulderEF',
    'rElbow',
  };

  /// Parts exposed by the tablet UI. The current motor_control_v5_2.cpp
  /// accepts only [currentlySupportedParts], but the complete list remains in
  /// the UI for future left-arm and wrist hardware.
  static const Set<String> knownParts = {
    'lShoulderEF',
    'lShoulderRo',
    'lElbow',
    'lWrist',
    'rShoulderEF',
    'rShoulderRo',
    'rElbow',
    'rWrist',
  };

  static const Set<String> currentlySupportedParts = {
    'rShoulderEF',
    'rShoulderRo',
    'rElbow',
  };

  static String selectPart(String partCode) {
    if (!knownParts.contains(partCode)) {
      throw ArgumentError.value(partCode, 'partCode', 'Unknown part');
    }
    return 'PART:$partCode';
  }

  /// Jetson joint id for each part (index into the telemetry `state` list).
  static const Map<String, int> jointIds = {
    'lShoulderEF': 0,
    'lShoulderRo': 1,
    'lElbow': 2,
    'lWrist': 3,
    'rShoulderEF': 0,
    'rShoulderRo': 1,
    'rElbow': 2,
    'rWrist': 3,
  };

  /// 모드 명령을 받으면 펌웨어가 모든 관절을 먼저 옮기는 시작자세(호밍 목표).
  /// 관절 프레임 도, 인덱스 = Jetson joint id. M7.ino `getStartPostureRad`와 같아야 한다.
  static List<double> startPostureDegrees(String partCode) =>
      switch (partCode.substring(1)) {
        'ShoulderRo' => const [-90.0, 0.0, -90.0, 0.0],
        'Wrist' => const [0.0, 0.0, -90.0, 0.0],
        _ => const [0.0, 0.0, 0.0, 0.0],
      };

  /// 펌웨어의 호밍 위치 허용오차 (M7.ino POSTURE_POSITION_TOL_RAD).
  static const double postureToleranceRad = 0.10;

  /// 호밍 완료로 볼 때, 판정 구간 동안 관절마다 허용하는 위치 변화폭 (약 1.7°).
  /// 펌웨어는 속도(0.05 rad/s)로 판단하지만, 젝슨이 보내는 vel 값은 AROM에서 흔들려서
  /// (10/21 실기: 팔이 0° 근처에 멈춰 있는데 30초 동안 완료로 판정되지 않음) 위치 변화로 대신 본다.
  static const double postureStillSpreadRad = 0.03;

  static const String arom = 'arom';

  /// 호밍 없이 지금 각도에서 바로 AROM (`main` 411a4e7 이후의 젯슨·M7 필요).
  static const String aromHere = 'arom,here';

  /// 호밍·목표각 이동 없이 명령을 받은 자리에서 버티기 (`isometric,<유지초>`, 411a4e7 이후).
  /// 펌웨어는 "힘주기 + 휴식 3초"를 3회 반복하고 끝난 뒤에도 붙잡는다.
  /// 한 번만 쓰려면 앱이 첫 힘주기가 끝날 때 `stop` → [aromHere]로 끊어야 한다.
  static String isometricInPlace({required double holdSeconds}) {
    if (!holdSeconds.isFinite || holdSeconds <= 0) {
      throw ArgumentError.value(holdSeconds, 'holdSeconds');
    }
    return 'isometric,${_number(holdSeconds)}';
  }

  /// 외란(B 방식) 명령. 형식은 docs/shield_guard_resistance_design.md 3-4 (안)이며
  /// 펌웨어·젯슨에는 아직 없다. 시험 화면(lib/perturb_bench.dart)과 시뮬레이터만 쓴다.
  static String perturb(PerturbCommand command) => command.toLine();

  /// 진행 중인 외란을 내림 구간으로 끝낸다.
  static const String perturbOff = 'perturb,off';

  static const String reverseProm = 'dir';
  static const String stop = 'stop';
  static const String isometricStop = 'isom_stop';

  static bool usesInvertedAngle(String partCode) =>
      invertedAngleParts.contains(partCode);

  static double toMotorDegrees(String partCode, double uiDegrees) {
    if (!uiDegrees.isFinite) {
      throw ArgumentError.value(uiDegrees, 'uiDegrees');
    }
    return usesInvertedAngle(partCode) ? -uiDegrees : uiDegrees;
  }

  static double toUiDegrees(String partCode, double motorDegrees) {
    if (!motorDegrees.isFinite) {
      throw ArgumentError.value(motorDegrees, 'motorDegrees');
    }
    return usesInvertedAngle(partCode) ? -motorDegrees : motorDegrees;
  }

  static String prom({double? speedRadPerSec}) {
    if (speedRadPerSec == null) return 'prom';
    if (!speedRadPerSec.isFinite || speedRadPerSec <= 0) {
      throw ArgumentError.value(speedRadPerSec, 'speedRadPerSec');
    }
    return 'prom,${_number(speedRadPerSec)}';
  }

  static String cpm({
    required double minDegrees,
    required double maxDegrees,
    double? speedRadPerSec,
  }) {
    if (!minDegrees.isFinite ||
        !maxDegrees.isFinite ||
        minDegrees >= maxDegrees) {
      throw ArgumentError('CPM requires finite minDegrees < maxDegrees');
    }
    if (speedRadPerSec != null &&
        (!speedRadPerSec.isFinite || speedRadPerSec <= 0)) {
      throw ArgumentError.value(speedRadPerSec, 'speedRadPerSec');
    }
    final speed = speedRadPerSec == null ? '' : ',${_number(speedRadPerSec)}';
    return 'cpm,${_number(minDegrees)},${_number(maxDegrees)}$speed';
  }

  static String cpmForPart({
    required String partCode,
    required double minDegrees,
    required double maxDegrees,
    double? speedRadPerSec,
  }) {
    final first = toMotorDegrees(partCode, minDegrees);
    final second = toMotorDegrees(partCode, maxDegrees);
    return cpm(
      minDegrees: math.min(first, second),
      maxDegrees: math.max(first, second),
      speedRadPerSec: speedRadPerSec,
    );
  }

  static String isometric({
    required double targetDegrees,
    required double holdSeconds,
  }) {
    if (!targetDegrees.isFinite || !holdSeconds.isFinite || holdSeconds < 0) {
      throw ArgumentError('Invalid isometric settings');
    }
    return 'isometric,${_number(targetDegrees)},${_number(holdSeconds)}';
  }

  static String isometricForPart({
    required String partCode,
    required double targetDegrees,
    required double holdSeconds,
  }) =>
      isometric(
        targetDegrees: toMotorDegrees(partCode, targetDegrees),
        holdSeconds: holdSeconds,
      );

  static String isotonic({
    required double targetDegrees,
    required double resistanceKg,
  }) {
    if (!targetDegrees.isFinite || !resistanceKg.isFinite || resistanceKg < 0) {
      throw ArgumentError('Invalid isotonic settings');
    }
    return 'isotonic,${_number(targetDegrees)},${_number(resistanceKg)}';
  }

  static String isotonicForPart({
    required String partCode,
    required double targetDegrees,
    required double resistanceKg,
  }) =>
      isotonic(
        targetDegrees: toMotorDegrees(partCode, targetDegrees),
        resistanceKg: resistanceKg,
      );

  /// Motor speeds (rad/s) for UI speed levels 1 through 10.
  static const List<double> _speedRadPerSecByLevel = [
    0.05,
    0.140,
    0.227,
    0.314,
    0.401,
    0.489,
    0.576,
    0.663,
    0.750,
    0.838,
  ];

  static double speedLevelToRadPerSec(String level) {
    final value = int.tryParse(level);
    if (value == null || value < 1 || value > _speedRadPerSecByLevel.length) {
      throw ArgumentError.value(level, 'level', 'Expected 1 through 10');
    }
    return _speedRadPerSecByLevel[value - 1];
  }

  static String _number(double value) {
    if (value == value.roundToDouble()) return value.toInt().toString();
    return value
        .toStringAsFixed(6)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
}

/// 외란이 팔을 미는 방향 (환자가 힘줄 방향의 반대). 앱 각도 기준: up = 각도가 커지는 쪽.
enum PerturbDirection { up, down }

/// `perturb,방향,토크Nm,올림ms,유지ms[,허용밀림deg]` 한 줄.
/// 부호 변환은 하지 않는다. 방향 단어를 모터 부호로 바꾸는 일은 M7 한 곳에서만 한다.
class PerturbCommand {
  PerturbCommand({
    required this.direction,
    required this.torqueNm,
    required this.riseMs,
    required this.holdMs,
    this.allowedSlipDeg,
  }) {
    if (!torqueNm.isFinite || torqueNm < 0 || torqueNm > maxTorqueNm) {
      throw ArgumentError.value(torqueNm, 'torqueNm', '0~$maxTorqueNm Nm');
    }
    if (riseMs < minRiseMs || riseMs > maxRiseMs) {
      throw ArgumentError.value(riseMs, 'riseMs', '$minRiseMs~$maxRiseMs ms');
    }
    if (holdMs < 0 || holdMs > maxHoldMs) {
      throw ArgumentError.value(holdMs, 'holdMs', '0~$maxHoldMs ms');
    }
    final slip = allowedSlipDeg;
    if (slip != null &&
        (!slip.isFinite || slip < minSlipDeg || slip > maxSlipDeg)) {
      throw ArgumentError.value(slip, 'allowedSlipDeg', '$minSlipDeg~$maxSlipDeg°');
    }
  }

  /// 앱이 보낼 수 있는 상한. 펌웨어 절대 상한(안: 6 Nm)보다 낮게 둔다.
  static const double maxTorqueNm = 5.0;
  static const int minRiseMs = 100;
  static const int maxRiseMs = 1000;
  static const int maxHoldMs = 5000;
  static const double minSlipDeg = 1;
  static const double maxSlipDeg = 30;

  final PerturbDirection direction;
  final double torqueNm;
  final int riseMs;
  final int holdMs;
  final double? allowedSlipDeg;

  String toLine() {
    final slip = allowedSlipDeg == null
        ? ''
        : ',${RobotProtocol._number(allowedSlipDeg!)}';
    return 'perturb,${direction.name},${RobotProtocol._number(torqueNm)},'
        '$riseMs,$holdMs$slip';
  }

  /// [toLine] 형식을 해석한다. `perturb,off`나 형식·범위가 틀린 줄은 null.
  static PerturbCommand? tryParse(String line) {
    final parts = line.trim().split(',');
    if (parts.length < 5 || parts.length > 6 || parts[0] != 'perturb') {
      return null;
    }
    final direction = switch (parts[1]) {
      'up' => PerturbDirection.up,
      'down' => PerturbDirection.down,
      _ => null,
    };
    final torque = double.tryParse(parts[2]);
    final rise = int.tryParse(parts[3]);
    final hold = int.tryParse(parts[4]);
    final slip = parts.length == 6 ? double.tryParse(parts[5]) : null;
    if (direction == null ||
        torque == null ||
        rise == null ||
        hold == null ||
        (parts.length == 6 && slip == null)) {
      return null;
    }
    try {
      return PerturbCommand(
        direction: direction,
        torqueNm: torque,
        riseMs: rise,
        holdMs: hold,
        allowedSlipDeg: slip,
      );
    } on ArgumentError {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PerturbCommand && other.toLine() == toLine();

  @override
  int get hashCode => toLine().hashCode;
}

/// 펌웨어 외란 상태 기계의 단계. [fastRelease]는 위험 감지로 빠르게 끄는 중.
enum PerturbPhase { idle, rise, hold, fall, fastRelease }

/// 상태 패킷 관절 항목의 `"perturb"` (제안 형식, 펌웨어에는 아직 없음).
/// `{"phase":"hold","tau":-2.0,"tau_h":1.8,"reason":"slip"}` — tau, tau_h는 모터 기준 Nm.
class PerturbTelemetry {
  const PerturbTelemetry({
    required this.phase,
    required this.torqueNm,
    this.humanTorqueNm,
    this.reason,
  });

  final PerturbPhase phase;
  final double torqueNm;
  final double? humanTorqueNm;

  /// 마지막으로 끝나거나 거부된 이유 (예: done, off, slip, speed, limit, rejected_*).
  final String? reason;

  static const Map<String, PerturbPhase> _phases = {
    'idle': PerturbPhase.idle,
    'rise': PerturbPhase.rise,
    'hold': PerturbPhase.hold,
    'fall': PerturbPhase.fall,
    'release': PerturbPhase.fastRelease,
  };

  static String phaseName(PerturbPhase phase) =>
      _phases.entries.firstWhere((e) => e.value == phase).key;

  static PerturbTelemetry? fromJson(Object? value) {
    if (value is! Map) return null;
    final phase = _phases[value['phase']];
    final torque = _asFiniteDouble(value['tau']);
    if (phase == null || torque == null) return null;
    final reason = value['reason'];
    return PerturbTelemetry(
      phase: phase,
      torqueNm: torque,
      humanTorqueNm: _asFiniteDouble(value['tau_h']),
      reason: reason is String ? reason : null,
    );
  }
}

class JointTelemetry {
  const JointTelemetry({
    required this.id,
    required this.online,
    required this.positionRad,
    required this.velocityRadPerSec,
    required this.commandedTorqueNm,
    required this.measuredTorqueNm,
    this.isometric,
    this.perturb,
  });

  final int id;
  final bool online;
  final double positionRad;
  final double velocityRadPerSec;
  final double commandedTorqueNm;
  final double measuredTorqueNm;
  final IsometricTelemetry? isometric;
  final PerturbTelemetry? perturb;

  /// 값이 모두 같은지 (브리지가 같은 상태를 다시 보냈는지 가릴 때 쓴다).
  bool hasSameValuesAs(JointTelemetry other) =>
      id == other.id &&
      online == other.online &&
      positionRad == other.positionRad &&
      velocityRadPerSec == other.velocityRadPerSec &&
      commandedTorqueNm == other.commandedTorqueNm &&
      measuredTorqueNm == other.measuredTorqueNm;

  double get positionDegrees => positionRad * 180.0 / math.pi;
  double get velocityDegreesPerSec => velocityRadPerSec * 180.0 / math.pi;

  static JointTelemetry? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = _asInt(value['id']);
    final position = _asFiniteDouble(value['pos']);
    final velocity = _asFiniteDouble(value['vel']);
    final commandedTorque = _asFiniteDouble(value['tau_cmd']);
    final measuredTorque = _asFiniteDouble(value['tau_meas']);
    if (id == null ||
        position == null ||
        velocity == null ||
        commandedTorque == null ||
        measuredTorque == null) {
      return null;
    }
    return JointTelemetry(
      id: id,
      online: _asInt(value['online']) == 1,
      positionRad: position,
      velocityRadPerSec: velocity,
      commandedTorqueNm: commandedTorque,
      measuredTorqueNm: measuredTorque,
      isometric: IsometricTelemetry.fromJson(value['isometric']),
      perturb: PerturbTelemetry.fromJson(value['perturb']),
    );
  }
}

enum IsometricPhase { idle, moving, holding, resting, completed }

class IsometricTelemetry {
  const IsometricTelemetry({
    required this.phase,
    required this.rep,
    required this.totalReps,
    required this.remainingMs,
  });

  final IsometricPhase phase;
  final int rep;
  final int totalReps;
  final int remainingMs;

  static IsometricTelemetry? fromJson(Object? value) {
    if (value is! Map) return null;
    final phase = switch (value['phase']) {
      'idle' => IsometricPhase.idle,
      'moving' => IsometricPhase.moving,
      'holding' => IsometricPhase.holding,
      'resting' => IsometricPhase.resting,
      'completed' => IsometricPhase.completed,
      _ => null,
    };
    final rep = _asInt(value['rep']);
    final totalReps = _asInt(value['total_reps']);
    final remainingMs = _asInt(value['remaining_ms']);
    if (phase == null ||
        rep == null ||
        totalReps == null ||
        remainingMs == null ||
        rep < 0 ||
        totalReps < 0 ||
        remainingMs < 0) {
      return null;
    }
    return IsometricTelemetry(
      phase: phase,
      rep: rep,
      totalReps: totalReps,
      remainingMs: remainingMs,
    );
  }
}

class RobotTelemetryFrame {
  RobotTelemetryFrame({
    required this.arm,
    required this.joints,
    required this.receivedAt,
  });

  final String arm;
  final List<JointTelemetry> joints;
  final DateTime receivedAt;

  static RobotTelemetryFrame? tryParse(String line) {
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map ||
          decoded['arm'] is! String ||
          decoded['state'] is! List) {
        return null;
      }
      final joints = (decoded['state'] as List)
          .map(JointTelemetry.fromJson)
          .whereType<JointTelemetry>()
          .toList(growable: false);
      if (joints.isEmpty) return null;
      return RobotTelemetryFrame(
        arm: decoded['arm'] as String,
        joints: joints,
        receivedAt: DateTime.now(),
      );
    } on FormatException {
      return null;
    }
  }

  /// 모든 관절 값이 [other]와 같은지. 실제 장치 값은 잡음 때문에 매번 조금씩 달라진다.
  bool hasSameValuesAs(RobotTelemetryFrame other) {
    if (arm != other.arm || joints.length != other.joints.length) return false;
    for (var i = 0; i < joints.length; i++) {
      if (!joints[i].hasSameValuesAs(other.joints[i])) return false;
    }
    return true;
  }

  JointTelemetry? jointForPart(String? partCode) {
    if (partCode == null) return null;
    final expectedArm = partCode.startsWith('l') ? 'LEFT' : 'RIGHT';
    if (arm != expectedArm) return null;
    final id = RobotProtocol.jointIds[partCode];
    if (id == null) return null;
    for (final joint in joints) {
      if (joint.id == id) return joint;
    }
    return null;
  }

  /// 온라인인 모든 관절이 시작자세 ±[RobotProtocol.postureToleranceRad] 안에 있는지.
  /// 선택 관절이 오프라인이면 false. 멈췄는지는 [isStillAtStartPosture]가 여러 프레임으로 본다.
  bool isNearStartPosture(String partCode) {
    final selected = jointForPart(partCode);
    if (selected == null || !selected.online) return false;
    final target = RobotProtocol.startPostureDegrees(partCode);
    for (final joint in joints) {
      if (!joint.online || joint.id < 0 || joint.id >= target.length) continue;
      final targetRad = target[joint.id] * math.pi / 180.0;
      if ((joint.positionRad - targetRad).abs() > RobotProtocol.postureToleranceRad) {
        return false;
      }
    }
    return true;
  }

  /// 호밍이 끝났는지: [frames](판정 구간, 시간순)가 모두 [isNearStartPosture]이고,
  /// 그동안 관절마다 위치 변화폭이 [RobotProtocol.postureStillSpreadRad] 이하.
  static bool isStillAtStartPosture(
      List<RobotTelemetryFrame> frames, String partCode) {
    if (frames.isEmpty) return false;
    final lo = <int, double>{}, hi = <int, double>{};
    for (final frame in frames) {
      if (!frame.isNearStartPosture(partCode)) return false;
      for (final joint in frame.joints) {
        if (!joint.online) continue;
        final p = joint.positionRad;
        lo[joint.id] = math.min(lo[joint.id] ?? p, p);
        hi[joint.id] = math.max(hi[joint.id] ?? p, p);
      }
    }
    for (final id in lo.keys) {
      if (hi[id]! - lo[id]! > RobotProtocol.postureStillSpreadRad) return false;
    }
    return true;
  }
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return null;
}

double? _asFiniteDouble(Object? value) {
  if (value is! num) return null;
  final result = value.toDouble();
  return result.isFinite ? result : null;
}

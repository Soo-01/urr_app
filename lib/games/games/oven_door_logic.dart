import '../game_base.dart';

/// ============================================================================
/// [E3] 오븐 문 열기 — 게임 규칙
/// 순수 Dart (Flame·Flutter import 금지) → flutter test로 기기 없이 검증한다.
/// 설계: docs/superpowers/specs/2026-09-29-oven-door-design.md
/// ============================================================================

/// 오븐에 넣는 음식. 지금은 바게트 하나지만, 같은 형식으로 항목을 만들어
/// OvenParams.fromConfig(food:)에 넘기면 다른 음식으로 바꿀 수 있다.
class OvenFood {
  /// 에셋 파일 이름에 쓴다: assets/images/oven_door/food_<id>.png
  final String id;

  /// 화면에 보이는 이름.
  final String label;

  /// 레벨 1~5에서 음식 하나의 길이(m). 꺼낼 때 이만큼 길게 나온다.
  final List<double> lengthByLevel;

  const OvenFood({required this.id, required this.label, required this.lengthByLevel});

  double lengthAt(int level) => lengthByLevel[level.clamp(1, lengthByLevel.length) - 1];
}

class OvenFoods {
  OvenFoods._();

  static const baguette = OvenFood(
    id: 'baguette',
    label: '바게트',
    lengthByLevel: [0.6, 0.9, 1.2, 1.6, 2.0],
  );
}

/// 어느 팔로 하는지. 화면의 문·장갑을 좌우로 뒤집는 데 쓴다.
enum ArmSide { left, right }

ArmSide armSideFor(String bodyPart) => bodyPart.startsWith('l') ? ArmSide.left : ArmSide.right;

/// 규칙 상수. 실기기 QA에서 이 값들을 조정한다.
class OvenRules {
  OvenRules._();

  /// 반복 횟수를 셀 때 쓰는 열림/닫힘 히스테리시스.
  static const double openAt = 0.18;
  static const double closeAt = 0.12;

  /// 손떨림 유예. 요구 열림 밑으로 내려가도 이 시간 안에 되돌아오면 이어진다.
  static const double graceTime = 0.3;

  static const double bakeTime = 8.0; // 굽는 시간(휴식)
  /// 넣은 뒤 본인이 문을 이만큼 닫아야(열림 미만) 굽기가 시작된다.
  static const double closedBelow = 0.15;

  /// 이 시간 안에 문을 못 닫으면 저절로 닫히고 굽기로 넘어간다(경직·센서 드리프트 대비).
  static const double autoCloseTimeout = 10.0;
  static const double resultTime = 2.0; // 결과 연출
  static const double maxSessionSeconds = 480; // 8분

  static const int insertScore = 50;
  static const int takeScore = 100;
  static const int speedBonusMax = 50;

  static const double maxResistanceKg = 3.0;
}

/// GameConfig와 치료사가 고른 저항에서 뽑아낸 수치 (스펙 6장).
class OvenParams {
  final OvenFood food;

  /// 이번 레벨의 음식 하나 길이(m).
  final double loafLength;

  /// 음식이 들어갈 만큼 열어야 하는 문 열림 비율 (0~1).
  final double requiredOpen;

  /// 그만큼 열고 버텨야 하는 시간(초).
  final double holdTime;

  /// 벨이 울린 뒤 음식이 타기까지의 시간(초).
  final double takeOutWindow;

  final int foodGoal;
  final double resistanceKg;

  const OvenParams({
    required this.food,
    required this.loafLength,
    required this.requiredOpen,
    required this.holdTime,
    required this.takeOutWindow,
    required this.foodGoal,
    required this.resistanceKg,
  });

  factory OvenParams.fromConfig(GameConfig config,
      {double resistanceKg = 0, OvenFood food = OvenFoods.baguette}) {
    final level = config.difficultyLevel.clamp(1, 5);
    const required = {1: 0.35, 2: 0.45, 3: 0.55, 4: 0.70, 5: 0.85};
    const hold = {1: 1.0, 2: 1.5, 3: 2.0, 4: 2.5, 5: 3.0};
    const window = {1: 16.0, 2: 14.0, 3: 12.0, 4: 10.0, 5: 8.0};
    const goal = {1: 4, 2: 5, 3: 6, 4: 7, 5: 8};

    // 저항은 4단계 이상, 그리고 바깥돌림 관절(좌우 ShoulderRo)에서만 건다. 다른 관절(예: 90°로
    // 고정해야 할 팔꿈치)에 힘이 걸리면 안 된다.
    final allowed = config.canUseResistance && config.bodyPart.endsWith('ShoulderRo')
        ? resistanceKg
        : 0.0;
    return OvenParams(
      food: food,
      loafLength: food.lengthAt(level),
      requiredOpen: required[level]!,
      holdTime: hold[level]!,
      takeOutWindow: window[level]!,
      foodGoal: goal[level]!,
      resistanceKg: allowed.clamp(0.0, OvenRules.maxResistanceKg).toDouble(),
    );
  }
}

/// 화면에 알리는 이벤트. name은 AngleRecord.event에 그대로 기록한다.
class OvenEvent {
  final String name;
  const OvenEvent(this.name);
}

enum OvenPhase {
  inserting, // 문을 열고 버텨 음식을 넣는 중
  closing, // 넣기 완료 → 문이 닫히길 기다림
  baking, // 굽는 중 (팔을 내리고 휴식)
  takingOut, // 벨이 울린 뒤 꺼내는 중
  result, // 결과 연출
  finished,
}

enum FoodOutcome { done, dropped, burnt }

/// 모터 저항을 걸어야 하는 때. 문을 열고 버티는 단계에서만 걸고, 쉬는 시간·결과
/// 연출·일시정지에는 끈다.
bool resistanceWanted(OvenPhase phase, {required bool paused}) =>
    !paused && (phase == OvenPhase.inserting || phase == OvenPhase.takingOut);

/// 한 판의 진행 상태. 화면은 매 프레임 update(dt, door)를 부르고 이벤트로 연출한다.
class OvenSession {
  final OvenParams params;

  OvenSession(this.params);

  OvenPhase _phase = OvenPhase.inserting;
  double _phaseTime = 0;
  double _elapsed = 0;
  double _door = 0;
  bool _doorOpen = false;
  double _progress = 0; // 유지 진행 0~1
  double _grace = 0; // 요구 열림 아래로 내려간 시간
  int _foodsDone = 0;
  int _score = 0;
  int _reps = 0;
  int _hits = 0;
  int _misses = 0;
  FoodOutcome? _lastOutcome;
  final List<FoodOutcome> _shelf = [];
  double _breadLength = 0;

  OvenPhase get phase => _phase;
  double get phaseTime => _phaseTime;
  double get holdProgress => _progress;
  double get door => _door;
  bool get doorOpen => _doorOpen;
  double get bakeRemaining => _phase == OvenPhase.baking
      ? (OvenRules.bakeTime - _phaseTime).clamp(0.0, OvenRules.bakeTime)
      : 0;
  double get windowRemaining => _phase == OvenPhase.takingOut
      ? (params.takeOutWindow - _phaseTime).clamp(0.0, params.takeOutWindow)
      : 0;
  int get foodsDone => _foodsDone;
  int get score => _score;
  int get reps => _reps;
  int get hits => _hits;
  int get misses => _misses;
  double get elapsed => _elapsed;
  FoodOutcome? get lastOutcome => _lastOutcome;
  List<FoodOutcome> get shelf => List.unmodifiable(_shelf);

  /// 완성해 꺼낸 음식 길이의 합(m). 떨어뜨리거나 탄 것은 넣지 않는다.
  double get breadLength => _breadLength;

  /// 목표 개수를 모두 완성했을 때의 길이(m).
  double get breadGoal => params.foodGoal * params.loafLength;
  bool get isFinished => _phase == OvenPhase.finished;
  double get accuracy => (_hits + _misses) == 0 ? 0 : _hits / (_hits + _misses);

  int get maxPossibleScore =>
      params.foodGoal *
      (OvenRules.insertScore + OvenRules.takeScore + OvenRules.speedBonusMax);

  /// door = 문 열림 0~1. 이번 프레임에 생긴 이벤트를 돌려준다.
  List<OvenEvent> update(double dt, double door) {
    final events = <OvenEvent>[];
    if (_phase == OvenPhase.finished) return events;

    _door = door.isFinite ? door.clamp(0.0, 1.0) : 0.0;
    _elapsed += dt;
    _phaseTime += dt;
    _updateDoorState(events);

    switch (_phase) {
      case OvenPhase.inserting:
        _hold(dt, events, onDone: () {
          _hits++;
          _score += OvenRules.insertScore;
          events.add(const OvenEvent('insert_done'));
          _enter(OvenPhase.closing);
        });
      case OvenPhase.closing:
        // 본인이 문을 닫으면 굽기 시작. 못 닫으면 정해진 시간 뒤 저절로 닫는다.
        if (_door < OvenRules.closedBelow) {
          _enter(OvenPhase.baking);
        } else if (_phaseTime >= OvenRules.autoCloseTimeout) {
          // 큰 dt로 넘긴 시간은 굽기로 이월해 같은 프레임에 이어 간다.
          final overshoot = _phaseTime - OvenRules.autoCloseTimeout;
          events.add(const OvenEvent('auto_close'));
          _enter(OvenPhase.baking);
          _phaseTime = overshoot;
          _bake(events);
        }
      case OvenPhase.baking:
        _bake(events);
      case OvenPhase.takingOut:
        _takeOut(dt, events);
      case OvenPhase.result:
        if (_phaseTime >= OvenRules.resultTime) _nextFood();
      case OvenPhase.finished:
        break;
    }

    if (_phase != OvenPhase.finished && _elapsed >= OvenRules.maxSessionSeconds) {
      _enter(OvenPhase.finished);
    }
    return events;
  }

  void _bake(List<OvenEvent> events) {
    if (_phaseTime < OvenRules.bakeTime) return;
    // 큰 dt로 굽는 시간을 한참 넘겨 들어올 수 있다. 넘긴 만큼을 꺼내기
    // 단계의 경과 시간으로 넘겨야 같은 프레임에 탐 판정까지 난다.
    final overshoot = _phaseTime - OvenRules.bakeTime;
    events.add(const OvenEvent('bell'));
    _enter(OvenPhase.takingOut);
    _phaseTime = overshoot;
    // 벨이 울린 프레임에도 이미 열려 있으면 바로 유지를 시작한다.
    _takeOut(0, events);
  }

  void _enter(OvenPhase phase) {
    _phase = phase;
    _phaseTime = 0;
    _progress = 0;
    _grace = 0;
  }

  void _updateDoorState(List<OvenEvent> events) {
    if (!_doorOpen && _door >= OvenRules.openAt) {
      _doorOpen = true;
      events.add(const OvenEvent('door_open'));
    } else if (_doorOpen && _door < OvenRules.closeAt) {
      _doorOpen = false;
      _reps++;
      events.add(const OvenEvent('door_close'));
    }
  }

  /// 유지 진행. 요구 열림 아래로 내려가면 유예 시간을 재고, 넘기면 음식을 떨어뜨린다.
  void _hold(double dt, List<OvenEvent> events, {required void Function() onDone}) {
    if (_door >= params.requiredOpen) {
      _grace = 0;
      _progress += dt / params.holdTime;
      if (_progress >= 1.0) {
        _progress = 1.0;
        onDone();
      }
      return;
    }
    if (_progress <= 0) return; // 아직 시작하지 않았다
    _grace += dt;
    if (_grace > OvenRules.graceTime) {
      _misses++;
      events.add(const OvenEvent('drop'));
      _finishFood(FoodOutcome.dropped);
    }
  }

  void _takeOut(double dt, List<OvenEvent> events) {
    if (_phase != OvenPhase.takingOut) return;
    _hold(dt, events, onDone: () {
      final remaining =
          (params.takeOutWindow - _phaseTime).clamp(0.0, params.takeOutWindow);
      _hits++;
      _score += OvenRules.takeScore +
          (OvenRules.speedBonusMax * remaining / params.takeOutWindow).round();
      events.add(const OvenEvent('take_done'));
      _shelf.add(FoodOutcome.done);
      _breadLength += params.loafLength;
      _finishFood(FoodOutcome.done);
    });
    if (_phase == OvenPhase.takingOut && _phaseTime >= params.takeOutWindow) {
      _misses++;
      events.add(const OvenEvent('burnt'));
      _finishFood(FoodOutcome.burnt);
    }
  }

  void _finishFood(FoodOutcome outcome) {
    _lastOutcome = outcome;
    _foodsDone++;
    _enter(OvenPhase.result);
  }

  void _nextFood() {
    if (_foodsDone >= params.foodGoal) {
      _enter(OvenPhase.finished);
      return;
    }
    _enter(OvenPhase.inserting);
  }
}

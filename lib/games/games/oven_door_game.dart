import 'dart:async';
import 'dart:math';

import 'package:flame/game.dart';
import 'package:flutter/material.dart';

import '../../bluetooth.dart';
import '../../generated/l10n.dart';
import '../game_base.dart';
import '../game_motor_controller.dart';
import '../game_result_screen.dart';
import 'oven_door_logic.dart';

/// ============================================================================
/// [E3] 오븐 문 열기 — 화면
/// 관절: 오른쪽 어깨 바깥돌림 (rShoulderRo), 팔꿈치 90°
/// 문은 왼쪽 경첩, 오른쪽으로 열린다 — 오른팔 바깥돌림에서 손이 가는 방향과 같다.
/// 규칙은 oven_door_logic.dart, 설계는 docs/superpowers/specs/2026-09-29-oven-door-design.md
/// Phase 1: 스프라이트 없이 Canvas 도형 (좌표는 1600×900 기준)
/// ============================================================================

const _ink = Color(0xFF3B2A1A);
const _cream = Color(0xFFFFF7E6);
const _creamDeep = Color(0xFFFFE2B0);
const _wood = Color(0xFFC68B59);
const _metal = Color(0xFF90A4AE);
const _good = Color(0xFF2E7D32);
const _warn = Color(0xFFE64A19);

const _designW = 1600.0;
const _designH = 900.0;
const _ovenRect = Rect.fromLTWH(420, 180, 520, 520); // 오븐 몸체
const _hinge = Offset(420, 440); // 문 경첩 (왼쪽 가운데)
const _doorLen = 520.0; // 문 길이 (열리면 오른쪽으로 뻗는다)

Paint _outline(double width) => Paint()
  ..color = _ink
  ..style = PaintingStyle.stroke
  ..strokeWidth = width;

void _text(Canvas c, String t, Offset at, double fontSize, Color color,
    {bool center = false, bool bold = false, Color? outline}) {
  TextPainter painter(TextStyle style) =>
      TextPainter(text: TextSpan(text: t, style: style), textDirection: TextDirection.ltr)
        ..layout();
  final weight = bold ? FontWeight.bold : FontWeight.normal;
  final fill = painter(TextStyle(fontSize: fontSize, color: color, fontWeight: weight));
  final origin = at - Offset(center ? fill.width / 2 : 0, fill.height / 2);
  if (outline != null) {
    painter(TextStyle(
      fontSize: fontSize,
      fontWeight: weight,
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = outline,
    )).paint(c, origin);
  }
  fill.paint(c, origin);
}

/// 각도가 들어올 때마다 onData를 부른다. 모터 워치독은 수신이 3초 끊기면 모터를
/// 멈추므로, 저항을 쓰는 게임은 수신할 때마다 알려야 한다.
Stream<double> withHeartbeat(Stream<double> source, void Function() onData) =>
    source.map((a) {
      onData();
      return a;
    });

class _Popup {
  final String text;
  final Color color;
  double life = 0;
  _Popup(this.text, this.color);
}

class OvenDoorFlameGame extends FlameGame {
  final Stream<double>? rawAngleStream;
  final GameConfig config;
  final double resistanceKg;
  final bool showElbowGuide;
  final void Function(GameResult) onGameEnd;

  /// 저항을 걸어야 할 때 true, 풀어야 할 때 false로 한 번씩 불린다.
  final void Function(bool active)? onResistanceChanged;

  late final OvenSession session;
  StreamSubscription<double>? _sub;

  double _raw = 0;
  double _p = 0; // 정규화 위치 (0 = 안쪽 끝, 1 = 바깥 끝)
  double _countdown = 3.0;
  bool _started = false;
  bool userPaused = false; // FlameGame.paused와 겹치지 않게 별도 이름을 쓴다
  bool _ended = false;
  double _recordClock = 0;
  final List<AngleRecord> _history = [];
  final List<_Popup> _popups = [];
  bool _resistanceOn = false;

  OvenDoorFlameGame({
    this.rawAngleStream,
    required this.config,
    required this.onGameEnd,
    this.resistanceKg = 0,
    this.showElbowGuide = false,
    this.onResistanceChanged,
  });

  @override
  Color backgroundColor() => _cream;

  /// 문 열림 = clamp(p / romRatio) — 회복 단계가 낮으면 적게 돌려도 활짝 열린다.
  double get doorOpen => (_p / config.romRatio).clamp(0.0, 1.0);

  @override
  Future<void> onLoad() async {
    session = OvenSession(OvenParams.fromConfig(config, resistanceKg: resistanceKg));
    _sub = rawAngleStream?.listen((a) {
      _raw = a;
      _p = config.normalizer.normalize(a);
    });
  }

  void setSimPosition(double v) {
    _p = v.clamp(0.0, 1.0);
    _raw = config.normalizer.denormalize(_p);
  }

  void togglePause() {
    userPaused = !userPaused;
    if (isLoaded) _syncResistance();
  }

  /// 넣기·꺼내기 단계에서만 저항을 건다. 카운트다운·쉬는 시간·결과·일시정지에는 푼다.
  void _syncResistance() {
    final wanted =
        _started && !_ended && resistanceWanted(session.phase, paused: userPaused);
    if (wanted == _resistanceOn) return;
    _resistanceOn = wanted;
    onResistanceChanged?.call(wanted);
  }

  @override
  void update(double dt) {
    super.update(dt);
    if (!isLoaded || _ended || userPaused) return;
    for (final p in _popups) {
      p.life += dt;
    }
    _popups.removeWhere((p) => p.life > 1.4);

    if (!_started) {
      _countdown -= dt;
      if (_countdown <= 0) _started = true;
      return;
    }
    final events = session.update(dt, doorOpen);
    for (final e in events) {
      _onEvent(e);
    }
    _record(dt, events);
    _syncResistance();
    if (session.isFinished) endGame();
  }

  void _onEvent(OvenEvent e) {
    switch (e.name) {
      case 'insert_done':
        _popups.add(_Popup('들어갔어요!', _good));
      case 'bell':
        _popups.add(_Popup('딩동! 다 됐어요', _good));
      case 'take_done':
        _popups.add(_Popup('맛있게 구워졌어요!', _good));
      case 'drop':
        _popups.add(_Popup('앗, 떨어졌어요', _warn));
      case 'burnt':
        _popups.add(_Popup('탔어요', _warn));
    }
  }

  void _record(double dt, List<OvenEvent> events) {
    _recordClock += dt;
    if (_recordClock < 0.05 && events.isEmpty) return;
    _recordClock = 0;
    _history.add(AngleRecord(
      timestampMs: (session.elapsed * 1000).round(),
      rawAngle: _raw,
      normalizedPosition: _p,
      targetPosition: session.params.requiredOpen,
      event: events.map((e) => e.name).join('|'),
    ));
  }

  void endGame() {
    if (_ended || !isLoaded) return;
    _ended = true;
    _sub?.cancel();
    onGameEnd(GameResult(
      gameId: 'oven_door',
      score: session.score,
      maxPossibleScore: session.maxPossibleScore,
      accuracy: session.accuracy,
      duration: Duration(milliseconds: (session.elapsed * 1000).round()),
      difficultyLevel: config.difficultyLevel,
      bodyPart: config.bodyPart,
      timestamp: DateTime.now(),
      calibrationMin: config.normalizer.minAngle,
      calibrationMax: config.normalizer.maxAngle,
      hits: session.hits,
      misses: session.misses,
      angleHistory: List.unmodifiable(_history),
    ));
  }

  @override
  void onRemove() {
    _sub?.cancel();
    super.onRemove();
  }

  @override
  void render(Canvas canvas) {
    super.render(canvas);
    if (!isLoaded) return;
    final s = min(size.x / _designW, size.y / _designH);
    canvas.save();
    canvas.translate((size.x - _designW * s) / 2, (size.y - _designH * s) / 2);
    canvas.scale(s);

    _drawBackground(canvas);
    _drawShelf(canvas);
    _drawOvenBody(canvas);
    _drawFood(canvas);
    _drawDoor(canvas);
    _drawTopView(canvas);
    _drawHoldBar(canvas);
    _drawHud(canvas);
    _drawGuide(canvas);
    for (final p in _popups) {
      final a = (1 - p.life / 1.4).clamp(0.0, 1.0);
      _text(canvas, p.text, Offset(1180, 760 - 30 * p.life), 36, p.color.withValues(alpha: a),
          center: true, bold: true, outline: Colors.white.withValues(alpha: a));
    }
    if (showElbowGuide) {
      final banner =
          RRect.fromRectAndRadius(const Rect.fromLTWH(40, 96, 520, 46), const Radius.circular(23));
      canvas.drawRRect(banner, Paint()..color = Colors.white.withValues(alpha: 0.9));
      canvas.drawRRect(banner, _outline(4));
      _text(canvas, '팔꿈치를 90°로 굽힌 채 유지해 주세요', const Offset(300, 119), 22, _ink,
          center: true, bold: true);
    }
    if (userPaused) _drawOverlay(canvas, '일시정지', null);
    if (!_started) {
      _drawOverlay(canvas, '${_countdown.ceil().clamp(1, 3)}', '문 손잡이를 잡고 준비하세요!');
    }
    canvas.restore();
  }

  void _drawBackground(Canvas c) {
    const rect = Rect.fromLTWH(0, 0, _designW, _designH);
    c.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_cream, _creamDeep],
          ).createShader(rect));
    c.drawRect(const Rect.fromLTWH(0, 820, _designW, 80), Paint()..color = _wood);
    c.drawLine(const Offset(0, 820), const Offset(_designW, 820), _outline(6));
  }

  void _drawShelf(Canvas c) {
    const plank = Rect.fromLTWH(1080, 620, 440, 20);
    c.drawRect(plank, Paint()..color = _wood);
    c.drawRect(plank, _outline(5));
    _text(c, '완성한 음식', const Offset(1080, 670), 24, const Color(0xFF6D4C41));
    for (var i = 0; i < session.shelf.length && i < 8; i++) {
      _drawFoodShape(c, Offset(1110 + (i % 4) * 100.0, 588 - (i ~/ 4) * 120.0), 0.7, false);
    }
  }

  void _drawOvenBody(Canvas c) {
    c.drawRRect(
        RRect.fromRectAndRadius(_ovenRect, const Radius.circular(20)), Paint()..color = _metal);
    c.drawRRect(RRect.fromRectAndRadius(_ovenRect, const Radius.circular(20)), _outline(7));
    // 오븐 속 (문이 열릴수록 밝아진다)
    final inner = _ovenRect.deflate(40);
    final glow = Color.lerp(const Color(0xFF3E2723), const Color(0xFFFFB300), doorOpen)!;
    c.drawRect(inner, Paint()..color = glow);
    c.drawRect(inner, _outline(5));
    // 굽는 시간 / 꺼내기 남은 시간
    final baking = session.phase == OvenPhase.baking;
    final taking = session.phase == OvenPhase.takingOut;
    final label = baking
        ? '굽는 중 ${session.bakeRemaining.ceil()}초'
        : (taking ? '꺼내세요 ${session.windowRemaining.ceil()}초' : '');
    if (label.isNotEmpty) {
      _text(c, label, Offset(_ovenRect.center.dx, _ovenRect.top - 40), 34,
          taking && session.windowRemaining < 4 ? _warn : _ink,
          center: true, bold: true);
    }
  }

  void _drawFood(Canvas c) {
    final inner = _ovenRect.deflate(40);
    final phase = session.phase;
    if (phase == OvenPhase.inserting) {
      // 트레이가 진행도만큼 안으로 들어간다
      final x = inner.right - (inner.width - 60) * session.holdProgress;
      _drawFoodShape(c, Offset(x, inner.center.dy), 1.0, false);
    } else if (phase == OvenPhase.closing || phase == OvenPhase.baking) {
      _drawFoodShape(c, inner.center, 1.0, false);
    } else if (phase == OvenPhase.takingOut) {
      final x = inner.center.dx + (inner.width * 0.5 + 60) * session.holdProgress;
      _drawFoodShape(c, Offset(x, inner.center.dy), 1.0, true);
    } else if (phase == OvenPhase.result) {
      final outcome = session.lastOutcome;
      if (outcome == FoodOutcome.dropped) {
        final t = (session.phaseTime / OvenRules.resultTime).clamp(0.0, 1.0);
        _drawFoodShape(c, Offset(inner.right + 80 + 120 * t, 780), 1.0, false);
      } else if (outcome == FoodOutcome.burnt) {
        _drawFoodShape(c, inner.center, 1.0, false, burnt: true);
      }
    }
  }

  void _drawFoodShape(Canvas c, Offset at, double scale, bool hot, {bool burnt = false}) {
    final size = 90.0 * scale * (0.6 + 0.5 * session.params.requiredOpen);
    final color = burnt ? const Color(0xFF212121) : const Color(0xFFD7A15C);
    final rect = Rect.fromCenter(center: at, width: size, height: size * 0.7);
    c.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(size * 0.2)), Paint()..color = color);
    c.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(size * 0.2)), _outline(5));
    if (hot && !burnt) {
      for (var i = 0; i < 3; i++) {
        final x = at.dx - size * 0.25 + i * size * 0.25;
        c.drawLine(
            Offset(x, rect.top - 10),
            Offset(x + 8, rect.top - 36),
            Paint()
              ..color = Colors.white70
              ..strokeWidth = 4
              ..strokeCap = StrokeCap.round);
      }
    }
  }

  /// 문: 왼쪽 경첩에서 오른쪽으로 열린다. 열릴수록 앞쪽(아래)으로 기운다.
  void _drawDoor(Canvas c) {
    final angle = doorOpen * pi / 2.2; // 0 = 닫힘, 최대 약 82°
    c.save();
    c.translate(_hinge.dx, _hinge.dy);
    c.rotate(angle * 0.45); // 정면 기준 기울기
    final door = Rect.fromLTWH(0, -_doorLen / 2, _doorLen * (1 - 0.35 * doorOpen), _doorLen);
    c.drawRRect(RRect.fromRectAndRadius(door, const Radius.circular(16)),
        Paint()..color = const Color(0xFFCFD8DC));
    c.drawRRect(RRect.fromRectAndRadius(door, const Radius.circular(16)), _outline(7));
    // 유리창
    final glass = door.deflate(50);
    if (glass.width > 20) {
      c.drawRRect(RRect.fromRectAndRadius(glass, const Radius.circular(10)),
          Paint()..color = const Color(0x553E2723));
      c.drawRRect(RRect.fromRectAndRadius(glass, const Radius.circular(10)), _outline(4));
    }
    // 손잡이
    c.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(door.right - 26, -40, 16, 80), const Radius.circular(8)),
        Paint()..color = _metal);
    c.restore();
  }

  /// 위에서 본 평면도 — 문이 얼마나 열렸고 얼마나 더 열어야 하는지 보여 준다.
  void _drawTopView(Canvas c) {
    const center = Offset(230, 300);
    const r = 130.0;
    c.drawArc(Rect.fromCircle(center: center, radius: r), 0, pi / 2, true,
        Paint()..color = Colors.white.withValues(alpha: 0.6));
    c.drawArc(Rect.fromCircle(center: center, radius: r), 0, pi / 2, true, _outline(4));
    // 요구 열림 표시
    final needAngle = session.params.requiredOpen * pi / 2;
    c.drawLine(
        center,
        center + Offset(cos(needAngle), sin(needAngle)) * r,
        Paint()
          ..color = _warn
          ..strokeWidth = 6);
    _text(c, '여기까지', center + Offset(cos(needAngle), sin(needAngle)) * (r + 50), 22, _warn,
        center: true, bold: true);
    // 현재 문
    final now = doorOpen * pi / 2;
    c.drawLine(
        center,
        center + Offset(cos(now), sin(now)) * r,
        Paint()
          ..color = _ink
          ..strokeWidth = 12
          ..strokeCap = StrokeCap.round);
    _text(c, '위에서 본 문', const Offset(230, 190), 24, _ink, center: true);
  }

  void _drawHoldBar(Canvas c) {
    final phase = session.phase;
    if (phase != OvenPhase.inserting && phase != OvenPhase.takingOut) return;
    const bar = Rect.fromLTWH(980, 200, 44, 420);
    c.drawRRect(RRect.fromRectAndRadius(bar, const Radius.circular(22)),
        Paint()..color = Colors.white);
    final h = bar.height * session.holdProgress;
    if (h > 0) {
      c.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTRB(bar.left, bar.bottom - h, bar.right, bar.bottom),
              const Radius.circular(22)),
          Paint()..color = _good);
    }
    c.drawRRect(RRect.fromRectAndRadius(bar, const Radius.circular(22)), _outline(5));
    _text(c, '버티기', const Offset(1002, 170), 24, _ink, center: true);
  }

  void _drawHud(Canvas c) {
    _text(c, '${session.params.food.label} ${session.foodsDone}/${session.params.foodGoal}',
        const Offset(40, 56), 44, _ink,
        bold: true);
    if (session.params.resistanceKg > 0) {
      _text(c, '저항 ${session.params.resistanceKg.toStringAsFixed(0)}kg', const Offset(1400, 56),
          30, _ink);
    }
  }

  void _drawGuide(Canvas c) {
    final String text;
    switch (session.phase) {
      case OvenPhase.inserting:
        text = session.holdProgress > 0 ? '그대로 잡고 계세요' : '문을 활짝 열어 주세요';
      case OvenPhase.closing:
        text = '문을 닫아 주세요';
      case OvenPhase.baking:
        text = '팔을 내리고 쉬세요';
      case OvenPhase.takingOut:
        text = '다 됐어요! 문을 열고 꺼내세요';
      default:
        text = '';
    }
    if (text.isEmpty) return;
    _text(c, text, const Offset(800, 862), 34, Colors.white,
        center: true, bold: true, outline: _ink);
  }

  void _drawOverlay(Canvas c, String big, String? small) {
    c.drawRect(const Rect.fromLTWH(0, 0, _designW, _designH),
        Paint()..color = _ink.withValues(alpha: 0.35));
    _text(c, big, const Offset(800, 400), 140, const Color(0xFFFFB300),
        center: true, bold: true, outline: _ink);
    if (small != null) {
      _text(c, small, const Offset(800, 540), 36, Colors.white,
          center: true, bold: true, outline: _ink);
    }
  }
}

// ─── Flutter Wrapper ───

class OvenDoorGame extends StatefulWidget {
  final BluetoothService bluetoothService;
  final GameConfig config;
  final double resistanceKg;
  const OvenDoorGame({
    super.key,
    required this.bluetoothService,
    required this.config,
    this.resistanceKg = 0,
  });

  @override
  State<OvenDoorGame> createState() => _OvenDoorGameState();
}

class _OvenDoorGameState extends State<OvenDoorGame> {
  late OvenDoorFlameGame _game;
  late GameMotorController _motor;
  double _simValue = 0.0;
  bool _isSim = false;

  @override
  void initState() {
    super.initState();
    _isSim = !widget.bluetoothService.isConnected();
    _motor = GameMotorController(bt: widget.bluetoothService);
    _game = OvenDoorFlameGame(
      rawAngleStream:
          _isSim ? null : withHeartbeat(_motor.angleStream, _motor.notifyDataReceived),
      config: widget.config,
      resistanceKg: widget.resistanceKg,
      showElbowGuide: !_isSim,
      onResistanceChanged: (active) {
        if (_isSim) return;
        final kg = _game.session.params.resistanceKg; // 4단계·바깥돌림 조건은 여기서 이미 반영됨
        if (kg <= 0) return;
        if (active) {
          _motor.startIsotonic(kg);
        } else {
          _motor.safeStop();
        }
      },
      onGameEnd: (r) {
        _motor.safeStop();
        _motor.dispose();
        if (mounted) {
          Navigator.pushReplacement(
              context, MaterialPageRoute(builder: (_) => GameResultScreen(result: r)));
        }
      },
    );
    if (!_isSim) {
      _motor.selectJoint(widget.config.bodyPart);
      _motor.startWatchdog();
      // 저항은 카운트다운이 끝나고 넣기·꺼내기 단계에 들어갈 때 onResistanceChanged로 건다.
    }
  }

  @override
  void dispose() {
    _motor.safeStop();
    _motor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: _cream,
      body: Stack(children: [
        Column(children: [
          Expanded(child: GameWidget(game: _game)),
          if (_isSim)
            Container(
              color: _creamDeep,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 2),
              child: Row(children: [
                const Text('↺ 안쪽 (닫힘)', style: TextStyle(color: _ink, fontSize: 13)),
                Expanded(
                  child: SliderTheme(
                    data: const SliderThemeData(
                      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 16),
                      trackHeight: 8,
                      activeTrackColor: Color(0xFFFFB300),
                      inactiveTrackColor: Color(0x33000000),
                      thumbColor: Colors.white,
                    ),
                    child: Slider(
                      value: _simValue,
                      onChanged: (v) {
                        setState(() => _simValue = v);
                        _game.setSimPosition(v);
                      },
                    ),
                  ),
                ),
                const Text('바깥 (열기) ↻', style: TextStyle(color: _ink, fontSize: 13)),
              ]),
            ),
          Container(
            color: _creamDeep,
            padding: const EdgeInsets.only(bottom: 6, top: 2),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: _ink),
                onPressed: _game.togglePause,
                icon: const Icon(Icons.pause),
                label: Text(loc.pauseGame),
              ),
              const SizedBox(width: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red, side: const BorderSide(color: Colors.red)),
                onPressed: () {
                  _motor.safeStop();
                  _game.endGame();
                },
                icon: const Icon(Icons.stop),
                label: Text(loc.stop),
              ),
            ]),
          ),
        ]),
        Positioned(
          right: 16,
          bottom: 80,
          child: FloatingActionButton(
            backgroundColor: Colors.red,
            onPressed: () {
              _motor.emergencyStop();
              _game.endGame();
            },
            child: const Icon(Icons.stop, color: Colors.white, size: 32),
          ),
        ),
      ]),
    );
  }
}

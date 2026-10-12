import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;
import 'dart:typed_data';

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
/// 1인칭: 오븐은 가운데, 장갑은 고른 팔 쪽 문 끝을 잡고 바깥으로 당겨 연다.
/// 바게트는 가운데로 들어가고, 꺼낼 때 앞으로 길게 뻗어 나온다.
/// 규칙은 oven_door_logic.dart, 설계는 docs/superpowers/specs/2026-09-29-oven-door-design.md
/// 에셋(assets/images/oven_door/)이 있으면 쓰고, 없으면 Canvas 도형으로 그린다. 좌표는 1600×900.
/// ============================================================================

const _ink = Color(0xFF3B2A1A);
const _cream = Color(0xFFFFF7E6);
const _creamDeep = Color(0xFFFFE2B0);
const _good = Color(0xFF2E7D32);
const _warn = Color(0xFFE64A19);

const _designW = 1600.0;
const _designH = 900.0;
const _ovenRect = Rect.fromLTWH(360, 150, 880, 690); // 오븐 몸체
const _cavity = Rect.fromLTWH(470, 300, 660, 470); // 오븐 속 (닫히면 문이 덮는 곳)
/// 오븐 속 맨 뒤 벽. 입구에서 이 작은 사각형까지 레일·조명이 모여 깊은 터널처럼 보인다.
const _backWall = Rect.fromLTWH(735, 455, 130, 90);
const _foodFar = Offset(800, 540); // 바게트의 깊숙한 끝 (뒤쪽 벽 아래 가운데)
const _foodNear = Offset(800, 950); // 화면 앞 가운데 — 바게트는 정면으로 곧장 드나든다

/// ImageShader용 단위 행렬 (Matrix4는 Flame·Flutter 양쪽에 있어 이름이 겹친다).
final _identity = Float64List.fromList([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);

/// 에셋 이름 → 파일 (assets/images/oven_door/). 없으면 도형으로 대신 그린다.
const _assetFiles = {
  'bg': 'bg_bakery.png',
  'oven': 'oven_body.png',
  'inside': 'oven_inside.png',
  'tray': 'tray.png',
  'door': 'oven_door.png',
  'glove': 'glove.png',
  'icon_hand': 'icon_hand.png',
  'icon_timer': 'icon_timer.png',
  'icon_bread': 'icon_bread.png',
};

Paint _outline(double width) => Paint()
  ..color = _ink
  ..style = PaintingStyle.stroke
  ..strokeWidth = width;

void _text(Canvas c, String t, Offset at, double fontSize, Color color,
    {bool center = false, bool right = false, bool bold = false, Color? outline}) {
  TextPainter painter(TextStyle style) =>
      TextPainter(text: TextSpan(text: t, style: style), textDirection: TextDirection.ltr)
        ..layout();
  final weight = bold ? FontWeight.bold : FontWeight.normal;
  final fill = painter(TextStyle(fontSize: fontSize, color: color, fontWeight: weight));
  final dx = right ? fill.width : (center ? fill.width / 2 : 0.0);
  final origin = at - Offset(dx, fill.height / 2);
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

void _dashedLine(Canvas c, Offset a, Offset b, Paint paint, {double dash = 16, double gap = 10}) {
  final length = (b - a).distance;
  if (length < 1) return;
  final dir = (b - a) / length;
  for (var d = 0.0; d < length; d += dash + gap) {
    c.drawLine(a + dir * d, a + dir * min(d + dash, length), paint);
  }
}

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
  double _droppedBaked = 0; // 떨어뜨린 것이 반죽(0)인지 빵(1)인지
  double _clockT = 0; // 불빛 일렁임용 시간
  final Map<String, ui.Image> _img = {};
  late final ArmSide _side;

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
    _side = armSideFor(config.bodyPart);
    final id = session.params.food.id;
    final files = {
      ..._assetFiles,
      'food': 'food_$id.png', // 다 구운 빵
      'food_raw': 'food_${id}_raw.png', // 반죽 (넣을 때)
      'food_burnt': 'food_${id}_burnt.png', // 탄 빵
    };
    for (final e in files.entries) {
      try {
        _img[e.key] = await images.load('oven_door/${e.value}');
      } catch (_) {
        // 에셋이 아직 없으면 도형으로 그린다
      }
    }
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
    _clockT += dt;
    for (final p in _popups) {
      p.life += dt;
    }
    _popups.removeWhere((p) => p.life > 1.4);

    if (!_started) {
      _countdown -= dt;
      if (_countdown <= 0) _started = true;
      return;
    }
    final before = session.phase;
    final events = session.update(dt, doorOpen);
    if (events.any((e) => e.name == 'drop')) {
      _droppedBaked = before == OvenPhase.takingOut ? 1 : 0;
    }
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
      case 'auto_close':
        _popups.add(_Popup('문을 대신 닫았어요', _good));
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

  // ─── 렌더 (1인칭, 컨셉 이미지 docs/오븐게임_컨셉_이미지_20261005.png 구도) ───
  //
  // 문은 양옆 레일을 따라 위로 미끄러져 올라간다(경첩 없음, 그림이 찌그러지지 않는다).
  // 장갑이 문 아래 손잡이의 플레이어 쪽(오른팔이면 오른쪽)을 받쳐 들어 올린다. 바게트는
  // 정면 가운데로 드나든다. 왼팔(lShoulderRo)이면 장갑 위치만 좌우로 뒤집는다.
  // 에셋(assets/images/oven_door/*.png)이 있으면 쓰고, 없으면 도형으로 그린다.

  @override
  void render(Canvas canvas) {
    super.render(canvas);
    if (!isLoaded) return;
    final s = min(size.x / _designW, size.y / _designH);
    canvas.save();
    canvas.translate((size.x - _designW * s) / 2, (size.y - _designH * s) / 2);
    canvas.scale(s);

    _drawBackground(canvas);
    _drawOvenBody(canvas);
    final foodInFront = _foodInFront;
    _mirrored(canvas, () {
      _drawRails(canvas);
      if (!foodInFront) _drawFood(canvas);
      _drawGhostDoor(canvas);
      _drawDoor(canvas);
    });
    _mirrored(canvas, () {
      if (foodInFront) _drawFood(canvas);
      _drawGlove(canvas);
    });
    _drawHud(canvas);
    _drawGuide(canvas);
    for (final p in _popups) {
      final a = (1 - p.life / 1.4).clamp(0.0, 1.0);
      _text(canvas, p.text, Offset(800, 230 - 30 * p.life), 40, p.color.withValues(alpha: a),
          center: true, bold: true, outline: Colors.white.withValues(alpha: a));
    }
    if (showElbowGuide) {
      final banner =
          RRect.fromRectAndRadius(const Rect.fromLTWH(30, 120, 520, 46), const Radius.circular(23));
      canvas.drawRRect(banner, Paint()..color = Colors.white.withValues(alpha: 0.9));
      canvas.drawRRect(banner, _outline(4));
      _text(canvas, '팔꿈치를 90°로 굽힌 채 유지해 주세요', const Offset(290, 143), 22, _ink,
          center: true, bold: true);
    }
    if (userPaused) _drawOverlay(canvas, '일시정지', null);
    if (!_started) {
      _drawOverlay(canvas, '${_countdown.ceil().clamp(1, 3)}', '문 손잡이를 잡고 준비하세요!');
    }
    canvas.restore();
  }

  /// 빵이 문 앞(플레이어 쪽)에 있는가. 넣기 전 앞에 놓인 반죽과 결과 장면만 앞에 있고,
  /// 그 밖에는 오븐 속에 있으므로 문 뒤에 그려 닫힌 문의 유리창 너머로 보이게 한다.
  /// 문이 열려 빵이 문 앞으로 뻗어 나올 때 그 부분은 문 아래쪽으로 보이므로 가려지지 않는다.
  bool get _foodInFront {
    final phase = session.phase;
    return phase == OvenPhase.result ||
        (phase == OvenPhase.inserting && session.holdProgress == 0);
  }

  /// 화면에 보이는 문 열림. 문은 팔을 따라가고, 굽는 동안에는 닫혀 있다
  /// (정해진 시간 안에 못 닫아 저절로 닫힌 경우 포함).
  double get _shownDoor {
    if (!_started) return 0;
    switch (session.phase) {
      case OvenPhase.baking || OvenPhase.finished:
        return 0;
      default:
        return doorOpen;
    }
  }

  /// 왼팔이면 오븐 가운데(x = 800)를 기준으로 좌우를 뒤집어 그린다.
  void _mirrored(Canvas c, void Function() draw) {
    if (_side == ArmSide.right) {
      draw();
      return;
    }
    c.save();
    c.translate(_designW, 0);
    c.scale(-1, 1);
    draw();
    c.restore();
  }

  void _drawBackground(Canvas c) {
    const rect = Rect.fromLTWH(0, 0, _designW, _designH);
    final bg = _img['bg'];
    if (bg != null) {
      _drawImageRect(c, bg, rect);
      return;
    }
    c.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF6D4C41), Color(0xFF3E2723)],
          ).createShader(rect));
    // 나무 들보
    for (final x in const [180.0, 800.0, 1420.0]) {
      c.drawRect(Rect.fromLTWH(x - 30, 0, 60, 120), Paint()..color = const Color(0xFF4E342E));
    }
    // 매달린 등
    for (final x in const [110.0, 1490.0]) {
      c.drawLine(
          Offset(x, 0),
          Offset(x, 190),
          Paint()
            ..color = const Color(0xFF212121)
            ..strokeWidth = 3);
      c.drawCircle(Offset(x, 215), 34, Paint()..color = const Color(0xFFFFE082));
      c.drawCircle(Offset(x, 215), 90, Paint()..color = const Color(0x33FFC107));
    }
    // 양쪽 아치 창문
    for (final x in const [40.0, 1440.0]) {
      final win = RRect.fromRectAndCorners(Rect.fromLTWH(x, 340, 120, 200),
          topLeft: const Radius.circular(60), topRight: const Radius.circular(60));
      c.drawRRect(win, Paint()..color = const Color(0xFF90CAF9));
      c.drawRRect(win, _outline(6));
    }
  }

  /// 오븐 속: 입구에서 뒤쪽 벽까지 한 점으로 모이는 깊은 터널. 문이 열릴수록 밝아진다.
  void _drawOvenInside(Canvas c) {
    final light = _insideLight;
    final inside = _img['inside'];
    if (inside != null) {
      _drawImageRect(c, inside, _cavity);
      c.drawRect(_cavity, Paint()..color = Colors.black.withValues(alpha: 0.6 * (1 - light)));
      return;
    }
    Color warm(Color dark, Color bright) => Color.lerp(dark, bright, light)!;
    Path wall(Offset a, Offset b, Offset c2, Offset d) => Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy)
      ..lineTo(c2.dx, c2.dy)
      ..lineTo(d.dx, d.dy)
      ..close();
    const o = _cavity;
    const k = _backWall;
    // 천장·바닥·양 벽 (뒤로 갈수록 밝은 불빛)
    c.drawPath(wall(o.topLeft, o.topRight, k.topRight, k.topLeft),
        Paint()..color = warm(const Color(0xFF2B1A12), const Color(0xFF8D4A1C)));
    c.drawPath(wall(o.bottomLeft, o.bottomRight, k.bottomRight, k.bottomLeft),
        Paint()..color = warm(const Color(0xFF1E120C), const Color(0xFF6D3714)));
    for (final side in [
      wall(o.topLeft, k.topLeft, k.bottomLeft, o.bottomLeft),
      wall(o.topRight, k.topRight, k.bottomRight, o.bottomRight),
    ]) {
      c.drawPath(side, Paint()..color = warm(const Color(0xFF26170F), const Color(0xFF7A3E16)));
    }
    // 뒤쪽 벽: 가장 밝은 곳 (열선과 팬)
    c.drawRect(k, Paint()..color = warm(const Color(0xFF4E2A12), const Color(0xFFFFB74D)));
    c.drawCircle(
        k.center,
        k.height * 0.32,
        Paint()
          ..color = warm(const Color(0xFF3E2723), const Color(0xFFFFE0B2)).withValues(alpha: 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3);
    // 바닥 안쪽 열선: 굽는 동안 어두운 빨강에서 밝은 주황·노랑으로 달아오른다
    final coil = Color.lerp(const Color(0xFF4E1B12), const Color(0xFFFFD54F), _heat)!;
    for (final d in const [0.62, 0.76, 0.88]) {
      final r = Rect.lerp(o, k, d)!;
      final y = r.bottom - 6 * (1 - d) - 3;
      c.drawLine(
          Offset(r.left + r.width * 0.12, y),
          Offset(r.right - r.width * 0.12, y),
          Paint()
            ..color = coil.withValues(alpha: 0.35 + 0.65 * _heat)
            ..strokeWidth = 9 * (1 - d) + 3
            ..strokeCap = StrokeCap.round);
      if (_heat > 0) {
        c.drawLine(
            Offset(r.left + r.width * 0.12, y),
            Offset(r.right - r.width * 0.12, y),
            Paint()
              ..color = const Color(0xFFFF9800).withValues(alpha: 0.35 * _heat)
              ..strokeWidth = 30 * (1 - d) + 10
              ..strokeCap = StrokeCap.round
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12));
      }
    }
    // 깊이를 만드는 테: 입구와 뒤쪽 벽 사이를 원근으로 나눈 사각형들 (가까울수록 간격이 넓다)
    final rib = Paint()
      ..color = warm(const Color(0x55000000), const Color(0x99FFCC80))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    for (final d in const [0.35, 0.58, 0.73, 0.83, 0.9, 0.95]) {
      c.drawRect(Rect.lerp(o, k, d)!, rib);
    }
    // 양 벽의 선반 레일: 입구에서 뒤쪽 벽까지 이어진다
    final rail = Paint()
      ..color = warm(const Color(0xFF5D4037), const Color(0xFFFFCC80))
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    for (final f in const [0.22, 0.45, 0.68]) {
      c.drawLine(
          Offset(o.left + 8, o.top + o.height * f), Offset(k.left, k.top + k.height * f), rail);
      c.drawLine(
          Offset(o.right - 8, o.top + o.height * f), Offset(k.right, k.top + k.height * f), rail);
    }
    // 천장 조명: 깊이를 따라 줄지어 작아진다
    for (final d in const [0.2, 0.5, 0.72, 0.86]) {
      final r = Rect.lerp(o, k, d)!;
      final size = 26 * (1 - d) + 6;
      for (final x in [r.left + r.width * 0.25, r.right - r.width * 0.25]) {
        c.drawOval(
            Rect.fromCenter(
                center: Offset(x, r.top + 10 * (1 - d) + 4), width: size * 2, height: size * 0.7),
            Paint()..color = warm(const Color(0xFF5D4037), const Color(0xFFFFF3E0)));
      }
    }
  }

  /// 오븐이 달아오른 정도(0~1). 굽기 시작하면 1.5초에 걸쳐 최대로, 꺼낼 때까지 유지,
  /// 결과 연출 동안 서서히 식는다.
  double get _heat {
    if (!_started) return 0;
    switch (session.phase) {
      case OvenPhase.baking:
        return (session.phaseTime / 1.5).clamp(0.0, 1.0);
      case OvenPhase.takingOut:
        return 1;
      case OvenPhase.result:
        return (1 - session.phaseTime / OvenRules.resultTime).clamp(0.0, 1.0);
      default:
        return 0;
    }
  }

  /// 불빛 일렁임 (달아오를수록 크다)
  double get _flicker => _heat * 0.06 * (sin(_clockT * 11) + 0.6 * sin(_clockT * 17.3));

  /// 오븐 속 밝기: 문이 열린 정도와 오븐 열기 중 큰 쪽.
  double get _insideLight =>
      (max(0.25 + 0.75 * _shownDoor, 0.35 + 0.65 * _heat) + _flicker).clamp(0.0, 1.0);

  void _drawOvenBody(Canvas c) {
    _drawOvenInside(c);
    final body = _img['oven'];
    if (body != null) {
      _drawImageRect(c, body, _ovenRect);
      _drawIndicator(c);
      return;
    }
    // 몸체: 오븐 속은 비우고 금속 틀만 칠한다
    final frame = Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(RRect.fromRectAndRadius(_ovenRect, const Radius.circular(24)))
      ..addRect(_cavity);
    c.drawPath(frame, Paint()..color = const Color(0xFF6D6A66));
    c.drawRRect(RRect.fromRectAndRadius(_ovenRect, const Radius.circular(24)), _outline(7));
    c.drawRect(_cavity, _outline(5));
    // 위쪽 봉과 오른쪽 아래 다이얼
    c.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(_ovenRect.left + 200, _ovenRect.top + 30, _ovenRect.width - 400, 26),
            const Radius.circular(13)),
        Paint()..color = const Color(0xFF8D8A86));
    c.drawCircle(Offset(_ovenRect.right - 50, _ovenRect.bottom - 70), 26,
        Paint()..color = const Color(0xFF424242));
    _drawIndicator(c);
  }

  /// 오른쪽 아래 표시등: 굽는 동안 켜진다.
  void _drawIndicator(Canvas c) {
    final at = Offset(_ovenRect.right - 50, _ovenRect.bottom - 140);
    c.drawCircle(at, 14, Paint()..color = Color.lerp(const Color(0xFF5D2A1C), const Color(0xFFFF7043), _heat)!);
    if (_heat > 0) {
      c.drawCircle(
          at,
          30,
          Paint()
            ..color = const Color(0xFFFF7043).withValues(alpha: 0.5 * _heat)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
    }
  }

  /// 문: 오븐 입구보다 조금 큰 판. 열림(0~1)만큼 레일을 따라 위로 미끄러져 올라간다.
  /// 다 열면 문 아래 끝이 입구 위쪽까지 올라가 오븐 속 전체가 보인다.
  Rect _doorRect(double open) => _cavity.inflate(12).shift(Offset(0, -open * _cavity.height));

  /// 손잡이: 문의 가쪽(오른팔이면 오른쪽) 가장자리 아래쪽에 세로로 달린 막대.
  /// 문 아래 가운데를 비워 두어 빵이 가운데로 드나드는 길과 겹치지 않는다.
  /// 왼팔이면 문 전체가 좌우 반전되므로 왼쪽 가장자리가 된다.
  (Offset, Offset) _handle(Rect door) => (
        Offset(door.right - door.width * 0.07, door.bottom - door.height * 0.48),
        Offset(door.right - door.width * 0.07, door.bottom - door.height * 0.12),
      );

  /// 문이 미끄러져 올라가는 레일: 오븐 입구 양옆, 오븐 아래에서 화면 위까지.
  void _drawRails(Canvas c) {
    for (final x in [_cavity.left - 22.0, _cavity.right + 22.0]) {
      final rail = Rect.fromLTRB(x - 9, 0, x + 9, _cavity.bottom + 22);
      c.drawRect(rail, Paint()..color = const Color(0xFF8D8A86));
      c.drawRect(rail, _outline(4));
      c.drawLine(
          Offset(x, 0),
          Offset(x, _cavity.bottom + 22),
          Paint()
            ..color = const Color(0xFF4E4A46)
            ..strokeWidth = 4);
    }
  }

  Path _quadPath(List<Offset> q) => Path()
    ..moveTo(q[0].dx, q[0].dy)
    ..lineTo(q[1].dx, q[1].dy)
    ..lineTo(q[2].dx, q[2].dy)
    ..lineTo(q[3].dx, q[3].dy)
    ..close();

  void _drawDoor(Canvas c) {
    final d = _doorRect(_shownDoor);
    final img = _img['door'];
    final glass = Rect.fromLTRB(d.left + d.width * 0.14, d.top + d.height * 0.14,
        d.right - d.width * 0.14, d.bottom - d.height * 0.22);
    final glassR = RRect.fromRectAndRadius(glass, const Radius.circular(8));
    if (img != null) {
      _drawImageRect(c, img, d); // 그림의 유리창 자리는 투명하게 비워 둔다
    } else {
      final panel = Path()
        ..fillType = PathFillType.evenOdd
        ..addRRect(RRect.fromRectAndRadius(d, const Radius.circular(10)))
        ..addRRect(glassR);
      c.drawPath(panel, Paint()..color = const Color(0xFF7A7672));
    }
    // 유리: 오븐 속(빵이 익어 가는 모습)이 비치도록 옅게만 칠하고, 비스듬한 반사광을 얹는다
    c.drawRRect(glassR, Paint()..color = const Color(0xFF3E2723).withValues(alpha: 0.22));
    if (_heat > 0) {
      // 달아오른 불빛이 유리에 어린다. 빵이 가려지지 않게 옅게.
      c.drawRRect(
          glassR,
          Paint()
            ..color = const Color(0xFFFFA726)
                .withValues(alpha: (0.18 * _heat + _flicker * 0.5).clamp(0.0, 1.0))
            ..blendMode = BlendMode.plus);
    }
    c.save();
    c.clipRRect(glassR);
    final shine = Paint()..color = Colors.white.withValues(alpha: 0.16);
    for (final (x, w) in [(0.18, 0.10), (0.34, 0.04)]) {
      final x0 = glass.left + glass.width * x;
      c.drawPath(
          Path()
            ..moveTo(x0, glass.bottom)
            ..lineTo(x0 + glass.width * w, glass.bottom)
            ..lineTo(x0 + glass.width * (w + 0.22), glass.top)
            ..lineTo(x0 + glass.width * 0.22, glass.top)
            ..close(),
          shine);
    }
    c.restore();
    c.drawRRect(glassR, _outline(4));
    if (img == null) c.drawRRect(RRect.fromRectAndRadius(d, const Radius.circular(10)), _outline(7));
    // 레일 바퀴: 문 양옆 위아래
    for (final p in [
      Offset(d.left - 6, d.top + 40),
      Offset(d.left - 6, d.bottom - 40),
      Offset(d.right + 6, d.top + 40),
      Offset(d.right + 6, d.bottom - 40),
    ]) {
      c.drawCircle(p, 11, Paint()..color = const Color(0xFF424242));
      c.drawCircle(p, 11, _outline(3));
    }
    if (img != null) return; // 문 그림에 손잡이가 들어 있다
    final (top, bottom) = _handle(d);
    c.drawLine(
        top,
        bottom,
        Paint()
          ..color = const Color(0xFFBDBDBD)
          ..strokeWidth = 18
          ..strokeCap = StrokeCap.round);
    for (final p in [top, bottom]) {
      c.drawCircle(p, 10, Paint()..color = const Color(0xFF9E9E9E));
      c.drawCircle(p, 10, _outline(3));
    }
  }

  /// 요구 열림 높이까지 올린 문의 점선 테두리 — "여기까지 올리기".
  void _drawGhostDoor(Canvas c) {
    final phase = session.phase;
    if (phase != OvenPhase.inserting && phase != OvenPhase.takingOut) return;
    final d = _doorRect(session.params.requiredOpen);
    final corners = [d.topLeft, d.topRight, d.bottomRight, d.bottomLeft];
    final paint = Paint()
      ..color = _warn
      ..strokeWidth = 6;
    for (var i = 0; i < 4; i++) {
      _dashedLine(c, corners[i], corners[(i + 1) % 4], paint);
    }
  }

  /// 장갑: 문 가쪽의 세로 손잡이를 쥐고 같이 올라간다. 소매는 화면 아래 플레이어 쪽에서 들어온다.
  void _drawGlove(Canvas c) {
    final d = _doorRect(_shownDoor);
    // 세로 손잡이의 아래쪽을 쥔다 (오른팔이면 오른쪽)
    final (top, bottom) = _handle(d);
    final grip = Offset.lerp(top, bottom, 0.65)!;
    c.drawLine(
        grip + const Offset(30, 90),
        const Offset(1560, 940),
        Paint()
          ..color = const Color(0xFF6B7F45)
          ..strokeWidth = 130
          ..strokeCap = StrokeCap.round);
    final img = _img['glove'];
    if (img != null) {
      _drawImageRect(c, img, Rect.fromCenter(center: grip, width: 230, height: 230));
      return;
    }
    final mitt = RRect.fromRectAndRadius(
        Rect.fromCenter(center: grip, width: 140, height: 190), const Radius.circular(48));
    c.drawRRect(mitt, Paint()..color = const Color(0xFF4E4A46));
    c.drawRRect(mitt, _outline(6));
    for (var i = -1; i <= 1; i++) {
      c.drawLine(
          grip + Offset(-60, i * 40.0),
          grip + Offset(60, i * 40.0),
          Paint()
            ..color = const Color(0x55FFFFFF)
            ..strokeWidth = 3);
    }
    final cuff = RRect.fromRectAndRadius(
        Rect.fromCenter(center: grip + const Offset(0, 100), width: 150, height: 44),
        const Radius.circular(14));
    c.drawRRect(cuff, Paint()..color = const Color(0xFF8D5A3B));
    c.drawRRect(cuff, _outline(5));
  }

  /// 바게트: 오븐 깊숙한 곳(뒤쪽 벽)과 화면 앞쪽 사이를 잇는 원근 띠로 그린다.
  /// [visible]은 깊은 곳에서부터 앞쪽으로 얼마나 나와 있는지(0~1).
  /// [baked]는 0이면 반죽, 1이면 다 구운 빵. 그 사이면 반죽 위에 빵을 겹쳐 서서히 바꾼다.
  void _drawBaguette(Canvas c, double visible,
      {double baked = 1, bool burnt = false, double dropY = 0}) {
    if (visible <= 0.01) return;
    final thick = 0.7 + 0.3 * (session.params.loafLength / 2.0);
    final near = Offset.lerp(_foodFar, _foodNear, visible)! + Offset(0, dropY);
    final farW = 16 * thick;
    final nearW = (16 + 170 * visible) * thick;
    final dir = near - _foodFar;
    final len = dir.distance;
    if (len < 1) return;
    final n = Offset(-dir.dy / len, dir.dx / len);
    final q = [
      _foodFar + n * (farW / 2),
      near + n * (nearW / 2),
      near - n * (nearW / 2),
      _foodFar - n * (farW / 2),
    ];
    _drawTray(c, near, n, farW * 1.9, nearW * 1.55);

    final bool usedImage;
    if (burnt) {
      usedImage =
          _drawBreadLayer(c, q, visible, _img['food_burnt'], const Color(0xFF212121), null, 1);
    } else {
      final b = baked.clamp(0.0, 1.0);
      var any = false;
      if (b < 1) {
        any |= _drawBreadLayer(c, q, visible, _img['food_raw'], const Color(0xFFEADBC0),
            const Color(0xFFF7EEDC), 1);
      }
      if (b > 0) {
        any |= _drawBreadLayer(c, q, visible, _img['food'], const Color(0xFFD99A4E),
            const Color(0xFFF3D19C), b);
      }
      usedImage = any;
    }
    if (usedImage) return; // 그림에는 윤곽과 끝 모양이 들어 있다
    c.drawPath(_quadPath(q), _outline(5));
    final cap = burnt
        ? const Color(0xFF212121)
        : Color.lerp(const Color(0xFFDCC8A4), const Color(0xFFC8843C), baked.clamp(0.0, 1.0))!;
    c.drawCircle(near, nearW / 2, Paint()..color = cap);
    c.drawCircle(near, nearW / 2, _outline(5));
  }

  /// 반죽·빵을 올린 오븐 트레이(철판). 바게트와 같은 선을 따라 원근으로 드나든다.
  void _drawTray(Canvas c, Offset near, Offset n, double farW, double nearW) {
    final q = [
      _foodFar + n * (farW / 2),
      near + n * (nearW / 2),
      near - n * (nearW / 2),
      _foodFar - n * (farW / 2),
    ];
    final img = _img['tray'];
    if (img != null) {
      _drawImageQuad(c, img, q);
      return;
    }
    c.drawPath(_quadPath(q), Paint()..color = const Color(0xFF8A8784));
    // 안쪽 바닥: 테두리를 남기고 한 단계 어둡게
    final inner = [
      Offset.lerp(q[0], q[3], 0.1)!,
      Offset.lerp(q[1], q[2], 0.06)!,
      Offset.lerp(q[2], q[1], 0.06)!,
      Offset.lerp(q[3], q[0], 0.1)!,
    ];
    c.drawPath(_quadPath(inner), Paint()..color = const Color(0xFF6D6A66));
    c.drawPath(_quadPath(q), _outline(4));
    // 앞쪽 턱: 플레이어 쪽 끝의 두께
    final lip = nearW * 0.06;
    final lipPath = Path()
      ..moveTo(q[1].dx, q[1].dy)
      ..lineTo(q[2].dx, q[2].dy)
      ..lineTo(q[2].dx, q[2].dy + lip)
      ..lineTo(q[1].dx, q[1].dy + lip)
      ..close();
    c.drawPath(lipPath, Paint()..color = const Color(0xFF5D5A57));
    c.drawPath(lipPath, _outline(4));
  }

  /// 빵 한 겹. 그림이 있으면 그림을, 없으면 색 도형과 칼집을 [opacity]만큼 그린다.
  /// 그림을 썼으면 true.
  bool _drawBreadLayer(Canvas c, List<Offset> q, double visible, ui.Image? img, Color fill,
      Color? score, double opacity) {
    if (img != null) {
      _drawImageQuad(c, img, q, opacity: opacity);
      return true;
    }
    c.drawPath(_quadPath(q), Paint()..color = fill.withValues(alpha: opacity));
    if (score != null) {
      for (final t in const [0.3, 0.55, 0.8]) {
        if (t > visible) break;
        final a = Offset.lerp(q[0], q[1], t)!;
        final b = Offset.lerp(q[3], q[2], t)!;
        c.drawLine(
            Offset.lerp(a, b, 0.25)!,
            Offset.lerp(a, b, 0.75)!,
            Paint()
              ..color = score.withValues(alpha: opacity)
              ..strokeWidth = 6
              ..strokeCap = StrokeCap.round);
      }
    }
    return false;
  }

  /// 오븐 속에 놓인 빵의 위치(0=가장 깊은 곳, 1=화면 앞). 닫힌 문의 유리창 안에 들어온다.
  static const double _inOven = 0.22;

  void _drawFood(Canvas c) {
    final p = session.holdProgress;
    switch (session.phase) {
      case OvenPhase.inserting:
        // 반죽이 앞쪽에서 오븐 깊숙이 밀려 들어간다
        _drawBaguette(c, 1 - (1 - _inOven) * p, baked: 0);
      case OvenPhase.closing:
        _drawBaguette(c, _inOven, baked: 0);
      case OvenPhase.baking:
        // 굽는 동안 반죽이 빵으로 서서히 바뀐다
        _drawBaguette(c, _inOven, baked: 1 - session.bakeRemaining / OvenRules.bakeTime);
      case OvenPhase.takingOut:
        // 버티는 동안 가운데에서 앞으로 길게 뻗어 나온다
        _drawBaguette(c, _inOven + (1 - _inOven) * p);
      case OvenPhase.result:
        final t = (session.phaseTime / OvenRules.resultTime).clamp(0.0, 1.0);
        switch (session.lastOutcome) {
          case FoodOutcome.done:
            _drawBaguette(c, 1.0);
            _drawSteam(c, _foodNear + const Offset(0, -150));
          case FoodOutcome.dropped:
            _drawBaguette(c, 0.6, baked: _droppedBaked, dropY: 260 * t);
          case FoodOutcome.burnt:
            _drawBaguette(c, 0.4, burnt: true);
            _drawSteam(c, _foodFar, color: const Color(0x99616161));
          case null:
            break;
        }
      case OvenPhase.finished:
        break;
    }
  }

  void _drawSteam(Canvas c, Offset at, {Color color = const Color(0xAAFFFFFF)}) {
    for (var i = -1; i <= 1; i++) {
      final x = at.dx + i * 40;
      c.drawLine(
          Offset(x, at.dy),
          Offset(x + 14, at.dy - 70),
          Paint()
            ..color = color
            ..strokeWidth = 7
            ..strokeCap = StrokeCap.round);
    }
  }

  // ─── HUD: 컨셉 이미지처럼 상단 세 칸 ───

  void _hudPanel(Canvas c, Rect r) {
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(18));
    c.drawRRect(rr, Paint()..color = const Color(0xE62B1D14));
    c.drawRRect(
        rr,
        Paint()
          ..color = const Color(0xFFD4A24C)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3);
  }

  void _hudBar(Canvas c, Rect r, double value, Color color) {
    final bg = RRect.fromRectAndRadius(r, Radius.circular(r.height / 2));
    c.drawRRect(bg, Paint()..color = const Color(0xFF4E3B2E));
    final w = r.width * value.clamp(0.0, 1.0);
    if (w > 0) {
      c.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(r.left, r.top, w, r.height), Radius.circular(r.height / 2)),
          Paint()..color = color);
    }
  }

  void _hudIcon(Canvas c, String key, String fallback, Offset at) {
    final img = _img[key];
    if (img != null) {
      _drawImageRect(c, img, Rect.fromCenter(center: at, width: 52, height: 52));
    } else {
      _text(c, fallback, at, 34, Colors.white, center: true);
    }
  }

  String _clock(double seconds) {
    final s = seconds.ceil().clamp(0, 5999);
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  void _drawHud(Canvas c) {
    // 왼쪽: 버티기
    _hudPanel(c, const Rect.fromLTWH(30, 20, 430, 84));
    _hudIcon(c, 'icon_hand', '✋', const Offset(72, 62));
    _text(c, '버티기', const Offset(110, 44), 24, Colors.white, bold: true);
    final holding =
        session.phase == OvenPhase.inserting || session.phase == OvenPhase.takingOut;
    _hudBar(c, const Rect.fromLTWH(110, 66, 330, 22), holding ? session.holdProgress : 0,
        const Color(0xFF66BB6A));

    // 가운데: 시간 (굽는 중 = 남은 굽기, 꺼낼 때 = 남은 여유, 그 밖 = 경과)
    _hudPanel(c, const Rect.fromLTWH(640, 20, 320, 84));
    _hudIcon(c, 'icon_timer', '⏱', const Offset(690, 62));
    final double seconds;
    var color = Colors.white;
    switch (session.phase) {
      case OvenPhase.baking:
        seconds = session.bakeRemaining;
      case OvenPhase.takingOut:
        seconds = session.windowRemaining;
        if (seconds < 4) color = const Color(0xFFFF7043);
      default:
        seconds = session.elapsed;
    }
    _text(c, _clock(seconds), const Offset(830, 62), 46, color, center: true, bold: true);

    // 오른쪽: 누적 빵 길이
    _hudPanel(c, const Rect.fromLTWH(1140, 20, 430, 84));
    _hudIcon(c, 'icon_bread', '🥖', const Offset(1182, 62));
    _text(c, '${session.breadLength.toStringAsFixed(1)} m', const Offset(1550, 44), 26,
        Colors.white,
        bold: true, right: true);
    _hudBar(c, const Rect.fromLTWH(1220, 66, 330, 22),
        session.breadGoal > 0 ? session.breadLength / session.breadGoal : 0,
        const Color(0xFFFFB300));
    _text(c, '${session.params.food.label} ${session.foodsDone}/${session.params.foodGoal}',
        const Offset(1570, 128), 24, Colors.white,
        bold: true, right: true, outline: _ink);
    if (session.params.resistanceKg > 0) {
      _text(c, '저항 ${session.params.resistanceKg.toStringAsFixed(0)}kg', const Offset(1570, 162),
          22, Colors.white,
          right: true, outline: _ink);
    }
  }

  void _drawGuide(Canvas c) {
    final String text;
    switch (session.phase) {
      case OvenPhase.inserting:
        text = session.holdProgress > 0 ? '그대로 잡고 계세요' : '점선까지 문을 열어 주세요';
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
    _text(c, text, const Offset(800, 872), 34, Colors.white,
        center: true, bold: true, outline: _ink);
  }

  void _drawOverlay(Canvas c, String big, String? small) {
    c.drawRect(const Rect.fromLTWH(0, 0, _designW, _designH),
        Paint()..color = _ink.withValues(alpha: 0.45));
    _text(c, big, const Offset(800, 400), 140, const Color(0xFFFFB300),
        center: true, bold: true, outline: _ink);
    if (small != null) {
      _text(c, small, const Offset(800, 540), 36, Colors.white,
          center: true, bold: true, outline: _ink);
    }
  }

  void _drawImageRect(Canvas c, ui.Image img, Rect dst) {
    c.drawImageRect(
        img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), dst, Paint());
  }

  /// 이미지를 네 꼭짓점 [왼쪽 위, 오른쪽 위, 오른쪽 아래, 왼쪽 아래]에 맞춰 늘려 그린다.
  /// 왼쪽→오른쪽(q0→q1) 방향으로 띠 [strips]개로 나눠 붙여, 사각형이 사다리꼴일 때
  /// 삼각형 두 개로만 붙이면 생기는 대각선 꺾임을 없앤다.
  void _drawImageQuad(Canvas c, ui.Image img, List<Offset> q,
      {double opacity = 1, int strips = 12}) {
    final w = img.width.toDouble();
    final h = img.height.toDouble();
    final positions = <Offset>[];
    final uv = <Offset>[];
    for (var i = 0; i < strips; i++) {
      final a = i / strips;
      final b = (i + 1) / strips;
      final top0 = Offset.lerp(q[0], q[1], a)!;
      final top1 = Offset.lerp(q[0], q[1], b)!;
      final bot0 = Offset.lerp(q[3], q[2], a)!;
      final bot1 = Offset.lerp(q[3], q[2], b)!;
      positions.addAll([top0, top1, bot1, top0, bot1, bot0]);
      uv.addAll([
        Offset(w * a, 0), Offset(w * b, 0), Offset(w * b, h),
        Offset(w * a, 0), Offset(w * b, h), Offset(w * a, h),
      ]);
    }
    final vertices = ui.Vertices(ui.VertexMode.triangles, positions, textureCoordinates: uv);
    c.drawVertices(
        vertices,
        BlendMode.srcOver,
        Paint()
          ..color = Colors.black.withValues(alpha: opacity) // 셰이더 그림의 투명도
          ..shader =
              ui.ImageShader(img, TileMode.clamp, TileMode.clamp, _identity));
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

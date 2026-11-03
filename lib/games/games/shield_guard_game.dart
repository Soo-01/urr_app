import 'dart:async';
import 'dart:async' as async show Timer;
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flame/components.dart';
import 'package:flame/game.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flame_audio/flame_audio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../bluetooth.dart';
import '../../generated/l10n.dart';
import '../../robot_protocol.dart';
import '../game_base.dart';
import '../game_motor_controller.dart';
import '../game_result_screen.dart';
import '../homing_overlay.dart';
import '../shield_iso_hold.dart';

// ============================================================================
// [S3] 방패 막기 (Shield Guard)
// 관절: 어깨 굽힘/폄 (lShoulderEF)
// 메카닉: 화살이 날아옴 → 방패를 목표 높이에 맞추고 등척성 저항 유지
// ============================================================================

// ── 화살 데이터 ──────────────────────────────────────────────────────────────

enum _ArrowPhase { flying, holding, done }

class _ArrowData {
  double x;
  final double y; // 화살 고정 Y (목표 높이)
  final double speed;
  /// true = 위에서 누르는 화살 → 환자는 위로(굽힘) 힘을 준다. 화면 표시는 ↑.
  /// false = 아래에서 미는 화살 → 환자는 아래로(폄) 힘을 준다. 화면 표시는 ↓.
  final bool isDown;
  _ArrowPhase phase;
  bool hitSoundPlayed = false; // 타격음 선재생 플래그

  _ArrowData({
    required this.x,
    required this.y,
    required this.speed,
    required this.isDown,
  }) : phase = _ArrowPhase.flying;
}

// ── 파티클 데이터 ─────────────────────────────────────────────────────────────

class _Particle {
  double x, y, vx, vy;
  double life = 1.0; // 1.0 → 0.0
  final Color color;
  final double radius;

  _Particle({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.color,
    required this.radius,
  });
}

// ── 방식 ────────────────────────────────────────────────────────────────────

/// arom: 방패를 화살 높이에 맞추고 위치를 유지한다 (로봇 힘 없음).
/// aromIsometric: 방패를 맞추는 것은 같고, 화살이 부딪히면 로봇이 그 자리에서 팔을 붙잡고
///   환자가 화살 반대 방향으로 힘을 준다 (`isometric,<유지초>` → `stop` → `arom,here`).
enum ShieldMode { arom, aromIsometric }

// ── FlameGame 본체 ─────────────────────────────────────────────────────────

class ShieldGuardFlameGame extends FlameGame {
  final Stream<double>? inputStream;
  final GameConfig config;
  final void Function(GameResult) onGameEnd;
  final bool startPaused;

  /// true면 부딪힌 뒤의 성공·실패를 위치가 아니라 바깥(래퍼)이 정한다.
  /// 버티는 동안 다른 화살은 멈추고 새 화살도 나오지 않는다.
  final bool externalHold;

  /// [externalHold]일 때 화살이 방패에 꽂히는 순간 부른다. isDown: 위에서 누르는 화살인가.
  void Function(bool isDown)? onExternalHoldStart;

  /// [externalHold]일 때 래퍼가 채운다. 0~1 진행률, 화살 반대 방향 힘 ÷ 기준.
  double externalProgress = 0;
  double externalEffort = 0;

  StreamSubscription<double>? _sub;
  double currentPosition = 0.5;
  bool isRunning = false;
  int score = 0;

  final List<_ArrowData> _arrows = [];
  double _spawnTimer = 0;
  final Random _rng = Random();

  // 난이도 파라미터 (Brunnstrom 단계 기반)
  double get _arrowSpeed => 140.0 * config.speedMultiplier;
  double get _spawnInterval => 4.0 / config.speedMultiplier;
  double get _holdRequired => 1.8 * config.speedMultiplier;
  double get _shieldW => 150.0 * config.targetSizeMultiplier;
  double get _shieldH => 180.0 * config.targetSizeMultiplier;

  // 체력
  int _wallHealth = 5; // 5 → 0 = 게임오버

  // 피해 피드백
  double _hitFlash = 0; // 피격 시 화면 붉게 번쩍이는 시간

  // 홀드 상태
  _ArrowData? _holdingArrow;
  double _holdTimer = 0;

  // 타이머
  late double _timeLeft;

  // 막은 화살 수 / 클리어 목표
  int _blockedCount = 0;
  int _failedCount = 0;
  late int _clearTarget; // 난이도별 클리어 목표
  double _elapsedSeconds = 0;
  bool _hasEnded = false;

  // 파티클
  final List<_Particle> _particles = [];

  // 방패 글로우 펄스
  double _glowPulse = 0; // 0.0~1.0 펄스 위상

  // 충돌 흔들림
  double _shakeTimer = 0; // 0 → 감쇠

  // BGM 상태
  bool _urgentBgmPlaying = false;

  // 캐싱된 TextPaint (매 프레임 생성 방지)
  late final TextPaint _tpScore;
  late final TextPaint _tpHudLabel;
  late final TextPaint _tpHudCount;
  late final TextPaint _tpHoldHint;

  // 캐싱된 Paint (매 프레임 생성 방지)
  final Paint _paintPlain = Paint();
  final Paint _paintShadow = Paint()
    ..colorFilter = const ColorFilter.mode(Colors.black54, BlendMode.srcIn);
  final Paint _paintIndicator = Paint()..blendMode = BlendMode.plus;
  final Paint _paintRingBg = Paint()
    ..color = Colors.white12
    ..style = PaintingStyle.stroke
    ..strokeWidth = 10;
  final Paint _paintRingFg = Paint()
    ..color = Colors.cyanAccent
    ..style = PaintingStyle.stroke
    ..strokeWidth = 10
    ..strokeCap = StrokeCap.round;
  final Paint _paintGlow = Paint()..blendMode = BlendMode.plus;
  final Paint _paintFlash = Paint();
  final Paint _paintIndBg = Paint()
    ..color = Colors.black.withValues(alpha: 0.6);
  final Paint _paintLifeOn = Paint()..color = Colors.white;
  final Paint _paintLifeOff = Paint()
    ..color = Colors.white.withValues(alpha: 0.15);

  // 캐싱된 이미지 소스 Rect (이미지 로드 후 고정)
  late Rect _arrowSrc;
  late Rect _indicatorSrc;
  late Rect _lifeIconSrc;

  // SFX — 미리 로드된 플레이어 맵
  final Map<String, AudioPlayer> _sfxPlayers = {};

  Future<void> _loadSfx(String path) async {
    final p = AudioPlayer();
    await p.setAudioContext(AudioContext(
      android: AudioContextAndroid(audioFocus: AndroidAudioFocus.none),
    ));
    await p.setSource(AssetSource(path));
    _sfxPlayers[path] = p;
  }

  void _sfx(String path) {
    _sfxPlayers[path]?.play(AssetSource(path));
  }

  // OGG 권장: MP3는 Android에서 루프 지점에 갭 발생. OGG는 루프 갭 없음.
  static const _bgmNormal = 'sheild_guard/Village Consort.ogg';
  static const _bgmUrgent = 'sheild_guard/Crunk Knight.ogg';

  // 스프라이트
  late List<ui.Image> _shieldImages; // shield_0~4
  late ui.Image _shieldGlow;
  late ui.Image _arrowImg;
  late ui.Image _indicatorImg;
  late ui.Image _lifeIconImg;
  List<ui.Image>? _castleImages; // castle_0~4 (선택)

  ShieldGuardFlameGame({
    this.inputStream,
    required this.config,
    required this.onGameEnd,
    this.startPaused = false,
    this.externalHold = false,
    this.onExternalHoldStart,
  });

  bool get hasEnded => _hasEnded;
  bool get isHolding => _holdingArrow != null;

  @override
  Color backgroundColor() => const Color(0xFF0D1117);

  Future<ui.Image> _loadImg(String path) async {
    final data = await rootBundle.load('assets/shield/$path');
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    return (await codec.getNextFrame()).image;
  }

  @override
  Future<void> onLoad() async {
    _timeLeft = config.gameDuration.inSeconds.toDouble();
    _clearTarget = 5 + config.difficultyLevel * 2; // 난이도 1~5 → 목표 7~15개

    _shieldImages = await Future.wait(
      List.generate(5, (i) => _loadImg('shield_$i.png')),
    );
    _shieldGlow = await _loadImg('shield_glow.png');
    _arrowImg = await _loadImg('arrow.png');
    _indicatorImg = await _loadImg('indicator.png');
    _lifeIconImg = await _loadImg('life_icon.png');

    // 성 배경 (없으면 그냥 단색 배경 유지)
    try {
      _castleImages = await Future.wait(
        List.generate(5, (i) => _loadImg('castle_$i.png')),
      );
    } catch (_) {
      _castleImages = null;
    }

    // 이미지 소스 Rect 캐싱
    _arrowSrc = Rect.fromLTWH(
        0, 0, _arrowImg.width.toDouble(), _arrowImg.height.toDouble());
    _indicatorSrc = Rect.fromLTWH(
        0, 0, _indicatorImg.width.toDouble(), _indicatorImg.height.toDouble());
    _lifeIconSrc = Rect.fromLTWH(
        0, 0, _lifeIconImg.width.toDouble(), _lifeIconImg.height.toDouble());

    // TextPaint 캐싱
    _tpScore = TextPaint(
        style: const TextStyle(
            fontSize: 40,
            fontWeight: FontWeight.bold,
            color: Colors.white,
            shadows: [Shadow(color: Colors.black, blurRadius: 4)]));
    _tpHudLabel = TextPaint(
        style: const TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.bold,
            color: Colors.white,
            shadows: [Shadow(color: Colors.black, blurRadius: 6)]));
    _tpHudCount = TextPaint(
        style: const TextStyle(
            fontSize: 52,
            fontWeight: FontWeight.bold,
            color: Colors.white,
            shadows: [Shadow(color: Colors.black, blurRadius: 4)]));
    _tpHoldHint = TextPaint(
        style: const TextStyle(
            fontSize: 36,
            fontWeight: FontWeight.bold,
            color: Colors.cyanAccent,
            shadows: [Shadow(color: Colors.black, blurRadius: 6)]));

    _sub = inputStream?.listen((v) => currentPosition = v.clamp(0.0, 1.0));
    isRunning = !startPaused;

    // BGM + SFX 동시 재생 허용
    await AudioPlayer.global.setAudioContext(AudioContext(
      android: AudioContextAndroid(
        audioFocus: AndroidAudioFocus.none,
        usageType: AndroidUsageType.game,
        contentType: AndroidContentType.music,
      ),
    ));

    // BGM + SFX 전부 미리 캐시에 올림 (첫 재생 지연 방지)
    await Future.wait([
      FlameAudio.audioCache.load(_bgmNormal),
      FlameAudio.audioCache.load(_bgmUrgent),
      _loadSfx('100-CC0-SFX/slam_03.ogg'),
      _loadSfx('100-CC0-SFX/bell_01.ogg'),
      _loadSfx('100-CC0-SFX/slam_01.ogg'),
      _loadSfx('100-CC0-SFX/gong_01.ogg'),
      _loadSfx('100-CC0-SFX/door_close_04.ogg'),
    ]);

    await FlameAudio.bgm.play(_bgmNormal, volume: 1.0);
  }

  // ── 업데이트 ──────────────────────────────────────────────────────────────

  @override
  void update(double dt) {
    super.update(dt);
    if (!isRunning) return;

    _timeLeft -= dt;
    _elapsedSeconds += dt;
    if (_timeLeft <= 0) {
      endGame();
      return;
    }

    // 바깥 판정으로 버티는 동안에는 다른 화살을 멈추고 새 화살도 내지 않는다.
    final externalHolding = externalHold && _holdingArrow != null;
    if (!externalHolding) _updateArrows(dt);
    if (!externalHold) _updateHold(dt);
    _checkCollision();
    if (_hitFlash > 0) _hitFlash -= dt;
    _updateParticles(dt);
    if (_holdingArrow != null) {
      _glowPulse = (_glowPulse + dt * 3.0) % (2 * pi);
    }
    if (_shakeTimer > 0) _shakeTimer = (_shakeTimer - dt).clamp(0.0, 1.0);

    if (externalHolding) return;
    _spawnTimer += dt;
    if (_spawnTimer >= _spawnInterval) {
      _spawnTimer = 0;
      _spawnArrow();
    }
  }

  /// [externalHold]일 때 래퍼가 버티기 결과를 알려 준다.
  void finishExternalHold({required bool success}) {
    final holding = _holdingArrow;
    if (holding == null || _hasEnded) return;
    final shieldY = size.y * 0.1 + (1.0 - currentPosition) * size.y * 0.8;
    holding.phase = _ArrowPhase.done;
    _holdingArrow = null;
    _holdTimer = 0;
    externalProgress = 0;
    externalEffort = 0;
    if (success) {
      score += 10;
      _blockedCount++;
      _sfx('100-CC0-SFX/bell_01.ogg');
      _spawnSuccessParticles(size.x * 0.15, shieldY);
      if (_blockedCount >= _clearTarget) endGame();
    } else {
      _spawnDamageParticles(size.x * 0.15, shieldY);
      _applyDamage();
    }
  }


  void _updateArrows(double dt) {
    for (final arrow in _arrows) {
      if (arrow.phase == _ArrowPhase.flying) {
        arrow.x -= arrow.speed * dt;
      }
    }
    _arrows.removeWhere((a) => a.phase == _ArrowPhase.done);
  }

  void _applyDamage() {
    if (_hasEnded) return;
    _failedCount++;
    _wallHealth = (_wallHealth - 1).clamp(0, 5);
    _hitFlash = 0.4;
    _sfx('100-CC0-SFX/slam_01.ogg'); // 피해
    if (_wallHealth <= 2 && !_urgentBgmPlaying) {
      _urgentBgmPlaying = true;
      FlameAudio.bgm.play(_bgmUrgent, volume: 1.0);
    }
    if (_wallHealth == 0) endGame();
  }

  void _checkCollision() {
    if (_holdingArrow != null) return; // 이미 홀드 중이면 스킵

    final h = size.y;
    final shieldX = size.x * 0.15;

    for (final arrow in _arrows) {
      if (arrow.phase != _ArrowPhase.flying) continue;

      // 타격음 선재생: 200ms 앞에서 재생 (Android 오디오 레이턴시 보정)
      // 선재생 거리 = 속도 × 0.2s (속도가 빠를수록 더 일찍 재생)
      final preOffset = arrow.speed * 0.30; // 300ms 분량 픽셀
      final collisionX = shieldX + 74;
      if (arrow.x > collisionX + preOffset) continue;

      if (!arrow.hitSoundPlayed && arrow.x > collisionX) {
        arrow.hitSoundPlayed = true;
        _sfx('100-CC0-SFX/slam_03.ogg');
        continue; // 아직 충돌 지점 아님 — preOffset px 더 날아간 뒤 판정
      }

      // 화살 Y와 방패 Y를 픽셀 좌표로 직접 비교
      final shieldY = h * 0.1 + (1.0 - currentPosition) * h * 0.8;
      final hitZone = _shieldH * 0.5;
      if ((arrow.y - shieldY).abs() <= hitZone) {
        // 충돌 성공 → 홀드 시작 (화살 끝이 방패 앞면에 위치)
        arrow.phase = _ArrowPhase.holding;
        arrow.x = shieldX + 130 + 20;
        _holdingArrow = arrow;
        _holdTimer = 0;
        _shakeTimer = 0.55;
        if (!arrow.hitSoundPlayed) {
          arrow.hitSoundPlayed = true;
          _sfx('100-CC0-SFX/slam_03.ogg'); // 선재생 못한 경우 fallback
        }
        if (externalHold) {
          externalProgress = 0;
          externalEffort = 0;
          onExternalHoldStart?.call(arrow.isDown);
          return; // 한 번에 하나만 버틴다
        }
      } else if (arrow.x <= shieldX - 35) {
        // 방패를 완전히 지나침 → 피해
        arrow.phase = _ArrowPhase.done;
        _applyDamage();
      }
    }
  }

  void _updateHold(double dt) {
    final holding = _holdingArrow;
    if (holding == null) return;

    final shieldY = size.y * 0.1 + (1.0 - currentPosition) * size.y * 0.8;
    final inRange = (holding.y - shieldY).abs() <= _shieldH * 0.5;

    if (inRange) {
      _holdTimer += dt;
      if (_holdTimer >= _holdRequired) {
        // 홀드 성공
        score += 10;
        _blockedCount++;
        _sfx('100-CC0-SFX/bell_01.ogg'); // 홀드 성공
        _spawnSuccessParticles(size.x * 0.15, shieldY);
        if (_blockedCount >= _clearTarget) {
          endGame();
          return;
        }
        holding.phase = _ArrowPhase.done;
        _holdingArrow = null;
        _holdTimer = 0;
      }
    } else {
      // 방패가 벗어남 → 홀드 실패 → 피해
      _spawnDamageParticles(size.x * 0.15, shieldY);
      holding.phase = _ArrowPhase.done;
      _holdingArrow = null;
      _holdTimer = 0;
      _applyDamage();
    }
  }

  void _spawnArrow() {
    final h = size.y;
    final rom = config.romRatio;
    final centerY = h * 0.5;
    final halfRange = h * 0.4 * rom;
    _arrows.add(_ArrowData(
      x: size.x + 30,
      y: centerY - halfRange + _rng.nextDouble() * halfRange * 2,
      speed: _arrowSpeed,
      isDown: _rng.nextBool(),
    ));
  }

  // ── 파티클 ───────────────────────────────────────────────────────────────

  // 현재 흔들림 X 오프셋 (진폭 × sin 고주파 × 감쇠)
  double get _shakeOffset => sin(_shakeTimer * 60) * _shakeTimer * 9.0;

  void _updateParticles(double dt) {
    for (final p in _particles) {
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.vy += 200 * dt; // 중력
      p.life -= dt * 1.5;
    }
    _particles.removeWhere((p) => p.life <= 0);
  }

  void _spawnSuccessParticles(double cx, double cy) {
    const colors = [Colors.cyanAccent, Colors.white, Color(0xFFFFD700)];
    for (int i = 0; i < 18; i++) {
      final angle = _rng.nextDouble() * 2 * pi;
      final speed = 80 + _rng.nextDouble() * 160;
      _particles.add(_Particle(
        x: cx,
        y: cy,
        vx: cos(angle) * speed,
        vy: sin(angle) * speed,
        color: colors[i % colors.length],
        radius: 3 + _rng.nextDouble() * 4,
      ));
    }
  }

  void _spawnDamageParticles(double cx, double cy) {
    for (int i = 0; i < 12; i++) {
      final angle = _rng.nextDouble() * 2 * pi;
      final speed = 60 + _rng.nextDouble() * 120;
      _particles.add(_Particle(
        x: cx,
        y: cy,
        vx: cos(angle) * speed,
        vy: sin(angle) * speed,
        color: Colors.redAccent,
        radius: 3 + _rng.nextDouble() * 3,
      ));
    }
  }

  void _drawParticles(Canvas canvas) {
    for (final p in _particles) {
      canvas.drawCircle(
        Offset(p.x, p.y),
        p.radius * p.life,
        Paint()..color = p.color.withValues(alpha: p.life.clamp(0.0, 1.0)),
      );
    }
  }

  // ── 렌더 ─────────────────────────────────────────────────────────────────

  @override
  void render(Canvas canvas) {
    super.render(canvas);

    // 성 배경
    final castles = _castleImages;
    if (castles != null) {
      final idx = (5 - _wallHealth).clamp(0, 4);
      final img = castles[idx];
      canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        Rect.fromLTWH(0, 0, size.x, size.y),
        Paint(),
      );
    }

    // 날아오는 화살 (방패 뒤)
    for (final arrow in _arrows) {
      if (arrow.phase == _ArrowPhase.flying) _drawArrow(canvas, arrow);
    }
    // 방패
    _drawShield(canvas);
    // 꽂힌 화살 (방패 앞). 방향은 문구("↑ 위로 밀어!" 등)로만 보여 주고 표시는 그리지 않는다.
    for (final arrow in _arrows) {
      if (arrow.phase == _ArrowPhase.holding) {
        _drawArrow(canvas, arrow, xOffset: _shakeOffset, showIndicator: false);
      }
    }

    if (_holdingArrow != null) {
      _drawHoldRing(canvas);
    }

    // 피격 플래시
    if (_hitFlash > 0) {
      _paintFlash.color =
          Colors.red.withValues(alpha: (_hitFlash / 0.4) * 0.35);
      canvas.drawRect(Rect.fromLTWH(0, 0, size.x, size.y), _paintFlash);
    }

    _drawParticles(canvas);
    _drawScore(canvas);
    _drawHud(canvas);
  }

  void _drawArrow(Canvas canvas, _ArrowData arrow,
      {double xOffset = 0, bool showIndicator = true}) {
    final cx = arrow.x + xOffset;
    final cy = arrow.y;
    const arrowW = 260.0;
    const arrowH = 80.0;
    const indicatorSize = 100.0;

    // 화살 스프라이트 (그림자로 가시성 향상)
    final arrowDst =
        Rect.fromCenter(center: Offset(cx, cy), width: arrowW, height: arrowH);
    final shadowDst = Rect.fromCenter(
        center: Offset(cx + 3, cy + 3), width: arrowW, height: arrowH);
    canvas.drawImageRect(_arrowImg, _arrowSrc, shadowDst, _paintShadow);
    canvas.drawImageRect(_arrowImg, _arrowSrc, arrowDst, _paintPlain);

    if (!showIndicator) return;

    // 방향 인디케이터 (화살 위쪽, 검정 원 배경으로 가시성 확보).
    // **환자가 힘을 줘야 하는 방향**을 가리킨다: 위에서 누르는 화살(isDown)이면 ↑, 아니면 ↓.
    // indicator.png는 아래(↓)를 가리키는 그림이므로 isDown일 때 뒤집는다.
    final indY = cy - arrowH / 2 - indicatorSize / 2 - 8;
    final indDst = Rect.fromCenter(
        center: Offset(cx, indY), width: indicatorSize, height: indicatorSize);

    canvas.drawCircle(Offset(cx, indY), indicatorSize / 2 + 6, _paintIndBg);

    canvas.save();
    if (arrow.isDown) {
      canvas.translate(cx, indY);
      canvas.scale(1, -1);
      canvas.translate(-cx, -indY);
    }
    canvas.drawImageRect(_indicatorImg, _indicatorSrc, indDst, _paintIndicator);
    canvas.restore();
  }

  void _drawShield(Canvas canvas) {
    final shieldX = size.x * 0.15 + _shakeOffset;
    final shieldY = size.y * 0.1 + (1.0 - currentPosition) * size.y * 0.8;
    final shieldW = _shieldW;
    final shieldH = _shieldH;

    final dst = Rect.fromCenter(
        center: Offset(shieldX, shieldY), width: shieldW, height: shieldH);

    // 손상 단계 스프라이트
    final idx = (5 - _wallHealth).clamp(0, 4);
    final img = _shieldImages[idx];
    final src =
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
    canvas.drawImageRect(img, src, dst, _paintPlain);

    // 홀드 중: 글로우 오버레이 (BlendMode.plus) + 펄스
    if (_holdingArrow != null) {
      final pulse = (sin(_glowPulse) * 0.5 + 0.5);
      final glowSrc = Rect.fromLTWH(
          0, 0, _shieldGlow.width.toDouble(), _shieldGlow.height.toDouble());
      _paintGlow.color = Colors.white.withValues(alpha: 0.4 + pulse * 0.4);
      canvas.drawImageRect(_shieldGlow, glowSrc, dst, _paintGlow);
    }
  }

  void _drawHoldRing(Canvas canvas) {
    final holding = _holdingArrow!;
    final h = size.y;
    final shieldX = size.x * 0.15;
    final shieldY = h * 0.1 + (1.0 - currentPosition) * h * 0.8;

    final ringRadius = _shieldW * 0.7;
    final progress = externalHold
        ? externalProgress.clamp(0.0, 1.0)
        : (_holdTimer / _holdRequired).clamp(0.0, 1.0);

    // 배경 링
    canvas.drawCircle(Offset(shieldX, shieldY), ringRadius, _paintRingBg);

    // 진행 링
    canvas.drawArc(
      Rect.fromCircle(center: Offset(shieldX, shieldY), radius: ringRadius),
      -pi / 2,
      2 * pi * progress,
      false,
      _paintRingFg,
    );

    // 저항 방향 힌트 (화살 반대 방향)
    final hint = externalHold
        ? (holding.isDown ? '↑ 위로 밀어!' : '↓ 아래로 눌러!')
        : (holding.isDown ? '↑ 버텨!' : '↓ 버텨!');
    _tpHoldHint.render(
        canvas, hint, Vector2(shieldX, shieldY - ringRadius - 24),
        anchor: Anchor.center);

    if (externalHold) _drawEffortGauge(canvas, shieldX + ringRadius + 30, shieldY);
  }

  /// 버티기 힘 막대: 아래가 0, 가운데 노란 선이 판정 기준(1.0), 위가 2배.
  void _drawEffortGauge(Canvas canvas, double x, double cy) {
    const h = 200.0, w = 22.0;
    final top = (cy - h / 2).clamp(10.0, size.y - h - 10);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, top, w, h), const Radius.circular(6)),
        _paintIndBg);
    final e = externalEffort.clamp(0.0, 2.0);
    final barH = h * e / 2;
    canvas.drawRect(
        Rect.fromLTWH(x + 3, top + h - barH, w - 6, barH),
        Paint()..color = e >= 1.0 ? Colors.cyanAccent : Colors.white70);
    canvas.drawLine(Offset(x - 6, top + h / 2), Offset(x + w + 6, top + h / 2),
        Paint()
          ..color = Colors.amber
          ..strokeWidth = 3);
  }

  void _drawScore(Canvas canvas) {
    _tpScore.render(canvas, '점수: $score', Vector2(size.x - 16, 16),
        anchor: Anchor.topRight);
  }

  void _drawHud(Canvas canvas) {
    // 막은 화살 수 / 목표 (상단 중앙)
    _tpHudLabel.render(canvas, '막은 화살', Vector2(size.x / 2, 6),
        anchor: Anchor.topCenter);
    _tpHudCount.render(
        canvas, '$_blockedCount / $_clearTarget', Vector2(size.x / 2, 42),
        anchor: Anchor.topCenter);

    // 설정 화면에서 선택한 게임시간을 기준으로 한 실시간 남은 시간.
    // ceil()을 사용해 실제 종료 직전까지 1초로 보이고 음수가 표시되지 않게 한다.
    final remainingSeconds = max(0.0, _timeLeft).ceil();
    final timerX = size.x * 0.75;
    _tpHudLabel.render(canvas, '남은 시간 (s)', Vector2(timerX, 6),
        anchor: Anchor.topCenter);
    _tpHudCount.render(canvas, '$remainingSeconds', Vector2(timerX, 42),
        anchor: Anchor.topCenter);

    // 목숨 아이콘 스프라이트 (상단 좌측)
    const iconSize = 52.0;
    const spacing = 62.0;
    const startX = 20.0;
    const topY = 16.0;

    for (int i = 0; i < 5; i++) {
      final cx = startX + i * spacing + iconSize / 2;
      final iconDst = Rect.fromCenter(
          center: Offset(cx, topY + iconSize / 2),
          width: iconSize,
          height: iconSize);
      canvas.drawImageRect(
        _lifeIconImg,
        _lifeIconSrc,
        iconDst,
        i < _wallHealth ? _paintLifeOn : _paintLifeOff,
      );
    }
  }

  void setSimPosition(double v) {
    currentPosition = v.clamp(0.0, 1.0);
  }

  void endGame() {
    if (_hasEnded) return;
    _hasEnded = true;
    isRunning = false;
    _sub?.cancel();
    FlameAudio.bgm.stop();
    _sfx(_blockedCount >= _clearTarget
        ? '100-CC0-SFX/gong_01.ogg' // 클리어
        : '100-CC0-SFX/door_close_04.ogg'); // 게임오버
    final result = GameResult(
      gameId: 'shield_guard',
      score: score,
      maxPossibleScore: _clearTarget * 10,
      accuracy: GameResult.accuracyFromCounts(
        hits: _blockedCount,
        misses: _failedCount,
      ),
      duration: Duration(milliseconds: (_elapsedSeconds * 1000).round()),
      difficultyLevel: config.difficultyLevel,
      bodyPart: config.bodyPart,
      timestamp: DateTime.now(),
      calibrationMin: config.normalizer.minAngle,
      calibrationMax: config.normalizer.maxAngle,
      hits: _blockedCount,
      misses: _failedCount,
    );
    onGameEnd(result);
  }

  @override
  void onRemove() {
    _sub?.cancel();
    FlameAudio.bgm.stop();
    for (final p in _sfxPlayers.values) {
      p.dispose();
    }
    super.onRemove();
  }
}

// ── Flutter 래퍼 ───────────────────────────────────────────────────────────

/// 부딪히면 버티기의 진행 단계.
/// starting: 명령을 보내고 펌웨어가 힘주기로 들어가기를 기다림 / holding: 버티는 중 /
/// releasing: stop → arom,here 보내는 중.
enum _IsoStage { idle, starting, holding, releasing }

class ShieldGuardGame extends StatefulWidget {
  final BluetoothService bluetoothService;
  final GameConfig config;
  final ShieldMode mode;

  const ShieldGuardGame({
    super.key,
    required this.bluetoothService,
    required this.config,
    this.mode = ShieldMode.arom,
  });

  @override
  State<ShieldGuardGame> createState() => _ShieldGuardGameState();
}

class _ShieldGuardGameState extends State<ShieldGuardGame> {
  late ShieldGuardFlameGame _game;
  late GameMotorController _motor;
  double _simValue = 0.5;
  bool _isSim = false;
  final ValueNotifier<HomingStatus?> _homing = ValueNotifier(null);

  // ── 부딪히면 버티기 (ShieldMode.aromIsometric) ──
  // 흐름: AROM 중 화살 충돌 → `isometric,<유지초>`(제자리 고정) → 첫 힘주기가 끝나면
  //   `stop` → `arom,here`(제자리 AROM). 펌웨어는 3회 반복하므로 앱이 첫 회에서 끊는다.
  bool get _isIso => widget.mode == ShieldMode.aromIsometric;

  /// 비상정지 버튼으로 끝났는가. 이때는 게임이 끝나도 팔을 시작자세로 옮기지 않는다.
  bool _emergency = false;
  _IsoStage _isoStage = _IsoStage.idle;
  ShieldIsoHoldJudge? _isoJudge;
  StreamSubscription<RobotTelemetryFrame>? _isoSub;
  async.Timer? _isoTimer;
  DateTime _isoLastLog = DateTime.fromMillisecondsSinceEpoch(0);
  double _isoSimStart = 0.5; // 시뮬레이터: 버티기 시작 순간의 슬라이더 값
  double get _isoHoldSeconds =>
      shieldIsoHoldSeconds(widget.config.difficultyLevel);
  double get _isoThresholdNm =>
      shieldIsoThresholdNm(widget.config.difficultyLevel);

  @override
  void initState() {
    super.initState();
    _isSim = !widget.bluetoothService.isConnected();
    _motor = GameMotorController(bt: widget.bluetoothService);

    // Jetson으로부터 전송되는 모터 [0]번의 Pos 데이터를 파싱하여 높이 매핑
    final stream = _isSim
        ? null
        : widget.bluetoothService.telemetryStream
            .map((frame) {
              _motor.notifyDataReceived();
              return frame;
            })
            .map((frame) => frame.jointForPart(widget.config.bodyPart))
            .where((joint) => joint != null && joint.online)
            .map((joint) => RobotProtocol.toUiDegrees(
                widget.config.bodyPart, joint!.positionDegrees))
            .map(widget.config.normalizer.normalize);

    _game = ShieldGuardFlameGame(
      inputStream: stream,
      config: widget.config,
      startPaused: !_isSim,
      externalHold: _isIso,
      onExternalHoldStart: _isIso ? _onIsoHoldStart : null,
      onGameEnd: (r) => unawaited(_finishGame(r)),
    );

    if (_isIso && !_isSim) {
      _isoSub = widget.bluetoothService.telemetryStream.listen(_onIsoFrame);
    }
    if (!_isSim) {
      unawaited(_startAromAndRun());
      _motor.startWatchdog();
    }
  }

  /// 게임이 끝나면(시간 종료, 목표 달성, 게임오버, 정지 버튼) 팔을 시작자세로 되돌린 뒤
  /// 결과 화면으로 간다. 비상정지로 끝났으면 팔을 움직이지 않는다.
  Future<void> _finishGame(GameResult r) async {
    _stopIso();
    if (!_isSim && !_emergency && widget.bluetoothService.isConnected()) {
      const title = '시작자세로 돌아가는 중입니다';
      _homing.value = const HomingStatus(title: title);
      await _motor.returnToStartPosture(widget.config.bodyPart, onAngle: (deg) {
        if (mounted) _homing.value = HomingStatus(title: title, angleDegrees: deg);
      });
    } else {
      await _motor.safeStop();
    }
    _motor.dispose();
    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => GameResultScreen(result: r)),
      );
    }
  }

  // ── 부딪히면 버티기: 실기기·시뮬레이터 공통 ──

  void _onIsoHoldStart(bool isDown) {
    if (_isoStage != _IsoStage.idle || _game.hasEnded) return;
    _isoJudge = ShieldIsoHoldJudge(
      upSign: shieldIsoUpSign(widget.config.bodyPart),
      pushUp: isDown, // 위에서 누르는 화살이면 위로 밀어야 막는다
      thresholdNm: _isoThresholdNm,
      holdSeconds: _isoHoldSeconds,
    );
    if (_isSim) return _startIsoSim();
    unawaited(_startIsoOnRobot());
  }

  Future<void> _startIsoOnRobot() async {
    _isoStage = _IsoStage.starting;
    debugPrint('[SHIELD ISO] hit: hold ${_isoHoldSeconds}s, '
        'threshold ${_isoThresholdNm}Nm, pushUp ${_isoJudge!.pushUp}');
    if (!await _motor.startIsometricInPlace(_isoHoldSeconds)) {
      return _isoFailed('버티기 명령을 보내지 못했습니다.');
    }
    // 펌웨어가 힘주기 단계로 들어가는지 본다. 응답이 없으면 구버전 펌웨어일 수 있다.
    _isoTimer = async.Timer(const Duration(milliseconds: 1500), () {
      if (_isoStage == _IsoStage.starting) {
        _isoFailed('제자리 버티기 명령에 응답이 없습니다. '
            '젯슨 노드와 Portenta 펌웨어가 411a4e7(arom,here) 이후 버전인지 확인하세요.');
      }
    });
  }

  void _onIsoFrame(RobotTelemetryFrame frame) {
    if (_isoStage == _IsoStage.idle || _isoStage == _IsoStage.releasing) return;
    final joint = frame.jointForPart(widget.config.bodyPart);
    final iso = joint?.isometric;
    if (joint == null || !joint.online || iso == null) return;
    final now = DateTime.now();

    if (_isoStage == _IsoStage.starting) {
      if (iso.phase != IsometricPhase.holding) return;
      _isoTimer?.cancel();
      _isoStage = _IsoStage.holding;
      // 안전: 펌웨어 단계가 바뀌지 않아도 유지 시간 + 1초가 지나면 끊는다.
      _isoTimer = async.Timer(
          Duration(milliseconds: (_isoHoldSeconds * 1000).round() + 1000),
          () => _releaseIso());
      debugPrint('[SHIELD ISO] holding started');
    }

    if (iso.phase == IsometricPhase.holding) {
      final judge = _isoJudge!;
      judge.add(now, joint.measuredTorqueNm);
      _game.externalProgress = judge.progress;
      _game.externalEffort = judge.effort;
      if (now.difference(_isoLastLog).inMilliseconds >= 250) {
        _isoLastLog = now;
        debugPrint('[SHIELD ISO] tau ${joint.measuredTorqueNm.toStringAsFixed(2)} Nm, '
            'base ${judge.baselineNm?.toStringAsFixed(2) ?? '-'}, '
            'effort ${judge.effort.toStringAsFixed(2)}, '
            'progress ${judge.progress.toStringAsFixed(2)}');
      }
    } else {
      // 첫 힘주기가 끝났다 (resting / completed / idle).
      _releaseIso();
    }
  }

  /// 첫 힘주기가 끝나면: 판정 → `stop` → `arom,here` (제자리 AROM 재개).
  Future<void> _releaseIso() async {
    if (_isoStage == _IsoStage.idle || _isoStage == _IsoStage.releasing) return;
    _isoStage = _IsoStage.releasing;
    _isoTimer?.cancel();
    final success = _isoJudge?.success ?? false;
    debugPrint('[SHIELD ISO] release: ${success ? 'success' : 'fail'}');
    _game.finishExternalHold(success: success);
    if (!_isSim && !_game.hasEnded) {
      await _motor.safeStop(); // 현재 모드가 isometric이면 isom_stop
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!mounted || _game.hasEnded) return;
      await _motor.resumeAromInPlace();
    }
    _isoStage = _IsoStage.idle;
  }

  /// 명령 실패·무응답: 팔을 그 자리에 고정하고 게임을 멈춘 뒤 나가기를 안내한다.
  Future<void> _isoFailed(String reason) async {
    _isoTimer?.cancel();
    _isoStage = _IsoStage.releasing;
    debugPrint('[SHIELD ISO] failed: $reason');
    _game.isRunning = false;
    await _motor.safeStop();
    if (mounted) {
      _homing.value =
          HomingStatus(failure: reason, title: '버티기를 시작하지 못했습니다');
    }
  }

  void _stopIso() {
    _isoTimer?.cancel();
    _isoSub?.cancel();
    _isoSub = null;
  }

  // 시뮬레이터: 버티는 동안 슬라이더를 위로 올리면 "위로 미는 힘"이다.
  void _startIsoSim() {
    _isoStage = _IsoStage.holding;
    _isoSimStart = _simValue;
    final upSign = shieldIsoUpSign(widget.config.bodyPart);
    final end = DateTime.now()
        .add(Duration(milliseconds: (_isoHoldSeconds * 1000).round()));
    _isoTimer = async.Timer.periodic(const Duration(milliseconds: 50), (t) {
      final now = DateTime.now();
      if (_game.hasEnded) return t.cancel();
      // 슬라이더 변화 0.25 = 판정 기준 1배
      final upNm = (_simValue - _isoSimStart) * 4 * _isoThresholdNm;
      final judge = _isoJudge!;
      judge.add(now, upNm * upSign);
      _game.externalProgress = judge.progress;
      _game.externalEffort = judge.effort;
      if (now.isAfter(end)) {
        t.cancel();
        _releaseIso();
      }
    });
  }

  /// 관절을 고르고 능동 운동(AROM)을 시작한 뒤, 펌웨어가 팔을 시작자세로 옮기는 호밍이
  /// 끝나면 게임을 돌린다. 호밍 중에는 화살이 나오지 않는다.
  /// 예전에는 isometric으로 ROM 가운데까지 옮긴 뒤 시작했지만, 15초 안에 도착하지 못하면
  /// 게임이 시작되지 않았고, 도착해도 이어지는 AROM이 시작자세로 되돌렸다.
  Future<void> _startAromAndRun() async {
    final part = widget.config.bodyPart;
    _homing.value = const HomingStatus();
    if (!await _motor.selectJoint(part)) return _homingFailed('관절 선택 명령을 보내지 못했습니다');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (!mounted) return;
    if (!await _motor.startArom()) return _homingFailed('운동 시작 명령을 보내지 못했습니다');
    final ok = await _motor.waitForStartPosture(part, onAngle: (deg) {
      if (mounted) _homing.value = HomingStatus(angleDegrees: deg);
    });
    if (!mounted) return;
    if (!ok) {
      await _motor.safeStop();
      return _homingFailed('30초 안에 도착하지 않았습니다. 로봇 상태를 확인한 뒤 다시 시작하세요.');
    }
    _homing.value = null;
    _game.isRunning = true;
  }

  void _homingFailed(String reason) {
    if (mounted) _homing.value = HomingStatus(failure: reason);
  }

  @override
  void dispose() {
    _stopIso();
    _motor.safeStop();
    _motor.dispose();
    _homing.dispose();
    super.dispose();
  }

  double get _homingTargetDegrees {
    final part = widget.config.bodyPart;
    final id = RobotProtocol.jointIds[part] ?? 0;
    return RobotProtocol.toUiDegrees(part, RobotProtocol.startPostureDegrees(part)[id]);
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context)!;
    return Scaffold(
      body: Stack(children: [
        Column(children: [
          Expanded(child: GameWidget(game: _game)),
          if (_isSim) _buildSlider(),
          _buildControlBar(loc),
        ]),
        // 비상정지 버튼은 호밍 화면 위에 있어야 한다 (아래 Positioned가 나중에 그려진다).
        Positioned.fill(
          child: HomingOverlay(
            status: _homing,
            targetDegrees: _homingTargetDegrees,
            onExit: () => Navigator.pop(context),
          ),
        ),
        Positioned(
          right: 16,
          bottom: 80,
          child: FloatingActionButton(
            backgroundColor: Colors.red,
            onPressed: () {
              _emergency = true;
              _motor.emergencyStop();
              _game.endGame();
            },
            child: const Icon(Icons.stop, color: Colors.white, size: 32),
          ),
        ),
      ]),
    );
  }

  Widget _buildSlider() {
    return Container(
      color: const Color(0xFF0D1117),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 3),
      child: Row(children: [
        const Text('⬇', style: TextStyle(color: Colors.white54)),
        Expanded(
          child: SliderTheme(
            data: const SliderThemeData(
              thumbShape: RoundSliderThumbShape(enabledThumbRadius: 16),
              trackHeight: 8,
              activeTrackColor: Colors.cyanAccent,
              thumbColor: Colors.white,
              inactiveTrackColor: Colors.white24,
            ),
            child: Slider(
              value: _simValue,
              onChanged: (v) {
                setState(() => _simValue = v);
                // 버티는 동안 팔은 고정되어 있고, 슬라이더는 힘을 뜻한다.
                if (_isoStage == _IsoStage.idle) _game.setSimPosition(v);
              },
            ),
          ),
        ),
        const Text('⬆', style: TextStyle(color: Colors.white54)),
      ]),
    );
  }

  Widget _buildControlBar(AppLocalizations loc) {
    return Container(
      color: const Color(0xFF0D1117),
      padding: const EdgeInsets.only(bottom: 6, top: 2),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.white12,
            foregroundColor: Colors.white,
          ),
          // 호밍 중에는 누르지 못하게 한다 (누르면 호밍이 끝나기 전에 게임이 시작된다).
          // 버티는 중에도 누르지 못하게 한다 (로봇은 고정 상태로 남는다).
          onPressed: () {
            if (_homing.value == null && _isoStage == _IsoStage.idle) {
              _game.isRunning = !_game.isRunning;
            }
          },
          icon: const Icon(Icons.pause),
          label: Text(loc.pauseGame),
        ),
        const SizedBox(width: 16),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.redAccent,
            side: const BorderSide(color: Colors.redAccent),
          ),
          // 정지 = 게임을 끝내고 시작자세로 복귀 (_finishGame). 즉시 멈춤은 비상정지 버튼.
          onPressed: () => _game.endGame(),
          icon: const Icon(Icons.stop),
          label: Text(loc.stop),
        ),
      ]),
    );
  }
}

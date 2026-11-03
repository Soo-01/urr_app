import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 게임 시작 전 호밍(로봇이 팔을 시작자세로 옮기는 단계)의 진행 상태.
class HomingStatus {
  const HomingStatus({this.angleDegrees, this.failure, this.title});

  /// 제목을 바꿀 때만 쓴다. null이면 진행 중·실패에 맞는 기본 제목을 쓴다.
  final String? title;

  /// 선택 관절의 현재 각도 (UI 기준 도). 아직 데이터가 없으면 null.
  final double? angleDegrees;

  /// 실패했을 때 보여 줄 이유. null이면 진행 중.
  final String? failure;
}

/// 호밍 중에는 게임 화면 위를 덮고, 실패하면 나가기 버튼을 보여 준다.
/// [status]가 null이면 아무것도 그리지 않는다.
class HomingOverlay extends StatelessWidget {
  const HomingOverlay({
    super.key,
    required this.status,
    required this.targetDegrees,
    required this.onExit,
  });

  final ValueListenable<HomingStatus?> status;
  final double targetDegrees;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<HomingStatus?>(
      valueListenable: status,
      builder: (context, s, _) {
        if (s == null) return const SizedBox.shrink();
        final failed = s.failure != null;
        final angle = s.angleDegrees;
        return Container(
          color: Colors.black.withValues(alpha: 0.7),
          alignment: Alignment.center,
          child: Container(
            width: 520,
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: const Color(0xFF1E2430),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(failed ? Icons.error_outline : Icons.settings_backup_restore,
                  size: 56,
                  color: failed ? Colors.redAccent : Colors.cyanAccent),
              const SizedBox(height: 16),
              Text(
                  s.title ??
                      (failed ? '시작자세에 도착하지 못했습니다' : '시작자세로 이동 중입니다'),
                  style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: Colors.white)),
              const SizedBox(height: 12),
              Text(failed ? s.failure! : '팔에 힘을 빼고 기다려 주세요',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 20, color: Colors.white70)),
              if (!failed) ...[
                const SizedBox(height: 20),
                Text(
                    angle == null
                        ? '로봇 데이터를 기다리는 중'
                        : '현재 ${angle.toStringAsFixed(0)}°  →  목표 ${targetDegrees.toStringAsFixed(0)}°',
                    style: const TextStyle(
                        fontSize: 24,
                        color: Colors.white,
                        fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox(height: 16),
                const LinearProgressIndicator(color: Colors.cyanAccent),
              ] else ...[
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54)),
                  onPressed: onExit,
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('나가기'),
                ),
              ],
            ]),
          ),
        );
      },
    );
  }
}

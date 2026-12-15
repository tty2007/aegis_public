import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../services/auth_space_service.dart';
import '../services/haptic_engine.dart';

class RomanticHeartOverlay {
  static OverlayEntry? _activeEntry;

  /// 检测是否命中「我爱你」及其常见 ASR 同音识别结果
  static bool isLoveEasterEgg(String rawText) {
    final cleaned = rawText
        .replaceAll(RegExp(r'[，,。！!？?、\s~～]'), '')
        .trim();
    if (cleaned.isEmpty) return false;

    final pattern = RegExp(r'(?:我|偶)爱(?:你|泥|妮|拟)');
    return pattern.hasMatch(cleaned);
  }

  /// 动态读取当前空间搭档昵称生成告白文案，适配公开版所有用户
  static String buildMessageForRole([String userRole = ""]) {
    final partner = (AuthSpaceService.instance.partnerNickname ?? "").trim();
    if (partner.isNotEmpty) {
      return "$partner我也爱你 ❤️";
    }
    return "我也超级爱你 ❤️";
  }

  /// 在最顶层 Overlay 播放全屏爱心浪漫动画，3.6 秒后自动淡出销毁
  static void show(
      BuildContext context, {
        String userRole = "",
        String? customMessage,
      }) {
    _activeEntry?.remove();
    _activeEntry = null;

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    final finalMessage = customMessage ?? buildMessageForRole(userRole);
    unawaited(HapticEngine.instance.heartbeatNudge());

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _RomanticHeartLayer(
        message: finalMessage,
        onFinished: () {
          if (_activeEntry == entry) {
            _activeEntry?.remove();
            _activeEntry = null;
          }
        },
      ),
    );

    _activeEntry = entry;
    overlay.insert(entry);
  }
}

class _HeartParticle {
  final double xRatio;
  final double speed;
  final double size;
  final double swayAmp;
  final double swayPhase;
  final double delay;
  final Color color;

  const _HeartParticle({
    required this.xRatio,
    required this.speed,
    required this.size,
    required this.swayAmp,
    required this.swayPhase,
    required this.delay,
    required this.color,
  });
}

class _RomanticHeartLayer extends StatefulWidget {
  final String message;
  final VoidCallback onFinished;

  const _RomanticHeartLayer({
    required this.message,
    required this.onFinished,
  });

  @override
  State<_RomanticHeartLayer> createState() => _RomanticHeartLayerState();
}

class _RomanticHeartLayerState extends State<_RomanticHeartLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  );

  late final List<_HeartParticle> _particles;

  @override
  void initState() {
    super.initState();
    final rnd = math.Random(2026);
    const palette = [
      Color(0xFFFF2E63),
      Color(0xFFFF5C8A),
      Color(0xFFFF85A1),
      Color(0xFFF43F5E),
      Color(0xFFFB7185),
      Color(0xFFFFB3C6),
    ];

    _particles = List.generate(34, (i) {
      return _HeartParticle(
        xRatio: 0.06 + rnd.nextDouble() * 0.88,
        speed: 0.75 + rnd.nextDouble() * 0.65,
        size: 16.0 + rnd.nextDouble() * 24.0,
        swayAmp: 12.0 + rnd.nextDouble() * 22.0,
        swayPhase: rnd.nextDouble() * math.pi * 2,
        delay: rnd.nextDouble() * 0.38,
        color: palette[i % palette.length],
      );
    });

    _ctrl.forward().whenComplete(() {
      if (mounted) widget.onFinished();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final t = _ctrl.value;
          double globalOpacity = 1.0;
          if (t < 0.12) {
            globalOpacity = (t / 0.12).clamp(0.0, 1.0);
          } else if (t > 0.78) {
            globalOpacity = ((1.0 - t) / 0.22).clamp(0.0, 1.0);
          }

          final beatWave = math.sin(t * math.pi * 8);
          final heartScale = 1.0 + (beatWave > 0 ? beatWave * 0.14 : 0.0);

          return Opacity(
            opacity: globalOpacity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, -0.08),
                      radius: 0.95,
                      colors: [
                        const Color(0xFFFF2E63).withValues(alpha: 0.24),
                        const Color(0xFFFF85A1).withValues(alpha: 0.10),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
                CustomPaint(
                  painter: _FloatingHeartsPainter(
                    progress: t,
                    particles: _particles,
                  ),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.scale(
                        scale: heartScale,
                        child: Container(
                          width: 108,
                          height: 108,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFFFF2E63), Color(0xFFFF758F)],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFFFF2E63).withValues(alpha: 0.55),
                                blurRadius: 34,
                                spreadRadius: 6,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.favorite_rounded,
                            color: Colors.white,
                            size: 58,
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: const Color(0xFFFF5C8A).withValues(alpha: 0.5),
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF2E63).withValues(alpha: 0.25),
                              blurRadius: 20,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Text(
                          widget.message,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFFE11D48),
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _FloatingHeartsPainter extends CustomPainter {
  final double progress;
  final List<_HeartParticle> particles;

  _FloatingHeartsPainter({
    required this.progress,
    required this.particles,
  });

  void _drawHeart(Canvas canvas, Offset center, double size, Paint paint) {
    final path = Path();
    final w = size;
    final h = size;
    final topY = center.dy - h * 0.3;

    path.moveTo(center.dx, topY + h * 0.28);
    path.cubicTo(
      center.dx - w * 0.5,
      topY - h * 0.22,
      center.dx - w * 0.95,
      topY + h * 0.35,
      center.dx,
      topY + h * 0.92,
    );
    path.cubicTo(
      center.dx + w * 0.95,
      topY + h * 0.35,
      center.dx + w * 0.5,
      topY - h * 0.22,
      center.dx,
      topY + h * 0.28,
    );
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;

    for (final p in particles) {
      final localT = ((progress - p.delay) / (1.0 - p.delay)).clamp(0.0, 1.0);
      if (localT <= 0.0) continue;

      final startY = size.height + p.size;
      final endY = -p.size * 2;
      final y = startY + (endY - startY) * Curves.easeOut.transform(localT * p.speed.clamp(0.6, 1.0));
      final swayX = math.sin(localT * math.pi * 3.5 + p.swayPhase) * p.swayAmp;
      final x = size.width * p.xRatio + swayX;

      final alpha = (1.0 - localT * 0.45).clamp(0.0, 0.92);
      paint.color = p.color.withValues(alpha: alpha);
      _drawHeart(canvas, Offset(x, y), p.size, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _FloatingHeartsPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 空间配对成功庆祝动效：两个笑脸从左右滑向中间轻轻“贴贴”，绽放四芒星芒后缓缓退场
class PairingCelebrationOverlay {
  static Future<void> show(
    BuildContext context, {
    String? partnerName,
  }) async {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    final completer = _CelebrationEntryController();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _PairingCelebrationWidget(
        partnerName: partnerName,
        onComplete: () {
          entry.remove();
          completer.done();
        },
      ),
    );
    overlay.insert(entry);
    await completer.future;
  }
}

class _CelebrationEntryController {
  bool _completed = false;
  void Function()? _listener;

  Future<void> get future async {
    if (_completed) return;
    await Future.doWhile(() async {
      await Future.delayed(const Duration(milliseconds: 20));
      return !_completed;
    });
  }

  void done() {
    _completed = true;
    _listener?.call();
  }
}

class _PairingCelebrationWidget extends StatefulWidget {
  final String? partnerName;
  final VoidCallback onComplete;

  const _PairingCelebrationWidget({
    this.partnerName,
    required this.onComplete,
  });

  @override
  State<_PairingCelebrationWidget> createState() =>
      _PairingCelebrationWidgetState();
}

class _PairingCelebrationWidgetState extends State<_PairingCelebrationWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _bumped = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    )
      ..addListener(() {
        if (!_bumped && _ctrl.value >= 0.44) {
          _bumped = true;
          HapticFeedback.mediumImpact();
        }
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          widget.onComplete();
        }
      });
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark
        ? const Color(0xFF0F172A).withValues(alpha: 0.78)
        : const Color(0xFFEFF6FF).withValues(alpha: 0.84);
    final leftColor = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    final rightColor = const Color(0xFF10B981);
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);

    return IgnorePointer(
      child: Material(
        color: Colors.transparent,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final t = _ctrl.value;

            // 整体透明度：快速淡入，末尾 22% 柔化退场
            final fadeIn = (t / 0.14).clamp(0.0, 1.0);
            final fadeOut = t > 0.78 ? ((1.0 - t) / 0.22).clamp(0.0, 1.0) : 1.0;
            final overlayAlpha = fadeIn * fadeOut;

            // 滑入碰撞进度：0 -> 0.44 从两侧滑到中心轻轻贴贴
            final slideT = Curves.easeOutBack
                .transform((t / 0.44).clamp(0.0, 1.0))
                .clamp(0.0, 1.05);
            final distance = 138.0 * (1.0 - slideT) + 26.0;

            // 碰撞瞬间轻盈弹缩 + 略微向彼此倾斜
            double bounce = 0.0;
            if (t >= 0.42 && t <= 0.68) {
              final bt = (t - 0.42) / 0.26;
              bounce = sin(bt * pi) * 0.14;
            }
            final tilt = (t < 0.44 ? 0.10 : 0.14) * slideT;

            // 星芒绽放（0.42 -> 0.90）
            final burstT = ((t - 0.42) / 0.48).clamp(0.0, 1.0);

            return Opacity(
              opacity: overlayAlpha,
              child: Container(
                color: bgColor,
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 300,
                      height: 150,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (burstT > 0.0)
                            CustomPaint(
                              size: const Size(300, 150),
                              painter: _SparkleBurstPainter(
                                progress: burstT,
                                isDark: isDark,
                              ),
                            ),
                          // 左侧笑脸
                          Transform.translate(
                            offset: Offset(-distance, -bounce * 18),
                            child: Transform.rotate(
                              angle: tilt,
                              child: Transform.scale(
                                scaleX: 1.0 - bounce * 0.35,
                                scaleY: 1.0 + bounce * 0.45,
                                child: SizedBox(
                                  width: 68,
                                  height: 68,
                                  child: CustomPaint(
                                    painter: _CelebrationSmilePainter(
                                      color: leftColor,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // 右侧笑脸
                          Transform.translate(
                            offset: Offset(distance, -bounce * 18),
                            child: Transform.rotate(
                              angle: -tilt,
                              child: Transform.scale(
                                scaleX: 1.0 - bounce * 0.35,
                                scaleY: 1.0 + bounce * 0.45,
                                child: SizedBox(
                                  width: 68,
                                  height: 68,
                                  child: CustomPaint(
                                    painter: _CelebrationSmilePainter(
                                      color: rightColor,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Opacity(
                      opacity: ((t - 0.36) / 0.20).clamp(0.0, 1.0),
                      child: Text(
                        "已连接「${widget.partnerName ?? "搭档"}」",
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: textColor,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _CelebrationSmilePainter extends CustomPainter {
  final Color color;

  const _CelebrationSmilePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final eyePaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(w * 0.32, h * 0.34),
          width: w * 0.13,
          height: h * 0.22,
        ),
        const Radius.circular(999),
      ),
      eyePaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(w * 0.68, h * 0.34),
          width: w * 0.13,
          height: h * 0.22,
        ),
        const Radius.circular(999),
      ),
      eyePaint,
    );

    final mouthPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.098
      ..strokeCap = StrokeCap.round;

    final path = Path()
      ..moveTo(w * 0.22, h * 0.62)
      ..quadraticBezierTo(w * 0.5, h * 0.90, w * 0.78, h * 0.62);
    canvas.drawPath(path, mouthPaint);
  }

  @override
  bool shouldRepaint(covariant _CelebrationSmilePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _SparkleBurstPainter extends CustomPainter {
  final double progress;
  final bool isDark;

  _SparkleBurstPainter({
    required this.progress,
    required this.isDark,
  });

  static const List<Color> _colors = [
    Color(0xFF10B981),
    Color(0xFF38BDF8),
    Color(0xFFFBBF24),
    Color(0xFFF472B6),
  ];

  void _drawStar(Canvas canvas, Offset c, double r, Paint paint) {
    final inner = r * 0.24;
    final p = Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx + inner * 0.5, c.dy - inner * 0.5, c.dx + r * 0.85, c.dy)
      ..quadraticBezierTo(c.dx + inner * 0.5, c.dy + inner * 0.5, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx - inner * 0.5, c.dy + inner * 0.5, c.dx - r * 0.85, c.dy)
      ..quadraticBezierTo(c.dx - inner * 0.5, c.dy - inner * 0.5, c.dx, c.dy - r)
      ..close();
    canvas.drawPath(p, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final eased = Curves.easeOutCubic.transform(progress);
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    final paint = Paint()..style = PaintingStyle.fill;

    const count = 8;
    for (int i = 0; i < count; i++) {
      final angle = (i / count) * pi * 2 - pi / 2;
      final dist = 16.0 + eased * (i.isEven ? 68.0 : 48.0);
      final pos = center + Offset(cos(angle) * dist, sin(angle) * dist * 0.72);
      final r = (i.isEven ? 9.5 : 6.8) * (0.45 + 0.55 * fade);
      paint.color = _colors[i % _colors.length].withValues(
        alpha: fade * (isDark ? 0.92 : 0.82),
      );
      _drawStar(canvas, pos, r, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SparkleBurstPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.isDark != isDark;
}

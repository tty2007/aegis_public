import 'dart:math' as math;
import 'package:flutter/material.dart';

class VividProgressRing extends StatefulWidget {
  final double progress;
  final bool isTong;

  const VividProgressRing({
    super.key,
    required this.progress,
    required this.isTong,
  });

  @override
  State< VividProgressRing > createState() => _VividProgressRingState();
}

class _VividProgressRingState extends State< VividProgressRing >
    with SingleTickerProviderStateMixin {
  late final AnimationController _celebrateCtrl;

  @override
  void initState() {
    super.initState();
    _celebrateCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
  }

  @override
  void didUpdateWidget(covariant VividProgressRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只有当完成度增加（完成新任务）时，触发庆祝弹跳与粒子礼花
    if (widget.progress > oldWidget.progress + 0.001) {
      _celebrateCtrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _celebrateCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = widget.isTong ? const Color(0xFF0284C7) : const Color(0xFFEC4899);
    final baseTextColor = dark ? Colors.white : const Color(0xFF0F172A);

    return AnimatedBuilder(
      animation: _celebrateCtrl,
      builder: (context, _) {
        final ct = _celebrateCtrl.value;
        // 阻尼正弦弹跳：1.0 -> 1.15 -> 0.96 -> 1.0
        final ringBounce = ct > 0.0 && ct < 1.0
            ? 1.0 + math.sin(ct * math.pi * 2.5) * 0.15 * (1.0 - ct)
            : 1.0;
        // 中心数字脉冲放大与高光变色
        final textPop = ct > 0.0 && ct < 1.0
            ? 1.0 + math.sin(ct * math.pi) * 0.24
            : 1.0;
        final highlightAmount = ct > 0.0 && ct < 1.0 ? math.sin(ct * math.pi) : 0.0;
        final celebrateColor = widget.progress >= 0.999
            ? const Color(0xFFF59E0B)
            : const Color(0xFF10B981);

        return Transform.scale(
          scale: ringBounce,
          child: SizedBox(
            width: 58,
            height: 58,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                // 庆祝光波与星芒粒子层
                if (ct > 0.0 && ct < 1.0)
                  CustomPaint(
                    size: const Size(74, 74),
                    painter: _RingCelebrationPainter(
                      progress: ct,
                      accentColor: primaryColor,
                      isAllDone: widget.progress >= 0.999,
                    ),
                  ),
                // 弹性过冲进度环与滚动数字
                TweenAnimationBuilder< double >(
                  tween: Tween< double >(end: widget.progress.clamp(0.0, 1.0)),
                  duration: const Duration(milliseconds: 580),
                  curve: Curves.easeOutBack,
                  builder: (context, rawAnimProgress, _) {
                    final safeProgress = rawAnimProgress.clamp(0.0, 1.0);
                    final pctText = "${(safeProgress * 100).round()}%";
                    final dynamicTextColor = Color.lerp(
                      widget.progress >= 0.999 ? const Color(0xFFF59E0B) : baseTextColor,
                      celebrateColor,
                      highlightAmount,
                    )!;

                    return SizedBox(
                      width: 56,
                      height: 56,
                      child: CustomPaint(
                        painter: _RingPainter(
                          progress: safeProgress,
                          isTong: widget.isTong,
                          dark: dark,
                        ),
                        child: Center(
                          child: Transform.scale(
                            scale: textPop,
                            child: Text(
                              pctText,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: dynamicTextColor,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RingCelebrationPainter extends CustomPainter {
  final double progress;
  final Color accentColor;
  final bool isAllDone;

  _RingCelebrationPainter({
    required this.progress,
    required this.accentColor,
    required this.isAllDone,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final fade = (1.0 - progress).clamp(0.0, 1.0);

    // 1. 外扩光波环（收窄扩散范围，紧贴进度环外沿）
    final waveRadius = 23.0 + progress * 7.5;
    canvas.drawCircle(
      center,
      waveRadius,
      Paint()
        ..color = (isAllDone ? const Color(0xFFF59E0B) : accentColor)
            .withValues(alpha: fade * 0.42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8 * fade,
    );

    // 2. 8 颗环绕绽放的小星芒（全程保持在光波环外侧）
    final palette = [
      accentColor,
      const Color(0xFF10B981),
      const Color(0xFFF59E0B),
      const Color(0xFF38BDF8),
    ];
    for (int i = 0; i < 8; i++) {
      final angle = (i * 45.0 - 90.0) * math.pi / 180.0;
      final dist = 27.5 + progress * 11.5;
      final pos = Offset(
        center.dx + math.cos(angle) * dist,
        center.dy + math.sin(angle) * dist,
      );
      canvas.drawCircle(
        pos,
        (i.isEven ? 2.4 : 1.7) * fade,
        Paint()..color = palette[i % palette.length].withValues(alpha: fade * 0.9),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingCelebrationPainter old) => old.progress != progress;
}

class _RingPainter extends CustomPainter {
  final double progress;
  final bool isTong;
  final bool dark;

  _RingPainter({required this.progress, required this.isTong, required this.dark});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const radius = 19.0;
    final trackPaint = Paint()
      ..color = dark ? Colors.white.withValues(alpha: 0.12) : Colors.black.withValues(alpha: 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.6;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress > 0.01) {
      final startCol = isTong ? const Color(0xFF38BDF8) : const Color(0xFFC084FC);
      final endCol = progress >= 0.995
          ? (isTong ? const Color(0xFFF59E0B) : const Color(0xFFF43F5E))
          : const Color(0xFFFBBF24);

      final rect = Rect.fromCircle(center: center, radius: radius);
      final arcPaint = Paint()
        ..shader = SweepGradient(
          colors: [endCol, startCol, endCol],
          transform: const GradientRotation(-math.pi / 2),
        ).createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 4.6;

      canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * progress, false, arcPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.progress != progress || old.isTong != isTong;
}

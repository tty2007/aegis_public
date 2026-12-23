import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 圣诞限定皮肤开关（默认 12 月 23 日 ~ 12 月 26 日自动开启）
class ChristmasSeason {
  /// 调试或远程控制时可改为 true 强制开启
  static bool forceEnable = false;

  static bool get isActive {
    if (forceEnable) return true;
    final now = DateTime.now();
    return now.month == 12 && now.day >= 23 && now.day <= 26;
  }
}

/// 1. 全屏轻盈飘雪覆盖层（六角雪花 + 柔和远景雪点，不拦截触摸事件）
class ChristmasSnowOverlay extends StatefulWidget {
  final int flakeCount;
  final bool enabled;

  const ChristmasSnowOverlay({
    super.key,
    this.flakeCount = 34,
    this.enabled = true,
  });

  @override
  State<ChristmasSnowOverlay> createState() => _ChristmasSnowOverlayState();
}

class _ChristmasSnowOverlayState extends State<ChristmasSnowOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<_SnowFlake> _flakes;
  final Random _rand = Random();
  double _elapsed = 0;

  @override
  void initState() {
    super.initState();
    _flakes = List.generate(widget.flakeCount, (_) => _SnowFlake.random(_rand));
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..addListener(() {
      _elapsed += 0.016;
      for (final f in _flakes) {
        f.y += f.speed;
        f.angle += f.spinSpeed;
        if (f.y > 1.05) {
          f.y = -0.05;
          f.x = _rand.nextDouble();
        }
      }
    });

    if (widget.enabled) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant ChristmasSnowOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.enabled && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            size: Size.infinite,
            painter: _SnowPainter(
              flakes: _flakes,
              elapsed: _elapsed,
              isDark: isDark,
            ),
          ),
        ),
      ),
    );
  }
}

class _SnowFlake {
  double x; // 0~1
  double y; // 0~1
  double angle;
  final double radius;
  final double speed;
  final double spinSpeed;
  final double swayAmp;
  final double swayFreq;
  final double phase;
  final double alpha;
  final bool isCrystal; // true = 六角雪花, false = 远景小雪点

  _SnowFlake({
    required this.x,
    required this.y,
    required this.angle,
    required this.radius,
    required this.speed,
    required this.spinSpeed,
    required this.swayAmp,
    required this.swayFreq,
    required this.phase,
    required this.alpha,
    required this.isCrystal,
  });

  factory _SnowFlake.random(Random r) {
    final isCrystal = r.nextDouble() < 0.62;
    return _SnowFlake(
      x: r.nextDouble(),
      y: r.nextDouble(),
      angle: r.nextDouble() * pi * 2,
      radius: isCrystal
          ? (4.2 + r.nextDouble() * 4.0)
          : (1.6 + r.nextDouble() * 1.8),
      speed: isCrystal
          ? (0.0009 + r.nextDouble() * 0.0014)
          : (0.0006 + r.nextDouble() * 0.0010),
      spinSpeed: (r.nextDouble() - 0.5) * 0.022,
      swayAmp: 0.008 + r.nextDouble() * 0.018,
      swayFreq: 0.6 + r.nextDouble() * 1.1,
      phase: r.nextDouble() * pi * 2,
      alpha: isCrystal
          ? (0.38 + r.nextDouble() * 0.42)
          : (0.24 + r.nextDouble() * 0.30),
      isCrystal: isCrystal,
    );
  }
}

class _SnowPainter extends CustomPainter {
  final List<_SnowFlake> flakes;
  final double elapsed;
  final bool isDark;

  _SnowPainter({
    required this.flakes,
    required this.elapsed,
    required this.isDark,
  });

  void _drawCrystal(Canvas canvas, Offset center, double r, double angle, Paint paint) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);

    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = (r * 0.16).clamp(0.85, 1.45)
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < 6; i++) {
      // 主枝
      canvas.drawLine(Offset.zero, Offset(0, -r), paint);
      // 靠外的 V 形侧枝
      final branchY = -r * 0.62;
      final branchLen = r * 0.34;
      canvas.drawLine(
        Offset(0, branchY),
        Offset(-branchLen * 0.72, branchY - branchLen * 0.68),
        paint,
      );
      canvas.drawLine(
        Offset(0, branchY),
        Offset(branchLen * 0.72, branchY - branchLen * 0.68),
        paint,
      );
      canvas.rotate(pi / 3);
    }

    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final baseColor = isDark ? Colors.white : const Color(0xFF9EC5E3);
    final crystalPaint = Paint();
    final dotPaint = Paint()..style = PaintingStyle.fill;

    for (final f in flakes) {
      final dx = (f.x + sin(elapsed * f.swayFreq + f.phase) * f.swayAmp) *
          size.width;
      final dy = f.y * size.height;
      final effectiveAlpha = isDark ? f.alpha * 0.65 : f.alpha * 0.72;
      final color = baseColor.withValues(alpha: effectiveAlpha);

      if (f.isCrystal) {
        crystalPaint.color = color;
        _drawCrystal(canvas, Offset(dx, dy), f.radius, f.angle, crystalPaint);
      } else {
        dotPaint.color = color;
        canvas.drawCircle(Offset(dx, dy), f.radius, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SnowPainter oldDelegate) => true;
}

/// 2. Logo 圣诞帽包装器：套在现有 Logo 外层即可，点击帽子会弹性晃动
class ChristmasHatLogo extends StatefulWidget {
  final Widget child;
  final double hatSize;
  final Offset offset;
  final double baseAngle;
  final bool enabled;

  const ChristmasHatLogo({
    super.key,
    required this.child,
    this.hatSize = 26,
    this.offset = const Offset(-6, -12),
    this.baseAngle = 0.24,
    this.enabled = true,
  });

  @override
  State<ChristmasHatLogo> createState() => _ChristmasHatLogoState();
}

class _ChristmasHatLogoState extends State<ChristmasHatLogo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wobbleCtrl;

  @override
  void initState() {
    super.initState();
    _wobbleCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
  }

  @override
  void dispose() {
    _wobbleCtrl.dispose();
    super.dispose();
  }

  void _triggerWobble() {
    if (!widget.enabled) return;
    HapticFeedback.lightImpact();
    _wobbleCtrl.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    // 把超出子组件边界的偏移量转化为真实布局空间，确保整个帽子都在点击热区内
    final double extraTop = widget.offset.dy < 0 ? -widget.offset.dy : 0.0;
    final double extraRight = widget.offset.dx < 0 ? -widget.offset.dx : 0.0;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(
          padding: EdgeInsets.only(top: extraTop, right: extraRight),
          child: widget.child,
        ),
        Positioned(
          top: widget.offset.dy < 0 ? 0.0 : widget.offset.dy,
          right: widget.offset.dx < 0 ? 0.0 : widget.offset.dx,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _triggerWobble,
            child: AnimatedBuilder(
              animation: _wobbleCtrl,
              builder: (context, child) {
                final t = _wobbleCtrl.value;
                final wobble = sin(t * pi * 4) * (1 - t) * 0.30;
                final bounceY = -sin(t * pi * 2).abs() * (1 - t) * 4.0;
                return Transform.translate(
                  offset: Offset(0, bounceY),
                  child: Transform.rotate(
                    angle: widget.baseAngle + wobble,
                    alignment: Alignment.bottomCenter,
                    child: child,
                  ),
                );
              },
              child: SizedBox(
                width: widget.hatSize,
                height: widget.hatSize,
                child: const CustomPaint(painter: _SantaHatPainter()),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SantaHatPainter extends CustomPainter {
  const _SantaHatPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final hatPath = Path()
      ..moveTo(w * 0.14, h * 0.72)
      ..quadraticBezierTo(w * 0.28, h * 0.10, w * 0.78, h * 0.22)
      ..quadraticBezierTo(w * 0.90, h * 0.26, w * 0.86, h * 0.42)
      ..quadraticBezierTo(w * 0.68, h * 0.34, w * 0.64, h * 0.72)
      ..close();

    final hatPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFE53935), Color(0xFFB71C1C)],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawPath(hatPath, hatPaint);

    final brimRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.06, h * 0.66, w * 0.72, h * 0.20),
      Radius.circular(h * 0.12),
    );
    canvas.drawRRect(
      brimRect.shift(Offset(0, h * 0.03)),
      Paint()..color = Colors.black.withValues(alpha: 0.14),
    );
    canvas.drawRRect(brimRect, Paint()..color = const Color(0xFFFAFAFA));

    final pomCenter = Offset(w * 0.88, h * 0.44);
    canvas.drawCircle(
      pomCenter + Offset(0, h * 0.03),
      w * 0.11,
      Paint()..color = Colors.black.withValues(alpha: 0.14),
    );
    canvas.drawCircle(pomCenter, w * 0.11, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _SantaHatPainter oldDelegate) => false;
}
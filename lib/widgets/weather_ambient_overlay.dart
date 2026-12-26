import 'dart:math';
import 'package:flutter/material.dart';
import '../services/weather_service.dart';

/// 全局环境天气动效覆盖层（不拦截触摸事件，浅/深色自适应，雨雪分小/中/大三档）
class WeatherAmbientOverlay extends StatefulWidget {
  final WeatherKind kind;
  final bool enabled;
  final String intensity; // "soft" | "normal"
  final bool calmMode; // 专注页自动柔化模式（降低透明度与速度，屏蔽闪电/浮叶/旋风）
  final bool goldenHour; // 日出/日落前后 30 分钟黄金一小时氛围色调

  const WeatherAmbientOverlay({
    super.key,
    required this.kind,
    this.enabled = true,
    this.intensity = "soft",
    this.calmMode = false,
    this.goldenHour = false,
  });

  @override
  State<WeatherAmbientOverlay> createState() => _WeatherAmbientOverlayState();
}

class _WeatherAmbientOverlayState extends State<WeatherAmbientOverlay>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  final Random _rand = Random(20261225);
  late List<_Particle> _particles;
  late List<_RainSplash> _splashes;
  late List<_WindDebris> _debris;
  double _elapsed = 0;
  bool _inBackground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initScene(widget.kind);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    )..addListener(() {
        final speedScale = widget.calmMode ? 0.56 : 1.0;
        _elapsed += 0.016 * speedScale;
        _advanceParticles(speedScale: speedScale);
      });
    _syncAnimationState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inBackground = state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden;
    _syncAnimationState();
  }

  /// 雨雪等级：1 = 小，2 = 中，3 = 大（雷阵雨视为强降雨等级 3）
  int _precipLevel(WeatherKind kind) {
    switch (kind) {
      case WeatherKind.lightRain:
      case WeatherKind.lightSnow:
        return 1;
      case WeatherKind.moderateRain:
      case WeatherKind.moderateSnow:
        return 2;
      case WeatherKind.heavyRain:
      case WeatherKind.heavySnow:
      case WeatherKind.thunder:
        return 3;
      default:
        return 0;
    }
  }

  void _initScene(WeatherKind kind) {
    _particles = _generateParticles(kind);
    _splashes = _generateSplashes(kind);
    _debris = _generateDebris(kind);
  }

  @override
  void didUpdateWidget(covariant WeatherAmbientOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind ||
        oldWidget.intensity != widget.intensity) {
      _initScene(widget.kind);
    }
    _syncAnimationState();
  }

  void _syncAnimationState() {
    final shouldRun =
        widget.enabled && widget.kind != WeatherKind.none && !_inBackground;
    if (shouldRun && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldRun && _controller.isAnimating) {
      _controller.stop();
    }
  }

  List<_Particle> _generateParticles(WeatherKind kind) {
    final isNormal = widget.intensity == "normal";
    final scale = isNormal ? 1.3 : 1.0;

    if (kind.isRain || kind == WeatherKind.thunder) {
      final level = _precipLevel(kind); // 1 / 2 / 3
      final baseCount = level == 1 ? 30 : (level == 2 ? 56 : 86);
      return List.generate(
        (baseCount * scale).round(),
        (_) => _Particle.rain(_rand, level: level),
      );
    }

    if (kind.isSnow) {
      final level = _precipLevel(kind); // 1 / 2 / 3
      final baseCount = level == 1 ? 20 : (level == 2 ? 38 : 62);
      return List.generate(
        (baseCount * scale).round(),
        (_) => _Particle.snow(_rand, level: level),
      );
    }

    switch (kind) {
      case WeatherKind.clearNight:
        return List.generate(
          (34 * scale).round(),
          (_) => _Particle.star(_rand),
        );
      case WeatherKind.clearDay:
        return List.generate(
          (22 * scale).round(),
          (_) => _Particle.mote(_rand),
        );
      case WeatherKind.wind:
        return List.generate(
          (22 * scale).round(),
          (_) => _Particle.wind(_rand),
        );
      case WeatherKind.cloudy:
      case WeatherKind.overcast:
      case WeatherKind.fog:
      case WeatherKind.none:
      default:
        return [];
    }
  }

  List<_RainSplash> _generateSplashes(WeatherKind kind) {
    if (!kind.isRain && kind != WeatherKind.thunder) return [];
    final isNormal = widget.intensity == "normal";
    final level = _precipLevel(kind);
    final baseCount = level == 1 ? 4 : (level == 2 ? 9 : 14);
    final count = (baseCount * (isNormal ? 1.25 : 1.0)).round();
    return List.generate(count, (_) => _RainSplash.random(_rand, level: level));
  }

  List<_WindDebris> _generateDebris(WeatherKind kind) {
    if (kind != WeatherKind.wind) return [];
    final isNormal = widget.intensity == "normal";
    final count = isNormal ? 22 : 15;
    return List.generate(count, (_) => _WindDebris.random(_rand));
  }

  void _advanceParticles({double speedScale = 1.0}) {
    final k = widget.kind;

    if (k.isRain || k == WeatherKind.thunder) {
      final level = _precipLevel(k);
      final gustFactor = level == 1
          ? 0.92 + 0.14 * sin(_elapsed * 0.5)
          : (level == 2
              ? 0.85 + 0.30 * sin(_elapsed * 0.65)
              : 0.80 + 0.45 * sin(_elapsed * 0.8));

      for (final p in _particles) {
        final depthSpeed = (0.55 + p.depth * 0.85) * speedScale;
        p.y += p.speedY * depthSpeed;
        p.x += p.speedX * depthSpeed * gustFactor;
        if (p.y > 1.08 || p.x < -0.14) {
          p.y = -0.06 - _rand.nextDouble() * 0.14;
          p.x = _rand.nextDouble() * 1.26;
        }
      }

      for (final s in _splashes) {
        s.life += s.speed * (0.8 + level * 0.2) * speedScale;
        if (s.life >= 1.0) {
          s.reset(_rand, level: level);
        }
      }
      return;
    }

    if (k.isSnow) {
      final level = _precipLevel(k);
      final windDrift = level == 1 ? 0.0 : (level == 2 ? -0.0005 : -0.0014);
      for (final p in _particles) {
        final depthSpeed = (0.6 + p.depth * 0.8) * speedScale;
        p.y += p.speedY * depthSpeed;
        p.x += windDrift * depthSpeed;
        p.angle += p.spin * speedScale;
        if (p.y > 1.06 || p.x < -0.06) {
          p.y = -0.05;
          p.x = _rand.nextDouble() * (level == 3 ? 1.12 : 1.0);
        }
      }
      return;
    }

    if (k == WeatherKind.wind) {
      final gust = 0.72 + 0.42 * sin(_elapsed * 0.85) + 0.18 * sin(_elapsed * 2.1);

      for (final p in _particles) {
        final depthSpeed = (0.65 + p.depth * 0.85) * speedScale;
        p.x += p.speedX * depthSpeed * gust;
        p.y += p.speedY * depthSpeed;
        if (p.x > 1.35) {
          p.x = -0.35 - _rand.nextDouble() * 0.25;
          p.y = 0.03 + _rand.nextDouble() * 0.40;
          p.phase = _rand.nextDouble() * pi * 2;
        }
      }

      if (!widget.calmMode) {
        for (final d in _debris) {
          final depthSpeed = (0.65 + d.depth * 0.8) * speedScale;
          d.x += d.speedX * depthSpeed * gust;
          d.y += (d.speedY + sin(_elapsed * d.wobbleFreq + d.phase) * 0.0018) *
              depthSpeed;
          d.angle += d.spin * gust * speedScale;
          if (d.x > 1.15 || d.y > 0.48 || d.y < -0.08) {
            d.reset(_rand);
          }
        }
      }
      return;
    }

    for (final p in _particles) {
      if (k == WeatherKind.clearDay) {
        p.y -= p.speedY * 0.45 * speedScale;
        p.x += p.speedX * 0.35 * speedScale;
        if (p.y < -0.05 || p.x > 1.05) {
          p.y = 0.14 + _rand.nextDouble() * 0.32;
          p.x = _rand.nextDouble() * 0.9;
        }
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.kind == WeatherKind.none) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseAlpha = widget.intensity == "normal" ? 1.22 : 0.88;
    final alphaFactor = widget.calmMode ? baseAlpha * 0.45 : baseAlpha;

    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            size: Size.infinite,
            painter: _WeatherPainter(
              kind: widget.kind,
              level: _precipLevel(widget.kind),
              particles: _particles,
              splashes: _splashes,
              debris: _debris,
              elapsed: _elapsed,
              isDark: isDark,
              alphaFactor: alphaFactor,
              calmMode: widget.calmMode,
              goldenHour: widget.goldenHour,
            ),
          ),
        ),
      ),
    );
  }
}

class _Particle {
  double x;
  double y;
  double speedX;
  double speedY;
  double size;
  double alpha;
  double phase;
  double angle;
  double spin;
  double depth; // 0 = 远景, 1 = 近景
  bool isCrystal;

  _Particle({
    required this.x,
    required this.y,
    required this.speedX,
    required this.speedY,
    required this.size,
    required this.alpha,
    required this.phase,
    this.angle = 0,
    this.spin = 0,
    this.depth = 0.5,
    this.isCrystal = false,
  });

  factory _Particle.rain(Random r, {required int level}) {
    final depth = r.nextDouble();
    final isNear = depth > 0.65;
    final baseSpeedY = level == 1
        ? (0.008 + r.nextDouble() * 0.006)
        : (level == 2
            ? (0.013 + r.nextDouble() * 0.009)
            : (0.019 + r.nextDouble() * 0.014));
    final baseSpeedX = level == 1 ? -0.0014 : (level == 2 ? -0.0028 : -0.0048);
    final baseLen = level == 1
        ? (isNear ? (14 + r.nextDouble() * 9) : (8 + r.nextDouble() * 7))
        : (level == 2
            ? (isNear ? (22 + r.nextDouble() * 14) : (12 + r.nextDouble() * 10))
            : (isNear ? (32 + r.nextDouble() * 20) : (16 + r.nextDouble() * 13)));
    final baseAlpha = level == 1
        ? (0.09 + depth * 0.18)
        : (level == 2
            ? (0.12 + depth * 0.25)
            : (0.15 + depth * 0.35));

    return _Particle(
      x: r.nextDouble() * 1.25,
      y: r.nextDouble(),
      speedX: baseSpeedX,
      speedY: baseSpeedY,
      size: baseLen,
      alpha: baseAlpha,
      phase: r.nextDouble() * pi * 2,
      depth: depth,
    );
  }

  factory _Particle.snow(Random r, {required int level}) {
    final depth = r.nextDouble();
    final baseSize = level == 1
        ? (2.6 + r.nextDouble() * 2.6)
        : (level == 2
            ? (3.2 + r.nextDouble() * 3.8)
            : (3.8 + r.nextDouble() * 4.8));
    final baseSpeedY = level == 1
        ? (0.0006 + r.nextDouble() * 0.0009)
        : (level == 2
            ? (0.0010 + r.nextDouble() * 0.0014)
            : (0.0016 + r.nextDouble() * 0.0022));
    final baseAlpha = level == 1
        ? (0.22 + depth * 0.34)
        : (level == 2
            ? (0.28 + depth * 0.40)
            : (0.34 + depth * 0.46));

    return _Particle(
      x: r.nextDouble(),
      y: r.nextDouble(),
      speedX: 0,
      speedY: baseSpeedY,
      size: baseSize,
      alpha: baseAlpha,
      phase: r.nextDouble() * pi * 2,
      angle: r.nextDouble() * pi * 2,
      spin: (r.nextDouble() - 0.5) * (0.015 + level * 0.008),
      depth: depth,
      isCrystal: true,
    );
  }

  factory _Particle.star(Random r) => _Particle(
        x: r.nextDouble(),
        y: r.nextDouble() * 0.44,
        speedX: 0,
        speedY: 0,
        size: 1.0 + r.nextDouble() * 1.8,
        alpha: 0.22 + r.nextDouble() * 0.55,
        phase: r.nextDouble() * pi * 2,
      );

  factory _Particle.mote(Random r) => _Particle(
        x: r.nextDouble(),
        y: r.nextDouble() * 0.44,
        speedX: 0.0005 + r.nextDouble() * 0.0008,
        speedY: 0.0004 + r.nextDouble() * 0.0008,
        size: 2.0 + r.nextDouble() * 3.0,
        alpha: 0.28 + r.nextDouble() * 0.34,
        phase: r.nextDouble() * pi * 2,
      );

  factory _Particle.wind(Random r) {
    final depth = r.nextDouble();
    return _Particle(
      x: r.nextDouble() * 1.4 - 0.2,
      y: 0.03 + r.nextDouble() * 0.40,
      speedX: 0.011 + r.nextDouble() * 0.012,
      speedY: (r.nextDouble() - 0.5) * 0.0012,
      size: 68 + depth * 115 + r.nextDouble() * 40,
      alpha: 0.10 + depth * 0.18,
      phase: r.nextDouble() * pi * 2,
      depth: depth,
    );
  }
}

/// 底部雨滴溅起的水波纹 + 回弹小水珠
class _RainSplash {
  double x;
  double y;
  double life;
  double speed;
  double maxRadius;

  _RainSplash({
    required this.x,
    required this.y,
    required this.life,
    required this.speed,
    required this.maxRadius,
  });

  factory _RainSplash.random(Random r, {required int level}) => _RainSplash(
        x: 0.04 + r.nextDouble() * 0.92,
        y: 0.84 + r.nextDouble() * 0.14,
        life: r.nextDouble(),
        speed: 0.016 + r.nextDouble() * 0.014,
        maxRadius: (level == 1 ? 6 : (level == 2 ? 9 : 13)) + r.nextDouble() * 8,
      );

  void reset(Random r, {required int level}) {
    x = 0.04 + r.nextDouble() * 0.92;
    y = 0.84 + r.nextDouble() * 0.14;
    life = 0.0;
    speed = 0.016 + r.nextDouble() * 0.014;
    maxRadius = (level == 1 ? 6 : (level == 2 ? 9 : 13)) + r.nextDouble() * 8;
  }
}

/// 大风卷起的细小浮叶 / 轻尘颗粒
class _WindDebris {
  double x;
  double y;
  double speedX;
  double speedY;
  double size;
  double alpha;
  double angle;
  double spin;
  double phase;
  double wobbleFreq;
  double depth;
  bool isLeaf;

  _WindDebris({
    required this.x,
    required this.y,
    required this.speedX,
    required this.speedY,
    required this.size,
    required this.alpha,
    required this.angle,
    required this.spin,
    required this.phase,
    required this.wobbleFreq,
    required this.depth,
    required this.isLeaf,
  });

  factory _WindDebris.random(Random r) {
    final depth = r.nextDouble();
    final isLeaf = r.nextDouble() < 0.36;
    return _WindDebris(
      x: r.nextDouble() * 1.2 - 0.1,
      y: 0.03 + r.nextDouble() * 0.40,
      speedX: 0.009 + r.nextDouble() * 0.010,
      speedY: 0.0005 + r.nextDouble() * 0.0020,
      size: isLeaf ? (4.0 + depth * 3.8) : (1.2 + depth * 1.8),
      alpha: isLeaf ? (0.28 + depth * 0.30) : (0.18 + depth * 0.24),
      angle: r.nextDouble() * pi * 2,
      spin: (r.nextDouble() - 0.5) * 0.16,
      phase: r.nextDouble() * pi * 2,
      wobbleFreq: 2.0 + r.nextDouble() * 2.5,
      depth: depth,
      isLeaf: isLeaf,
    );
  }

  void reset(Random r) {
    x = -0.06 - r.nextDouble() * 0.14;
    y = 0.03 + r.nextDouble() * 0.40;
    angle = r.nextDouble() * pi * 2;
    phase = r.nextDouble() * pi * 2;
  }
}

class _WeatherPainter extends CustomPainter {
  final WeatherKind kind;
  final int level; // 1 = 小, 2 = 中, 3 = 大
  final List<_Particle> particles;
  final List<_RainSplash> splashes;
  final List<_WindDebris> debris;
  final double elapsed;
  final bool isDark;
  final double alphaFactor;
  final bool calmMode;
  final bool goldenHour;

  _WeatherPainter({
    required this.kind,
    required this.level,
    required this.particles,
    required this.splashes,
    required this.debris,
    required this.elapsed,
    required this.isDark,
    required this.alphaFactor,
    this.calmMode = false,
    this.goldenHour = false,
  });

  double _a(double base) => (base * alphaFactor).clamp(0.0, 0.88);

  @override
  void paint(Canvas canvas, Size size) {
    if (kind.isRain) {
      _paintRain(canvas, size, level: level);
      return;
    }
    if (kind.isSnow) {
      _paintSnow(canvas, size, level: level);
      return;
    }

    switch (kind) {
      case WeatherKind.clearDay:
        _paintClearDay(canvas, size);
        break;
      case WeatherKind.clearNight:
        _paintClearNight(canvas, size);
        break;
      case WeatherKind.cloudy:
        _paintCloudy(canvas, size);
        break;
      case WeatherKind.overcast:
        _paintOvercast(canvas, size);
        break;
      case WeatherKind.fog:
        _paintFog(canvas, size);
        break;
      case WeatherKind.thunder:
        _paintRain(canvas, size, level: 3);
        if (!calmMode) {
          _paintLightning(canvas, size);
        }
        break;
      case WeatherKind.wind:
        _paintWind(canvas, size);
        break;
      default:
        break;
    }
  }

  /// 柔和晴朗：右上缓慢呼吸漂移的暖金太阳日晕 + 4 道轻盈摆动的羽化晨光带 + 径向柔光暖尘
  void _paintClearDay(Canvas canvas, Size size) {
    final pulse = 0.78 + 0.22 * sin(elapsed * 0.65);
    final shimmer = 0.90 + 0.10 * sin(elapsed * 1.15 + 0.8);
    final breathRadius = 0.92 + 0.10 * sin(elapsed * 0.52);

    // 太阳中心极缓慢地呼吸漂移
    final sunCenter = Offset(
      size.width * 0.90 + sin(elapsed * 0.28) * 5.0,
      size.height * 0.02 + cos(elapsed * 0.22) * 3.5,
    );

    // 1. 右上角宽幅暖色天光（黄金一小时自动晕染成晚霞暖橘/晨曦粉金）
    final skyOuterColor = goldenHour
        ? (isDark ? const Color(0xFFFF7E5F) : const Color(0xFFFB7185))
        : (isDark ? const Color(0xFFFFB703) : const Color(0xFFF59E0B));
    final skyMidColor = goldenHour
        ? (isDark ? const Color(0xFFFFB88C) : const Color(0xFFFDBA74))
        : (isDark ? const Color(0xFFFFD166) : const Color(0xFFFDE68A));
    final skyRadius = size.width * 0.98 * breathRadius;
    canvas.drawCircle(
      sunCenter,
      skyRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            skyOuterColor.withValues(alpha: _a((isDark ? 0.20 : 0.24) * pulse)),
            skyMidColor.withValues(alpha: _a((isDark ? 0.09 : 0.11) * pulse)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.44, 1.0],
        ).createShader(Rect.fromCircle(center: sunCenter, radius: skyRadius)),
    );

    // 2. 4 道四周完全羽化的柔光光柱（缓慢摇曳 + 错相明暗呼吸）
    final beamColors = goldenHour
        ? (isDark
            ? [const Color(0xFFFF9A76), const Color(0xFFFFD1A9)]
            : [const Color(0xFFFB923C), const Color(0xFFFDA4AF)])
        : (isDark
            ? [const Color(0xFFFFD166), const Color(0xFFFFE599)]
            : [const Color(0xFFF59E0B), const Color(0xFFFCD34D)]);
    final beamPaint = Paint()..style = PaintingStyle.fill;

    for (int i = 0; i < 4; i++) {
      final sway = sin(elapsed * (0.38 + i * 0.09) + i * 1.55) * 0.09;
      final angle = 0.36 + i * 0.19 + sway;
      final lenBreath = 0.93 + 0.09 * sin(elapsed * 0.58 + i * 1.2);
      final beamLen = size.height * (0.38 + (i % 2) * 0.07) * lenBreath;
      final beamWidth = size.width * (0.18 + (i % 2) * 0.06);
      final beamAlpha = (isDark ? 0.11 : 0.15) *
          (0.62 + 0.38 * sin(elapsed * 0.72 + i * 1.85));

      canvas.save();
      canvas.translate(sunCenter.dx, sunCenter.dy);
      canvas.rotate(angle);

      final ovalRect = Rect.fromCenter(
        center: Offset(0, beamLen * 0.45),
        width: beamWidth,
        height: beamLen,
      );
      beamPaint.shader = RadialGradient(
        center: const Alignment(0, -0.35),
        radius: 0.72,
        colors: [
          beamColors[0].withValues(alpha: _a(beamAlpha)),
          beamColors[1].withValues(alpha: _a(beamAlpha * 0.42)),
          Colors.transparent,
        ],
        stops: const [0.0, 0.46, 1.0],
      ).createShader(ovalRect);
      canvas.drawOval(ovalRect, beamPaint);

      canvas.restore();
    }

    // 3. 太阳柔和光核与缓慢缩放的外圈日晕
    final haloRadius = size.width * 0.52 * (0.94 + 0.09 * sin(elapsed * 0.78));
    canvas.drawCircle(
      sunCenter,
      haloRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            (isDark ? const Color(0xFFFFF3B0) : const Color(0xFFFB923C))
                .withValues(alpha: _a((isDark ? 0.32 : 0.36) * shimmer)),
            (isDark ? const Color(0xFFFFD166) : const Color(0xFFFBBF24))
                .withValues(alpha: _a((isDark ? 0.15 : 0.19) * pulse)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.32, 1.0],
        ).createShader(
          Rect.fromCircle(center: sunCenter, radius: haloRadius),
        ),
    );

    // 4. 漂浮暖金微尘（柔边径向光晕，不再是硬边小圆片）
    final moteCore = Paint()..style = PaintingStyle.fill;
    final moteHalo = Paint()..style = PaintingStyle.fill;
    final moteColor =
        isDark ? const Color(0xFFFFE599) : const Color(0xFFD97706);
    for (final p in particles) {
      final twinkle = 0.55 + 0.45 * sin(elapsed * 1.4 + p.phase);
      final center = Offset(p.x * size.width, p.y * size.height);
      final a = _a(p.alpha * twinkle);
      final haloR = p.size * 2.8;
      moteHalo.shader = RadialGradient(
        colors: [
          moteColor.withValues(alpha: a * 0.34),
          moteColor.withValues(alpha: a * 0.10),
          Colors.transparent,
        ],
        stops: const [0.0, 0.48, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: haloR));
      canvas.drawCircle(center, haloR, moteHalo);

      moteCore.color = (isDark ? const Color(0xFFFFFBEB) : const Color(0xFFF59E0B))
          .withValues(alpha: a * 0.78);
      canvas.drawCircle(center, p.size * 0.65, moteCore);
    }
  }

  /// 绘制精致的四芒十字星（内凹曲线星芒，远比小圆点通透立体）
  void _drawCrossStar(
    Canvas canvas,
    Offset center,
    double outerR,
    Paint paint,
  ) {
    final innerR = outerR * 0.22;
    final path = Path()
      ..moveTo(center.dx, center.dy - outerR)
      ..quadraticBezierTo(
        center.dx + innerR * 0.45,
        center.dy - innerR * 0.45,
        center.dx + outerR * 0.86,
        center.dy,
      )
      ..quadraticBezierTo(
        center.dx + innerR * 0.45,
        center.dy + innerR * 0.45,
        center.dx,
        center.dy + outerR,
      )
      ..quadraticBezierTo(
        center.dx - innerR * 0.45,
        center.dy + innerR * 0.45,
        center.dx - outerR * 0.86,
        center.dy,
      )
      ..quadraticBezierTo(
        center.dx - innerR * 0.45,
        center.dy - innerR * 0.45,
        center.dx,
        center.dy - outerR,
      )
      ..close();
    canvas.drawPath(path, paint);
  }

  /// 升级版星空夜：柔和月晕 + 轻淡弯月 + 旋转闪耀十字星 + 偶尔划过的流星
  void _paintClearNight(Canvas canvas, Size size) {
    // 1. 极淡全屏柔化星河光晕（径向渐变自然衰减至透明，彻底避免硬边分界线）
    final bandCenter = Offset(size.width * 0.52, size.height * 0.22);
    final bandRect = Rect.fromCenter(
      center: bandCenter,
      width: size.width * 1.45,
      height: size.height * 0.62,
    );
    canvas.drawOval(
      bandRect,
      Paint()
        ..shader = RadialGradient(
          radius: 0.65,
          colors: [
            (isDark ? const Color(0xFF38BDF8) : const Color(0xFF93C5FD))
                .withValues(alpha: _a(isDark ? 0.07 : 0.06)),
            (isDark ? const Color(0xFF818CF8) : const Color(0xFF60A5FA))
                .withValues(alpha: _a(isDark ? 0.04 : 0.03)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(bandRect),
    );

    // 2. 轻淡弯月与月晕（略向左移，避开右上角通知铃铛）
    final moonCenter = Offset(size.width * 0.77, size.height * 0.072);
    final haloColor =
        isDark ? const Color(0xFFE2E8F0) : const Color(0xFF60A5FA);
    final moonHalo = Paint()
      ..shader = RadialGradient(
        colors: [
          haloColor.withValues(alpha: _a(isDark ? 0.14 : 0.09)),
          haloColor.withValues(alpha: _a(isDark ? 0.05 : 0.03)),
          Colors.transparent,
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(
        Rect.fromCircle(center: moonCenter, radius: size.width * 0.28),
      );
    canvas.drawCircle(moonCenter, size.width * 0.28, moonHalo);

    const moonR = 12.5;
    final fullMoon = Path()
      ..addOval(Rect.fromCircle(center: moonCenter, radius: moonR));
    final cutMoon = Path()
      ..addOval(
        Rect.fromCircle(
          center: moonCenter + const Offset(-5.2, -3.5),
          radius: moonR * 0.90,
        ),
      );
    final crescent = Path.combine(PathOperation.difference, fullMoon, cutMoon);
    canvas.drawPath(
      crescent,
      Paint()
        ..color = (isDark ? const Color(0xFFFEF3C7) : const Color(0xFF60A5FA))
            .withValues(alpha: _a(isDark ? 0.36 : 0.26)),
    );

    // 3. 四芒十字星（主星带呼吸光晕 + 高光瞬间浮现微斜副芒）
    final starColor =
        isDark ? const Color(0xFFF8FAFC) : const Color(0xFF3B82F6);
    final glowColor =
        isDark ? const Color(0xFFBAE6FD) : const Color(0xFF60A5FA);
    final starPaint = Paint()..style = PaintingStyle.fill;
    final glowPaint = Paint()..style = PaintingStyle.fill;

    for (int i = 0; i < particles.length; i++) {
      final p = particles[i];
      final twinkle = 0.28 + 0.72 * (0.5 + 0.5 * sin(elapsed * 1.85 + p.phase));
      final center = Offset(p.x * size.width, p.y * size.height);
      final isHero = i % 7 == 0;
      final outerR = (isHero ? (p.size * 2.1 + 1.8) : (p.size * 1.35 + 1.1)) *
          (0.86 + 0.22 * twinkle);
      final alpha = _a(p.alpha * twinkle * (isHero ? 0.68 : 0.48));

      if (isHero) {
        final gr = outerR * 1.6;
        glowPaint.shader = RadialGradient(
          colors: [
            glowColor.withValues(alpha: alpha * 0.26),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: center, radius: gr));
        canvas.drawCircle(center, gr, glowPaint);

        // 主星微旋闪烁 + 亮峰时浮现 45° 副星芒
        canvas.save();
        canvas.translate(center.dx, center.dy);
        canvas.rotate(sin(elapsed * 0.7 + p.phase) * 0.22);
        starPaint.color = starColor.withValues(alpha: alpha);
        _drawCrossStar(canvas, Offset.zero, outerR, starPaint);
        if (twinkle > 0.72) {
          final flare = ((twinkle - 0.72) / 0.28).clamp(0.0, 1.0);
          canvas.rotate(pi / 4);
          starPaint.color = glowColor.withValues(alpha: alpha * 0.55 * flare);
          _drawCrossStar(canvas, Offset.zero, outerR * 0.62, starPaint);
        }
        canvas.restore();
      } else {
        starPaint.color = starColor.withValues(alpha: alpha);
        _drawCrossStar(canvas, center, outerR, starPaint);
      }
    }

    // 4. 偶尔划过天际的流星（专注模式下自动跳过，避免打扰）
    if (!calmMode) {
      _paintShootingStar(canvas, size);
    }
  }

  /// 每 ~6.5 秒一次轻盈划过的流星（尾端渐隐 + 小十字星头）
  void _paintShootingStar(Canvas canvas, Size size) {
    const double period = 6.5;
    const double activeDur = 1.05;
    final cycle = elapsed % period;
    if (cycle > activeDur) return;

    final t = cycle / activeDur;
    // 前 20% 淡入，后 30% 淡出
    final fade = t < 0.2
        ? t / 0.2
        : (t > 0.7 ? (1.0 - t) / 0.3 : 1.0);

    // 每轮轻微变换起始高度和横坐标，不显得死板重复
    final roundIdx = (elapsed / period).floor();
    final startX = size.width * (0.68 + ((roundIdx * 37) % 24) / 100.0);
    final startY = size.height * (0.04 + ((roundIdx * 23) % 16) / 100.0);
    final travelX = -size.width * 0.48;
    final travelY = size.height * 0.24;

    final head = Offset(startX + travelX * t, startY + travelY * t);
    final tailLen = 0.26;
    final tailT = (t - tailLen).clamp(0.0, 1.0);
    final tail = Offset(startX + travelX * tailT, startY + travelY * tailT);

    final meteorColor =
        isDark ? const Color(0xFFF8FAFC) : const Color(0xFF3B82F6);
    final meteorTint =
        isDark ? const Color(0xFFBAE6FD) : const Color(0xFF60A5FA);
    final alpha = _a(fade * (isDark ? 0.72 : 0.48));

    final trailPaint = Paint()
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round
      ..shader = LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [
          meteorTint.withValues(alpha: 0.0),
          meteorTint.withValues(alpha: alpha * 0.45),
          meteorColor.withValues(alpha: alpha),
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(Rect.fromPoints(tail, head));

    canvas.drawLine(tail, head, trailPaint);

    // 流星头部一颗小十字星光
    final headPaint = Paint()
      ..color = meteorColor.withValues(alpha: alpha * 0.95);
    _drawCrossStar(canvas, head, 4.4, headPaint);
  }

  /// 绘制高性能柔羽化体积云：使用多段高斯衰减 RadialGradient 替代 MaskFilter.blur，
  /// 保持柔和雾化边缘的同时避免每帧 GPU 模糊带来的掉帧卡顿
  void _drawCloudPuff(
    Canvas canvas, {
    required Offset center,
    required double width,
    required double height,
    required Color bodyColor,
    required Color shadowColor,
    required Color highlightColor,
    required double alpha,
    required double phase,
    bool isStratus = false,
  }) {
    final lobePaint = Paint()..style = PaintingStyle.fill;

    void drawSoftLobe(
      Offset offset,
      double rx,
      double ry,
      Color color,
      double a,
    ) {
      if (rx <= 0 || ry <= 0 || a <= 0.002) return;
      final rect = Rect.fromCenter(
        center: center + offset,
        width: rx * 2,
        height: ry * 2,
      );
      lobePaint.shader = RadialGradient(
        center: const Alignment(0, -0.18),
        radius: 0.72,
        colors: [
          color.withValues(alpha: a),
          color.withValues(alpha: a * 0.56),
          color.withValues(alpha: a * 0.18),
          color.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.34, 0.68, 1.0],
      ).createShader(rect);
      canvas.drawOval(rect, lobePaint);
    }

    final morph = sin(elapsed * 0.9 + phase) * 0.05;

    if (isStratus) {
      // 阴天层云：4 个宽幅高斯衰减层，零模糊开销
      drawSoftLobe(
        Offset(0, height * 0.22),
        width * (0.62 + morph),
        height * 0.52,
        shadowColor,
        alpha * 0.78,
      );
      drawSoftLobe(
        Offset(-width * 0.22, height * 0.08),
        width * 0.44,
        height * 0.50,
        bodyColor,
        alpha * 0.84,
      );
      drawSoftLobe(
        Offset(width * 0.22, height * 0.06),
        width * 0.44,
        height * 0.48,
        bodyColor,
        alpha * 0.78,
      );
      drawSoftLobe(
        Offset(-width * 0.02, -height * 0.14),
        width * 0.46,
        height * 0.40,
        highlightColor,
        alpha * 0.42,
      );
      return;
    }

    // 多云积云：6 个错落不对称的高斯衰减云团（底影 + 主体 + 受光亮面）
    drawSoftLobe(
      Offset(0, height * 0.24),
      width * 0.52,
      height * 0.40,
      shadowColor,
      alpha * 0.54,
    );
    drawSoftLobe(
      Offset(-width * 0.24, height * 0.08),
      width * (0.34 + morph),
      height * 0.44,
      bodyColor,
      alpha * 0.80,
    );
    drawSoftLobe(
      Offset(-width * 0.02, -height * 0.10),
      width * (0.38 - morph * 0.5),
      height * 0.58,
      bodyColor,
      alpha * 0.92,
    );
    drawSoftLobe(
      Offset(width * 0.22, -height * 0.01),
      width * (0.33 + morph * 0.7),
      height * 0.50,
      bodyColor,
      alpha * 0.84,
    );
    drawSoftLobe(
      Offset(-width * 0.04, -height * 0.22),
      width * 0.26,
      height * 0.34,
      highlightColor,
      alpha * 0.60,
    );
    drawSoftLobe(
      Offset(width * 0.18, -height * 0.12),
      width * 0.22,
      height * 0.30,
      highlightColor,
      alpha * 0.46,
    );
  }

  /// 升级版多云：柔和天青底雾 + 自然柔边体积云飘移（景深层次）
  void _paintCloudy(Canvas canvas, Size size) {
    final topBand = Rect.fromLTWH(0, 0, size.width, size.height * 0.32);
    canvas.drawRect(
      topBand,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            (isDark ? const Color(0xFF1E293B) : const Color(0xFF93C5FD))
                .withValues(alpha: _a(isDark ? 0.34 : 0.28)),
            (isDark ? const Color(0xFF334155) : const Color(0xFFBFDBFE))
                .withValues(alpha: _a(isDark ? 0.14 : 0.10)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(topBand),
    );

    final bodyColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFFFFFFFF);
    final shadowColor =
        isDark ? const Color(0xFF0F172A) : const Color(0xFF64748B);
    final highlightColor =
        isDark ? const Color(0xFFE2E8F0) : const Color(0xFFFFFFFF);

    final specs = <List<double>>[
      // [speed, offset, yRatio, widthRatio, height, alpha, phase]
      [0.036, 0.14, 0.08, 0.62, 68, isDark ? 0.28 : 0.72, 0.3],
      [0.052, 0.62, 0.14, 0.50, 54, isDark ? 0.22 : 0.58, 1.7],
      [0.024, 0.88, 0.04, 0.68, 72, isDark ? 0.20 : 0.52, 3.1],
      [0.064, 0.36, 0.20, 0.42, 46, isDark ? 0.16 : 0.44, 4.5],
    ];

    for (final s in specs) {
      final drift = ((elapsed * s[0] + s[1]) % 1.64) - 0.32;
      final bobY = sin(elapsed * 0.65 + s[6]) * 4.5;
      _drawCloudPuff(
        canvas,
        center: Offset(drift * size.width, size.height * s[2] + bobY),
        width: size.width * s[3],
        height: s[4],
        bodyColor: bodyColor,
        shadowColor: shadowColor,
        highlightColor: highlightColor,
        alpha: _a(s[5]),
        phase: s[6],
      );
    }
  }

  /// 阴天：无缝铺开的青灰层云幕布 + 缓慢流动的低沉雾带
  void _paintOvercast(Canvas canvas, Size size) {
    final canopyRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.52);
    canvas.drawRect(
      canopyRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            (isDark ? const Color(0xFF0B1120) : const Color(0xFF475569))
                .withValues(alpha: _a(isDark ? 0.48 : 0.36)),
            (isDark ? const Color(0xFF334155) : const Color(0xFF64748B))
                .withValues(alpha: _a(isDark ? 0.24 : 0.20)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(canopyRect),
    );

    final bodyColor =
        isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8);
    final shadowColor =
        isDark ? const Color(0xFF0F172A) : const Color(0xFF475569);
    final highlightColor =
        isDark ? const Color(0xFF64748B) : const Color(0xFFE2E8F0);

    final specs = <List<double>>[
      [0.028, 0.08, 0.06, 0.92, 84, isDark ? 0.38 : 0.44, 0.5],
      [0.042, 0.52, 0.13, 0.86, 78, isDark ? 0.32 : 0.38, 2.1],
      [0.020, 0.84, 0.20, 0.96, 86, isDark ? 0.26 : 0.32, 3.8],
      [0.054, 0.28, 0.27, 0.70, 64, isDark ? 0.20 : 0.24, 5.0],
    ];

    for (final s in specs) {
      final drift = ((elapsed * s[0] + s[1]) % 1.76) - 0.38;
      final bobY = sin(elapsed * 0.5 + s[6]) * 3.5;
      _drawCloudPuff(
        canvas,
        center: Offset(drift * size.width, size.height * s[2] + bobY),
        width: size.width * s[3],
        height: s[4],
        bodyColor: bodyColor,
        shadowColor: shadowColor,
        highlightColor: highlightColor,
        alpha: _a(s[5]),
        phase: s[6],
        isStratus: true,
      );
    }
  }

  /// 极简清透晨雾：极淡顶部雾幕 + 2 缕缓缓游动的轻雾（不挡视野，浅深色皆通透美观）
  void _paintFog(Canvas canvas, Size size) {
    // 1. 柔和顶部雾幕（0 -> 0.40 自然融进背景，平衡通透感与辨识度）
    final veilRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.40);
    final veilColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    canvas.drawRect(
      veilRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            veilColor.withValues(alpha: _a(isDark ? 0.16 : 0.20)),
            veilColor.withValues(alpha: _a(isDark ? 0.07 : 0.09)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(veilRect),
    );

    // 2. 3 缕轻柔横向流雾（宽幅径向渐变，清晰但不遮挡文字）
    final wispColor =
        isDark ? const Color(0xFFCBD5E1) : const Color(0xFF7B8FA6);
    final wispPaint = Paint()..style = PaintingStyle.fill;
    final wispSpecs = <List<double>>[
      // [speed, offset, yRatio, widthRatio, heightRatio, alpha]
      [0.032, 0.12, 0.10, 0.86, 0.17, isDark ? 0.15 : 0.21],
      [0.022, 0.58, 0.22, 0.94, 0.17, isDark ? 0.12 : 0.18],
      [0.038, 0.84, 0.32, 0.78, 0.15, isDark ? 0.10 : 0.15],
    ];

    for (final w in wispSpecs) {
      final drift = ((elapsed * w[0] + w[1]) % 1.80) - 0.40;
      final cx = drift * size.width;
      final cy = size.height * w[2] + sin(elapsed * 0.45 + w[1] * 6) * 6.0;
      final rect = Rect.fromCenter(
        center: Offset(cx, cy),
        width: size.width * w[3],
        height: size.height * w[4],
      );
      final a = _a(w[5]);
      wispPaint.shader = RadialGradient(
        radius: 0.72,
        colors: [
          wispColor.withValues(alpha: a),
          wispColor.withValues(alpha: a * 0.42),
          Colors.transparent,
        ],
        stops: const [0.0, 0.50, 1.0],
      ).createShader(rect);
      canvas.drawOval(rect, wispPaint);
    }
  }

  /// 柔和自然降雨（1 = 小雨，2 = 中雨，3 = 大雨/雷阵雨）：
  /// 银灰半透细针雨丝 + 柔化渐隐尾端 + 细腻不规则水纹涟漪
  void _paintRain(Canvas canvas, Size size, {required int level}) {
    // 1. 顶部淡冷灰阴雨天光（浅色不刺眼、深色更沉静）
    final hazeAlpha = level == 1 ? 0.08 : (level == 2 ? 0.14 : 0.22);
    final hazeRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.38);
    final hazeColor =
        isDark ? const Color(0xFF1E293B) : const Color(0xFF64748B);
    canvas.drawRect(
      hazeRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            hazeColor.withValues(alpha: _a(hazeAlpha)),
            Colors.transparent,
          ],
        ).createShader(hazeRect),
    );

    // 2. 真实降雨色调：浅色用柔和银灰蓝，深色用冷白月光银，告别生硬宝蓝色
    final farColor = isDark
        ? const Color(0xFFCBD5E1)
        : const Color(0xFF64748B);
    final midColor = isDark
        ? const Color(0xFFE2E8F0)
        : const Color(0xFF475569);
    final nearTip = isDark
        ? const Color(0xFFF8FAFC)
        : const Color(0xFF94A3B8);

    final baseTilt = level == 1 ? 0.11 : (level == 2 ? 0.18 : 0.25);
    final windTilt = baseTilt + (0.015 + level * 0.012) * sin(elapsed * 0.65);

    final streakPaint = Paint()..strokeCap = StrokeCap.round;

    for (final p in particles) {
      final headX = p.x * size.width;
      final headY = p.y * size.height;
      // 略微随深度拉长，避免所有雨丝看起来一样长
      final len = p.size * (0.78 + p.depth * 0.55);
      final tailX = headX + len * windTilt;
      final tailY = headY - len;

      // 整体更克制通透，近景稍清晰、远景极淡
      final a = _a(p.alpha * (0.58 + p.depth * 0.30));

      if (p.depth > 0.55) {
        // 中近景：细针渐变雨丝（尾完全透明 -> 偏下部微亮 -> 尖端柔和收尾）
        streakPaint
          ..strokeWidth = (0.45 + level * 0.08) + p.depth * (0.42 + level * 0.15)
          ..shader = LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [
              midColor.withValues(alpha: 0.0),
              midColor.withValues(alpha: a * 0.52),
              nearTip.withValues(alpha: a * 0.85),
              nearTip.withValues(alpha: 0.08 * a),
            ],
            stops: const [0.0, 0.55, 0.88, 1.0],
          ).createShader(
            Rect.fromPoints(Offset(tailX, tailY), Offset(headX, headY)),
          );
      } else {
        // 远景：极细极淡背景雨幕
        streakPaint
          ..shader = null
          ..strokeWidth = 0.45 + p.depth * 0.28
          ..color = farColor.withValues(alpha: a * 0.42);
      }

      canvas.drawLine(Offset(tailX, tailY), Offset(headX, headY), streakPaint);
    }

    // 3. 细腻柔化水波纹涟漪（更细、更淡、带柔和双环错位）
    final ripplePaint = Paint()..style = PaintingStyle.stroke;
    final splashColor =
        isDark ? const Color(0xFFCBD5E1) : const Color(0xFF64748B);

    for (final s in splashes) {
      final fade = pow(1.0 - s.life, 1.45).toDouble();
      if (fade <= 0.02) continue;

      final cx = s.x * size.width;
      final cy = s.y * size.height;
      final rx = 2.5 + s.maxRadius * s.life;
      final ry = rx * 0.24;

      ripplePaint
        ..strokeWidth = 0.55 + fade * 0.35
        ..color = splashColor
            .withValues(alpha: _a(fade * (0.12 + level * 0.04)));
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, cy), width: rx * 2, height: ry * 2),
        ripplePaint,
      );

      // 中大雨时偶尔补一圈极淡的内环，增加水波真实感
      if (level >= 2 && s.life > 0.24) {
        final inner = (s.life - 0.24) / 0.76;
        final innerFade = pow(1.0 - inner, 1.6).toDouble();
        final irx = 1.6 + s.maxRadius * 0.62 * inner;
        final iry = irx * 0.24;
        ripplePaint
          ..strokeWidth = 0.45
          ..color = splashColor.withValues(alpha: _a(innerFade * 0.10));
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(cx, cy),
            width: irx * 2,
            height: iry * 2,
          ),
          ripplePaint,
        );
      }
    }
  }

  void _paintLightning(Canvas canvas, Size size) {
    final cycle = elapsed % 11.0;
    double flash = 0.0;
    if (cycle > 4.2 && cycle < 4.38) {
      flash = sin(((cycle - 4.2) / 0.18) * pi) * (isDark ? 0.18 : 0.12);
    } else if (cycle > 4.46 && cycle < 4.58) {
      flash = sin(((cycle - 4.46) / 0.12) * pi) * (isDark ? 0.10 : 0.07);
    }
    if (flash > 0.005) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0xFFE0F2FE).withValues(alpha: flash),
      );
    }
  }

  void _drawCrystal(
    Canvas canvas,
    Offset center,
    double r,
    double angle,
    Paint paint,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);

    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = (r * 0.16).clamp(0.75, 1.35)
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < 6; i++) {
      canvas.drawLine(Offset.zero, Offset(0, -r), paint);
      final by = -r * 0.62;
      final bl = r * 0.34;
      canvas.drawLine(Offset(0, by), Offset(-bl * 0.72, by - bl * 0.68), paint);
      canvas.drawLine(Offset(0, by), Offset(bl * 0.72, by - bl * 0.68), paint);
      canvas.rotate(pi / 3);
    }
    canvas.restore();
  }

  /// 分级降雪（1 = 小雪，2 = 中雪，3 = 大雪）
  void _paintSnow(Canvas canvas, Size size, {required int level}) {
    // 大雪时顶部增加一点柔和冷白雾气氛围
    if (level >= 2) {
      final hazeRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.28);
      final hazeColor = isDark ? const Color(0xFFCBD5E1) : Colors.white;
      canvas.drawRect(
        hazeRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              hazeColor.withValues(alpha: _a(level == 3 ? 0.16 : 0.08)),
              Colors.transparent,
            ],
          ).createShader(hazeRect),
      );
    }

    final base = isDark ? Colors.white : const Color(0xFF9EC5E3);
    final crystalPaint = Paint();
    final dotPaint = Paint()..style = PaintingStyle.fill;
    final swayAmp = level == 1 ? 0.012 : (level == 2 ? 0.018 : 0.026);

    for (final p in particles) {
      final dx = (p.x + sin(elapsed * 0.8 + p.phase) * swayAmp) * size.width;
      final dy = p.y * size.height;
      final color = base.withValues(alpha: _a(p.alpha * 0.76));

      if (p.isCrystal) {
        crystalPaint.color = color;
        _drawCrystal(canvas, Offset(dx, dy), p.size, p.angle, crystalPaint);
      } else {
        dotPaint.color = color;
        canvas.drawCircle(Offset(dx, dy), p.size, dotPaint);
      }
    }
  }

  /// 写实大风（上半屏）：轻薄空气疾流 + 纤细斜向风切线 + 自然翻滚落叶（去掉卡通旋风卷）
  void _paintWind(Canvas canvas, Size size) {
    final gustPulse =
        0.70 + 0.22 * sin(elapsed * 0.9) + 0.08 * sin(elapsed * 2.3);
    final windColor =
        isDark ? const Color(0xFFE2E8F0) : const Color(0xFF475569);

    // 1. 2 道极淡的宽幅空气掠过流带（营造真实“呼”的疾风感）
    final sheenPaint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < 2; i++) {
      final speed = i == 0 ? 0.28 : 0.20;
      final offset = i == 0 ? 0.15 : 0.65;
      final cx = (((elapsed * speed + offset) % 1.9) - 0.45) * size.width;
      final cy = size.height * (i == 0 ? 0.14 : 0.30);
      final rect = Rect.fromCenter(
        center: Offset(cx, cy),
        width: size.width * 0.72,
        height: 44.0 + i * 16.0,
      );
      final a = _a((isDark ? 0.06 : 0.07) * gustPulse);
      sheenPaint.shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          Colors.transparent,
          windColor.withValues(alpha: a),
          Colors.transparent,
        ],
      ).createShader(rect);
      canvas.drawOval(rect, sheenPaint);
    }

    // 2. 纤细微斜的流线型风切丝（近乎平直、略带自然微弧，无卡通螺旋卷）
    final ribbonPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (final p in particles) {
      final startX = p.x * size.width;
      final baseY = p.y * size.height;
      final len = p.size * (0.95 + p.depth * 0.35);
      // 略微随风压斜向右下吹拂，起伏非常克制自然
      final drop = len * (0.04 + 0.03 * sin(p.phase));
      final gentleBend = sin(elapsed * 1.4 + p.phase) * (2.5 + p.depth * 3.5);
      final endX = startX + len;
      final endY = baseY + drop;

      final path = Path()
        ..moveTo(startX, baseY)
        ..quadraticBezierTo(
          startX + len * 0.50,
          baseY + drop * 0.50 + gentleBend,
          endX,
          endY,
        );

      final alpha = _a(p.alpha * 0.78 * gustPulse);
      ribbonPaint
        ..strokeWidth = 0.55 + p.depth * 0.85
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            windColor.withValues(alpha: 0.0),
            windColor.withValues(alpha: alpha * 0.55),
            windColor.withValues(alpha: alpha),
            windColor.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.25, 0.72, 1.0],
        ).createShader(
          Rect.fromLTRB(startX, baseY - 16, endX + 8, endY + 16),
        );

      canvas.drawPath(path, ribbonPaint);
    }

    if (calmMode) return;

    // 3. 被风卷起翻转的自然细小落叶与微尘（带叶脉细线与柔和暖灰/青灰配色）
    final dustPaint = Paint()..style = PaintingStyle.fill;
    final veinPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.55
      ..strokeCap = StrokeCap.round;

    final dustColor =
        isDark ? const Color(0xFFCBD5E1) : const Color(0xFF64748B);

    for (int i = 0; i < debris.length; i++) {
      final d = debris[i];
      final cx = d.x * size.width;
      final cy = d.y * size.height;
      final alpha = _a(d.alpha * gustPulse);

      if (d.isLeaf) {
        final leafColor = i % 2 == 0
            ? (isDark ? const Color(0xFF94A3B8) : const Color(0xFF78716C))
            : (isDark ? const Color(0xFF84A98C) : const Color(0xFF6B8E78));
        canvas.save();
        canvas.translate(cx, cy);
        canvas.rotate(d.angle);
        // 模拟叶片在空中翻转时的扁平透视感
        final flipScale = 0.45 + 0.55 * sin(elapsed * 3.0 + d.phase).abs();
        final w = d.size * 1.4;
        final h = d.size * 0.65 * flipScale;
        final leaf = Path()
          ..moveTo(-w, 0)
          ..quadraticBezierTo(-w * 0.1, -h, w, 0)
          ..quadraticBezierTo(-w * 0.1, h, -w, 0)
          ..close();
        dustPaint.color = leafColor.withValues(alpha: alpha * 0.92);
        canvas.drawPath(leaf, dustPaint);
        veinPaint.color = (isDark ? Colors.white : Colors.black)
            .withValues(alpha: alpha * 0.25);
        canvas.drawLine(Offset(-w * 0.72, 0), Offset(w * 0.65, 0), veinPaint);
        canvas.restore();
      } else {
        dustPaint.color = dustColor.withValues(alpha: alpha * 0.68);
        canvas.drawCircle(Offset(cx, cy), d.size * 0.75, dustPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WeatherPainter oldDelegate) => true;
}

import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 真实感烟花特效浮层：空气阻力微摆升空 + 炽热火线与脱落火星 + 柔和暮色天幕（浅色模式）+ 双环爆裂烟花
class FireworksOverlay {
  static OverlayEntry? _activeEntry;
  static _FireworksCanvasState? _activeState;

  /// 触发一次烟花齐射
  /// [burstCount] 同时/错落发射的烟花数量，默认 3 枚
  /// [withHaptics] 是否附带轻微震动反馈
  /// [dimSkyInLightMode] 浅色模式下是否在顶部叠加一层柔和的暮色渐变天幕以突出烟花光感
  static void show(
      BuildContext context, {
        int burstCount = 3,
        bool withHaptics = true,
        bool dimSkyInLightMode = true,
      }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    // 连续快速打勾时直接向当前画布追加齐射，避免天幕闪烁或打断正在绽放的烟花
    final state = _activeState;
    if (state != null && state.mounted && !state._finishing) {
      state.addSalvo(
        burstCount: burstCount.clamp(1, 5),
        withHaptics: withHaptics,
        dimSkyInLightMode: dimSkyInLightMode,
      );
      return;
    }

    late OverlayEntry entry;
    final key = GlobalKey<_FireworksCanvasState>();
    entry = OverlayEntry(
      builder: (_) => _FireworksCanvas(
        key: key,
        burstCount: burstCount.clamp(1, 5),
        withHaptics: withHaptics,
        dimSkyInLightMode: dimSkyInLightMode,
        onComplete: () {
          if (_activeEntry == entry) {
            _activeEntry = null;
            _activeState = null;
          }
          entry.remove();
        },
      ),
    );

    _activeEntry = entry;
    overlay.insert(entry);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_activeEntry == entry) {
        _activeState = key.currentState;
      }
    });
  }
}

class _FireworkPalette {
  final Color core;
  final Color primary;
  final Color secondary;
  final Color accent;
  final Color innerRing;

  const _FireworkPalette({
    required this.core,
    required this.primary,
    required this.secondary,
    required this.accent,
    required this.innerRing,
  });
}

class _FireworksCanvas extends StatefulWidget {
  final int burstCount;
  final bool withHaptics;
  final bool dimSkyInLightMode;
  final VoidCallback onComplete;

  const _FireworksCanvas({
    super.key,
    required this.burstCount,
    required this.withHaptics,
    required this.dimSkyInLightMode,
    required this.onComplete,
  });

  @override
  State<_FireworksCanvas> createState() => _FireworksCanvasState();
}

class _FireworksCanvasState extends State<_FireworksCanvas>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  final Random _rand = Random();
  final List<_Rocket> _rockets = [];
  final List<_TailEmber> _tailEmbers = [];
  final List<_SmokePuff> _smokes = [];
  final List<_Spark> _sparks = [];
  final List<_FlashHalo> _halos = [];
  final List<_ShockRing> _rings = [];

  bool _initialized = false;
  bool _finishing = false;
  bool _isDark = false;
  bool _withHaptics = true;
  bool _dimSky = true;
  double _curtainOpacity = 0.0;
  double _elapsed = 0.0;
  DateTime _lastFrameTime = DateTime.now();

  /// 深色模式：通透高亮配色
  static const List<_FireworkPalette> _darkPalettes = [
    _FireworkPalette(
      core: Color(0xFFFFF8DC),
      primary: Color(0xFFFFD166),
      secondary: Color(0xFFFF9F1C),
      accent: Color(0xFFFF6B00),
      innerRing: Color(0xFFFFF3C4),
    ),
    _FireworkPalette(
      core: Color(0xFFE0F2FE),
      primary: Color(0xFF38BDF8),
      secondary: Color(0xFF818CF8),
      accent: Color(0xFF3B82F6),
      innerRing: Color(0xFFFDE68A),
    ),
    _FireworkPalette(
      core: Color(0xFFFFE4E6),
      primary: Color(0xFFFB7185),
      secondary: Color(0xFFE11D48),
      accent: Color(0xFFBE123C),
      innerRing: Color(0xFFFED7AA),
    ),
    _FireworkPalette(
      core: Color(0xFFD1FAE5),
      primary: Color(0xFF34D399),
      secondary: Color(0xFF10B981),
      accent: Color(0xFF059669),
      innerRing: Color(0xFFFEF08A),
    ),
    _FireworkPalette(
      core: Color(0xFFF3E8FF),
      primary: Color(0xFFC084FC),
      secondary: Color(0xFFFACC15),
      accent: Color(0xFF9333EA),
      innerRing: Color(0xFFFFF7ED),
    ),
  ];

  /// 浅色模式：克制饱和的宝石色系 + 暖金内环（搭配柔和天幕不刺眼、不发白）
  static const List<_FireworkPalette> _lightPalettes = [
    // 鎏金琥珀
    _FireworkPalette(
      core: Color(0xFFFFF3C4),
      primary: Color(0xFFF59E0B),
      secondary: Color(0xFFEA580C),
      accent: Color(0xFF9A3412),
      innerRing: Color(0xFFFDE047),
    ),
    // 绯红浆果
    _FireworkPalette(
      core: Color(0xFFFFE4E6),
      primary: Color(0xFFF43F5E),
      secondary: Color(0xFFE11D48),
      accent: Color(0xFF9F1239),
      innerRing: Color(0xFFFBBF24),
    ),
    // 极光蔚蓝
    _FireworkPalette(
      core: Color(0xFFE0F2FE),
      primary: Color(0xFF0EA5E9),
      secondary: Color(0xFF2563EB),
      accent: Color(0xFF1E3A8A),
      innerRing: Color(0xFFFCD34D),
    ),
    // 翡翠松针
    _FireworkPalette(
      core: Color(0xFFD1FAE5),
      primary: Color(0xFF10B981),
      secondary: Color(0xFF059669),
      accent: Color(0xFF065F46),
      innerRing: Color(0xFFFDE68A),
    ),
    // 皇家紫晶
    _FireworkPalette(
      core: Color(0xFFF3E8FF),
      primary: Color(0xFFA855F7),
      secondary: Color(0xFFDB2777),
      accent: Color(0xFF701A75),
      innerRing: Color(0xFFFDE047),
    ),
  ];

  @override
  void initState() {
    super.initState();
    _withHaptics = widget.withHaptics;
    _dimSky = widget.dimSkyInLightMode;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )..addListener(_onTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isDark = Theme.of(context).brightness == Brightness.dark;
    if (_initialized) return;
    _initialized = true;
    final size = MediaQuery.sizeOf(context);
    _scheduleRockets(size, widget.burstCount);
    _lastFrameTime = DateTime.now();
    _controller.repeat();
  }

  void addSalvo({
    required int burstCount,
    required bool withHaptics,
    required bool dimSkyInLightMode,
  }) {
    if (_finishing || !mounted) return;
    _withHaptics = withHaptics;
    _dimSky = _dimSky || dimSkyInLightMode;
    if (_rockets.length >= 6) return;
    final size = MediaQuery.sizeOf(context);
    _scheduleRockets(size, burstCount.clamp(1, 3));
  }

  void _scheduleRockets(Size size, int count) {
    final palettes = _isDark ? _darkPalettes : _lightPalettes;
    final baseZones = count == 1
        ? [0.5]
        : count == 2
        ? [0.30, 0.70]
        : [0.22, 0.50, 0.78];

    final startPaletteIdx = _rand.nextInt(palettes.length);

    for (int i = 0; i < count; i++) {
      final zoneX = i < baseZones.length
          ? baseZones[i]
          : (0.18 + _rand.nextDouble() * 0.64);
      final startX = size.width * (zoneX + (_rand.nextDouble() - 0.5) * 0.08);
      final startY = size.height + 16.0;

      final targetY = size.height * (0.17 + _rand.nextDouble() * 0.19);
      final flightHeight = (startY - targetY).clamp(220.0, size.height * 0.9);

      const gravity = 420.0;
      final baseVy = -sqrt(2.0 * gravity * flightHeight) * 1.18;
      final vx = (_rand.nextDouble() - 0.5) * 58.0;
      final palette = palettes[(startPaletteIdx + i) % palettes.length];

      _rockets.add(
        _Rocket(
          delay: _elapsed +
              (i == 0 ? 0.0 : i * (0.20 + _rand.nextDouble() * 0.16)),
          x: startX,
          y: startY,
          vx: vx,
          vy: baseVy,
          targetY: targetY,
          wobbleFreq: 9.0 + _rand.nextDouble() * 6.0,
          wobbleAmp: 16.0 + _rand.nextDouble() * 14.0,
          wobblePhase: _rand.nextDouble() * pi * 2,
          palette: palette,
        ),
      );
    }
  }

  void _onTick() {
    if (_finishing) return;
    final now = DateTime.now();
    final dt = (now.difference(_lastFrameTime).inMicroseconds / 1e6)
        .clamp(0.001, 0.04);
    _lastFrameTime = now;
    _elapsed += dt;

    const rocketGravity = 420.0;
    const sparkGravity = 200.0;
    final rocketDrag = pow(0.66, dt).toDouble();
    final emberDrag = pow(0.28, dt).toDouble();
    final sparkDrag = pow(0.23, dt).toDouble();

    // 1. 浅色模式下控制顶部柔和暮色天幕淡入淡出
    final shouldDim = !_isDark &&
        _dimSky &&
        (_rockets.isNotEmpty || _halos.isNotEmpty || _sparks.length > 16);
    final targetCurtain = shouldDim ? 1.0 : 0.0;
    if (_curtainOpacity < targetCurtain) {
      _curtainOpacity = (_curtainOpacity + dt * 4.4).clamp(0.0, 1.0);
    } else if (_curtainOpacity > targetCurtain) {
      _curtainOpacity = (_curtainOpacity - dt * 1.45).clamp(0.0, 1.0);
    }

    // 2. 更新升空中的火箭
    for (int i = _rockets.length - 1; i >= 0; i--) {
      final r = _rockets[i];
      if (_elapsed < r.delay) continue;

      if (!r.launched) {
        r.launched = true;
        if (_withHaptics) {
          HapticFeedback.selectionClick();
        }
      }

      if (!r.inFusePause) {
        r.flightTime += dt;
        r.vx *= rocketDrag;
        r.vy = r.vy * rocketDrag + rocketGravity * dt;

        final speedRatio = (-r.vy / 450.0).clamp(0.0, 1.0);
        final wobbleVx =
            sin(r.flightTime * r.wobbleFreq + r.wobblePhase) *
                r.wobbleAmp *
                speedRatio;

        final prevX = r.x;
        final prevY = r.y;
        r.x += (r.vx + wobbleVx) * dt;
        r.y += r.vy * dt;

        r.streak.add(Offset(r.x, r.y));
        if (r.streak.length > 6) {
          r.streak.removeAt(0);
        }

        final dist =
        sqrt((r.x - prevX) * (r.x - prevX) + (r.y - prevY) * (r.y - prevY));
        final stepUnit = _isDark ? 5.5 : 4.8;
        final steps = (dist / stepUnit).ceil().clamp(1, 5);
        for (int s = 0; s < steps; s++) {
          final frac = s / steps;
          final ex = prevX + (r.x - prevX) * frac;
          final ey = prevY + (r.y - prevY) * frac;

          if (_rand.nextDouble() < 0.86) {
            final spread = (_rand.nextDouble() - 0.5) * 44.0;
            final downSpeed = 40.0 + _rand.nextDouble() * 92.0;
            _tailEmbers.add(
              _TailEmber(
                x: ex + (_rand.nextDouble() - 0.5) * 2.2,
                y: ey,
                vx: r.vx * 0.2 + spread,
                vy: downSpeed,
                radius: (_isDark ? 0.9 : 1.05) + _rand.nextDouble() * 1.2,
                maxLife: 0.28 + _rand.nextDouble() * 0.34,
                hotColor: const Color(0xFFFFF3C4),
                midColor: const Color(0xFFF59E0B),
                coolColor: _isDark
                    ? const Color(0xFFFF5E00)
                    : const Color(0xFFB45309),
              ),
            );
          }
        }

        r.smokeAccum += dt;
        if (r.smokeAccum >= 0.045) {
          r.smokeAccum = 0.0;
          _smokes.add(
            _SmokePuff(
              x: r.x + (_rand.nextDouble() - 0.5) * 3.0,
              y: r.y + 4.0,
              vx: (_rand.nextDouble() - 0.5) * 14.0,
              vy: 16.0 + _rand.nextDouble() * 18.0,
              radius: 3.8 + _rand.nextDouble() * 2.6,
              maxLife: 0.55 + _rand.nextDouble() * 0.35,
            ),
          );
        }

        if (r.y <= r.targetY || r.vy >= -38) {
          r.inFusePause = true;
          r.fuseTimer = 0.07 + _rand.nextDouble() * 0.05;
        }
      } else {
        r.vy += rocketGravity * 0.45 * dt;
        r.y += r.vy * dt;
        if (r.streak.isNotEmpty) {
          r.streak.removeAt(0);
        }
        r.fuseTimer -= dt;
        if (r.fuseTimer <= 0) {
          _explode(r);
          _rockets.removeAt(i);
        }
      }
    }

    // 3. 更新尾迹火星
    for (int i = _tailEmbers.length - 1; i >= 0; i--) {
      final e = _tailEmbers[i];
      e.vx *= emberDrag;
      e.vy = e.vy * emberDrag + 165.0 * dt;
      e.x += e.vx * dt;
      e.y += e.vy * dt;
      e.life -= dt / e.maxLife;
      if (e.life <= 0) {
        _tailEmbers.removeAt(i);
      }
    }

    // 4. 更新淡烟
    for (int i = _smokes.length - 1; i >= 0; i--) {
      final m = _smokes[i];
      m.x += m.vx * dt;
      m.y += m.vy * dt;
      m.radius += 13.0 * dt;
      m.life -= dt / m.maxLife;
      if (m.life <= 0) {
        _smokes.removeAt(i);
      }
    }

    // 5. 更新冲击波光环
    for (int i = _rings.length - 1; i >= 0; i--) {
      final rg = _rings[i];
      rg.life -= dt / rg.maxLife;
      rg.radius += rg.expandSpeed * dt;
      if (rg.life <= 0) {
        _rings.removeAt(i);
      }
    }

    // 6. 更新爆炸闪光光晕
    for (int i = _halos.length - 1; i >= 0; i--) {
      final h = _halos[i];
      h.life -= dt / h.maxLife;
      h.radius += h.expandSpeed * dt;
      if (h.life <= 0) {
        _halos.removeAt(i);
      }
    }

    // 7. 更新爆炸粒子 + 二次碎星爆裂
    final List<_Spark> spawned = [];
    for (int i = _sparks.length - 1; i >= 0; i--) {
      final s = _sparks[i];
      s.trail.add(Offset(s.x, s.y));
      if (s.trail.length > s.maxTrail) {
        s.trail.removeAt(0);
      }

      s.vx *= sparkDrag;
      s.vy *= sparkDrag;
      s.vy += sparkGravity * s.gravityScale * dt;
      s.x += s.vx * dt;
      s.y += s.vy * dt;
      s.life -= dt / s.maxLife;

      if (s.canCrackle && !s.crackled && s.life <= 0.28) {
        s.crackled = true;
        final subCount = 3 + _rand.nextInt(2);
        for (int k = 0; k < subCount; k++) {
          final ang = _rand.nextDouble() * pi * 2;
          final spd = 28.0 + _rand.nextDouble() * 48.0;
          spawned.add(
            _Spark(
              x: s.x,
              y: s.y,
              vx: cos(ang) * spd + s.vx * 0.25,
              vy: sin(ang) * spd + s.vy * 0.25,
              color: Color.lerp(s.color, Colors.white, 0.55) ?? s.color,
              coolColor: s.color,
              radius: _isDark ? 0.95 : 1.05,
              maxLife: 0.22 + _rand.nextDouble() * 0.14,
              maxTrail: 2,
              gravityScale: 0.65,
              twinkle: true,
              canCrackle: false,
            ),
          );
        }
      }

      if (s.life <= 0) {
        _sparks.removeAt(i);
      }
    }
    if (spawned.isNotEmpty) {
      _sparks.addAll(spawned);
    }

    final hasActive = _rockets.isNotEmpty ||
        _tailEmbers.isNotEmpty ||
        _smokes.isNotEmpty ||
        _sparks.isNotEmpty ||
        _halos.isNotEmpty ||
        _rings.isNotEmpty;

    if (!hasActive && _curtainOpacity <= 0.005) {
      _finishing = true;
      _curtainOpacity = 0.0;
      _controller.stop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onComplete();
      });
    }
  }

  void _explode(_Rocket rocket) {
    if (_withHaptics) {
      HapticFeedback.lightImpact();
    }

    final p = rocket.palette;

    // 1. 克制的中心闪光与色彩柔晕（避免炸成白斑）
    _halos.add(
      _FlashHalo(
        x: rocket.x,
        y: rocket.y,
        color: p.core,
        radius: 6,
        expandSpeed: 165,
        maxLife: 0.13,
        maxAlpha: _isDark ? 0.42 : 0.30,
      ),
    );
    _halos.add(
      _FlashHalo(
        x: rocket.x,
        y: rocket.y,
        color: p.primary,
        radius: 14,
        expandSpeed: 195,
        maxLife: 0.36,
        maxAlpha: _isDark ? 0.28 : 0.22,
      ),
    );

    // 2. 极细扩张冲击波环
    _rings.add(
      _ShockRing(
        x: rocket.x,
        y: rocket.y,
        color: _isDark ? p.core : p.primary,
        radius: 10,
        expandSpeed: 260,
        maxLife: 0.26,
      ),
    );

    // 3. 外层主环：细长垂柳/菊花拖尾星体
    final int outerCount = 60 + _rand.nextInt(14);
    for (int i = 0; i < outerCount; i++) {
      final angle =
          (pi * 2 * i / outerCount) + (_rand.nextDouble() - 0.5) * 0.10;
      final shellFactor = 0.56 + 0.44 * sqrt(_rand.nextDouble());
      final speed = (155.0 + _rand.nextDouble() * 145.0) * shellFactor;
      final usePrimary = _rand.nextDouble() < 0.60;

      _sparks.add(
        _Spark(
          x: rocket.x,
          y: rocket.y,
          vx: cos(angle) * speed,
          vy: sin(angle) * speed,
          color: usePrimary ? p.primary : p.secondary,
          coolColor: p.accent,
          radius: (_isDark ? 1.45 : 1.55) + _rand.nextDouble() * 1.05,
          maxLife: 1.05 + _rand.nextDouble() * 0.78,
          maxTrail: 7 + _rand.nextInt(4),
          gravityScale: 0.88 + _rand.nextDouble() * 0.32,
          twinkle: _rand.nextDouble() < 0.42,
          canCrackle: _rand.nextDouble() < 0.18,
        ),
      );
    }

    // 4. 内层撞色亮环
    const int innerCount = 22;
    for (int i = 0; i < innerCount; i++) {
      final angle =
          (pi * 2 * i / innerCount) + (_rand.nextDouble() - 0.5) * 0.08;
      final speed = 78.0 + _rand.nextDouble() * 28.0;
      _sparks.add(
        _Spark(
          x: rocket.x,
          y: rocket.y,
          vx: cos(angle) * speed,
          vy: sin(angle) * speed,
          color: p.innerRing,
          coolColor: p.primary,
          radius: (_isDark ? 1.15 : 1.30) + _rand.nextDouble() * 0.65,
          maxLife: 0.72 + _rand.nextDouble() * 0.36,
          maxTrail: 4,
          gravityScale: 0.72,
          twinkle: true,
          canCrackle: false,
        ),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _isDark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            size: Size.infinite,
            painter: _FireworksPainter(
              rockets: _rockets,
              tailEmbers: _tailEmbers,
              smokes: _smokes,
              sparks: _sparks,
              halos: _halos,
              rings: _rings,
              isDark: _isDark,
              curtainOpacity: _curtainOpacity,
              elapsed: _elapsed,
            ),
          ),
        ),
      ),
    );
  }
}

class _Rocket {
  final double delay;
  bool launched = false;
  bool inFusePause = false;
  double fuseTimer = 0.0;
  double flightTime = 0.0;
  double smokeAccum = 0.0;
  double x;
  double y;
  double vx;
  double vy;
  final double targetY;
  final double wobbleFreq;
  final double wobbleAmp;
  final double wobblePhase;
  final _FireworkPalette palette;
  final List<Offset> streak = [];

  _Rocket({
    required this.delay,
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.targetY,
    required this.wobbleFreq,
    required this.wobbleAmp,
    required this.wobblePhase,
    required this.palette,
  });
}

class _TailEmber {
  double x;
  double y;
  double vx;
  double vy;
  final double radius;
  final double maxLife;
  double life = 1.0;
  final Color hotColor;
  final Color midColor;
  final Color coolColor;

  _TailEmber({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.radius,
    required this.maxLife,
    required this.hotColor,
    required this.midColor,
    required this.coolColor,
  });
}

class _SmokePuff {
  double x;
  double y;
  final double vx;
  final double vy;
  double radius;
  final double maxLife;
  double life = 1.0;

  _SmokePuff({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.radius,
    required this.maxLife,
  });
}

class _ShockRing {
  final double x;
  final double y;
  final Color color;
  double radius;
  final double expandSpeed;
  final double maxLife;
  double life = 1.0;

  _ShockRing({
    required this.x,
    required this.y,
    required this.color,
    required this.radius,
    required this.expandSpeed,
    required this.maxLife,
  });
}

class _Spark {
  double x;
  double y;
  double vx;
  double vy;
  final Color color;
  final Color coolColor;
  final double radius;
  final double maxLife;
  double life = 1.0;
  final int maxTrail;
  final double gravityScale;
  final bool twinkle;
  final bool canCrackle;
  bool crackled = false;
  final List<Offset> trail = [];

  _Spark({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.color,
    required this.coolColor,
    required this.radius,
    required this.maxLife,
    required this.maxTrail,
    required this.gravityScale,
    required this.twinkle,
    required this.canCrackle,
  });
}

class _FlashHalo {
  final double x;
  final double y;
  final Color color;
  double radius;
  final double expandSpeed;
  final double maxLife;
  final double maxAlpha;
  double life = 1.0;

  _FlashHalo({
    required this.x,
    required this.y,
    required this.color,
    required this.radius,
    required this.expandSpeed,
    required this.maxLife,
    required this.maxAlpha,
  });
}

class _FireworksPainter extends CustomPainter {
  final List<_Rocket> rockets;
  final List<_TailEmber> tailEmbers;
  final List<_SmokePuff> smokes;
  final List<_Spark> sparks;
  final List<_FlashHalo> halos;
  final List<_ShockRing> rings;
  final bool isDark;
  final double curtainOpacity;
  final double elapsed;

  _FireworksPainter({
    required this.rockets,
    required this.tailEmbers,
    required this.smokes,
    required this.sparks,
    required this.halos,
    required this.rings,
    required this.isDark,
    required this.curtainOpacity,
    required this.elapsed,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final blend = isDark ? BlendMode.plus : BlendMode.srcOver;
    final haloBlend = isDark ? BlendMode.plus : BlendMode.srcOver;

    // 1. 浅色模式下顶部轻薄暮蓝渐变天幕：提供适当对比但不压暗画面、不引起过曝
    if (!isDark && curtainOpacity > 0.005) {
      final skyPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.40, 0.76, 1.0],
          colors: [
            const Color(0xFF0B1426).withValues(alpha: 0.38 * curtainOpacity),
            const Color(0xFF0F1C33).withValues(alpha: 0.25 * curtainOpacity),
            const Color(0xFF14243D).withValues(alpha: 0.08 * curtainOpacity),
            const Color(0xFF14243D).withValues(alpha: 0.0),
          ],
        ).createShader(Offset.zero & size);
      canvas.drawRect(Offset.zero & size, skyPaint);
    }

    // 2. 升空淡烟
    final smokeColor = isDark ? Colors.white : const Color(0xFF64748B);
    final smokePaint = Paint()..style = PaintingStyle.fill;
    for (final m in smokes) {
      final a = (m.life * (isDark ? 0.07 : 0.10)).clamp(0.0, 1.0);
      smokePaint.color = smokeColor.withValues(alpha: a);
      canvas.drawCircle(Offset(m.x, m.y), m.radius, smokePaint);
    }

    // 3. 炸开瞬间的极细冲击波环
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..blendMode = haloBlend;
    for (final rg in rings) {
      final t = rg.life.clamp(0.0, 1.0);
      ringPaint
        ..color = rg.color.withValues(alpha: t * (isDark ? 0.28 : 0.22))
        ..strokeWidth = 0.8 + t * 1.2;
      canvas.drawCircle(Offset(rg.x, rg.y), rg.radius, ringPaint);
    }

    // 4. 爆炸中心闪光光晕（三次方快速衰减，避免糊成白团）
    for (final h in halos) {
      final t = h.life.clamp(0.0, 1.0);
      final a = (t * t * t * h.maxAlpha).clamp(0.0, 1.0);
      final paint = Paint()
        ..blendMode = haloBlend
        ..shader = RadialGradient(
          colors: [
            h.color.withValues(alpha: a),
            h.color.withValues(alpha: 0.0),
          ],
        ).createShader(
          Rect.fromCircle(center: Offset(h.x, h.y), radius: h.radius),
        );
      canvas.drawCircle(Offset(h.x, h.y), h.radius, paint);
    }

    // 5. 升空火箭脱落的火星尾迹
    final emberPaint = Paint()
      ..style = PaintingStyle.fill
      ..blendMode = blend;
    for (final e in tailEmbers) {
      final t = e.life.clamp(0.0, 1.0);
      final col = t > 0.55
          ? (Color.lerp(e.midColor, e.hotColor, (t - 0.55) / 0.45) ?? e.hotColor)
          : (Color.lerp(e.coolColor, e.midColor, t / 0.55) ?? e.midColor);
      emberPaint.color = col.withValues(alpha: t * (isDark ? 0.88 : 0.84));
      canvas.drawCircle(
        Offset(e.x, e.y),
        e.radius * (0.45 + 0.55 * t),
        emberPaint,
      );
    }

    // 6. 升空火箭短炽热残影 + 弹头
    final streakPaint = Paint()
      ..strokeCap = StrokeCap.round
      ..blendMode = blend;
    for (final r in rockets) {
      if (!r.launched) continue;

      for (int i = 1; i < r.streak.length; i++) {
        final segT = i / r.streak.length;
        streakPaint
          ..color = (isDark
              ? const Color(0xFFFFD166)
              : const Color(0xFFEA580C))
              .withValues(alpha: segT * (isDark ? 0.50 : 0.58))
          ..strokeWidth = (isDark ? 1.3 : 1.7) * segT;
        canvas.drawLine(r.streak[i - 1], r.streak[i], streakPaint);
      }

      final flicker = 0.88 + 0.12 * sin(elapsed * 58.0 + r.wobblePhase);
      final glowRadius = (r.inFusePause ? 5.5 : 8.0) * flicker;
      final glowPaint = Paint()
        ..blendMode = haloBlend
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFFFF3C4).withValues(alpha: 0.80),
            const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.40 : 0.44),
            const Color(0xFFEA580C).withValues(alpha: 0.0),
          ],
        ).createShader(
          Rect.fromCircle(center: Offset(r.x, r.y), radius: glowRadius),
        );
      canvas.drawCircle(Offset(r.x, r.y), glowRadius, glowPaint);

      if (!isDark) {
        canvas.drawCircle(
          Offset(r.x, r.y),
          r.inFusePause ? 2.1 : 2.6,
          Paint()..color = const Color(0xFFEA580C).withValues(alpha: 0.58),
        );
      }

      canvas.drawCircle(
        Offset(r.x, r.y),
        r.inFusePause ? 1.4 : 1.8,
        Paint()..color = Colors.white.withValues(alpha: 0.90),
      );
    }

    // 7. 爆炸粒子与克制光晕拖尾
    final glowLinePaint = Paint()
      ..strokeCap = StrokeCap.round
      ..blendMode = blend;
    final linePaint = Paint()
      ..strokeCap = StrokeCap.round
      ..blendMode = blend;
    final headPaint = Paint()
      ..style = PaintingStyle.fill
      ..blendMode = blend;

    for (final s in sparks) {
      double lifeAlpha = s.life.clamp(0.0, 1.0);
      if (s.twinkle && s.life < 0.48) {
        final blink = 0.42 + 0.58 * sin(elapsed * 44 + s.x * 0.3 + s.y * 0.2);
        lifeAlpha *= blink;
      }

      final sparkColor =
          Color.lerp(s.coolColor, s.color, (s.life * 1.15).clamp(0.0, 1.0)) ??
              s.color;
      final baseA = (lifeAlpha * (isDark ? 0.96 : 0.88)).clamp(0.0, 1.0);

      // 浅色模式下仅在前半程垫一层极轻柔色晕，避免线条糊成一片
      if (!isDark && s.trail.length > 1 && s.life > 0.20) {
        for (int i = 1; i < s.trail.length; i++) {
          final segT = i / s.trail.length;
          glowLinePaint
            ..color = s.color.withValues(alpha: baseA * segT * 0.11)
            ..strokeWidth = s.radius * (0.9 + segT * 0.7);
          canvas.drawLine(s.trail[i - 1], s.trail[i], glowLinePaint);
        }
      }

      for (int i = 1; i < s.trail.length; i++) {
        final segT = i / s.trail.length;
        linePaint
          ..color =
          sparkColor.withValues(alpha: baseA * segT * (isDark ? 0.68 : 0.76))
          ..strokeWidth = s.radius * (0.32 + segT * 0.54);
        canvas.drawLine(s.trail[i - 1], s.trail[i], linePaint);
      }

      if (!isDark && s.life > 0.18) {
        headPaint.color = s.color.withValues(alpha: baseA * 0.15);
        canvas.drawCircle(Offset(s.x, s.y), s.radius * 1.65, headPaint);
      }

      headPaint.color = sparkColor.withValues(alpha: baseA);
      canvas.drawCircle(Offset(s.x, s.y), s.radius, headPaint);

      // 白亮高光芯仅在刚炸开时短促闪现，防止中心发白过曝
      if (s.life > 0.62) {
        final coreAlpha =
        ((s.life - 0.62) / 0.38 * (isDark ? 0.78 : 0.58)).clamp(0.0, 1.0);
        headPaint.color = Colors.white.withValues(alpha: coreAlpha);
        canvas.drawCircle(Offset(s.x, s.y), s.radius * 0.38, headPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FireworksPainter oldDelegate) => true;
}
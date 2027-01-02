import 'dart:async';
import 'package:flutter/material.dart';

/// 1. 底部导航 / 侧边栏切换页面：懒加载保活（IndexedStack）+ RepaintBoundary GPU 纹理级轻盈过渡
class FluentPageSwitcher extends StatefulWidget {
  final int currentIndex;
  final List<Widget> pages;

  const FluentPageSwitcher({
    super.key,
    required this.currentIndex,
    required this.pages,
  });

  @override
  State<FluentPageSwitcher> createState() => _FluentPageSwitcherState();
}

class _FluentPageSwitcherState extends State<FluentPageSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;
  late final Animation<double> _scale;
  final Set<int> _mountedIndices = {};
  final List<Timer> _prewarmTimers = [];

  @override
  void initState() {
    super.initState();
    _mountedIndices.add(widget.currentIndex);
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      value: 1.0,
    );
    final curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _fade = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    _slide = Tween<Offset>(
      begin: const Offset(0.0, 0.025),
      end: Offset.zero,
    ).animate(curved);
    _scale = Tween<double>(begin: 0.985, end: 1.0).animate(curved);

    // 首屏渲染完成后分帧静默预热其余页面，不拖慢启动，且第一次切页也能零卡顿秒开
    WidgetsBinding.instance.addPostFrameCallback((_) {
      int step = 0;
      for (int i = 0; i < widget.pages.length; i++) {
        if (i == widget.currentIndex) continue;
        step++;
        final target = i;
        final timer = Timer(Duration(milliseconds: 140 * step), () {
          if (!mounted || _mountedIndices.contains(target)) return;
          setState(() => _mountedIndices.add(target));
        });
        _prewarmTimers.add(timer);
      }
    });
  }

  @override
  void didUpdateWidget(covariant FluentPageSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex) {
      _mountedIndices.add(widget.currentIndex);
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    for (final t in _prewarmTimers) {
      t.cancel();
    }
    _prewarmTimers.clear();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SlideTransition(
      position: _slide,
      child: ScaleTransition(
        scale: _scale,
        child: FadeTransition(
          opacity: _fade,
          child: IndexedStack(
            index: widget.currentIndex,
            children: List.generate(widget.pages.length, (i) {
              if (!_mountedIndices.contains(i)) {
                return const SizedBox.shrink();
              }
              return RepaintBoundary(
                child: widget.pages[i],
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// 2. 卡片 / 列表项交错入场动画（依次滑入 + 渐显）
class StaggeredEntrance extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration baseDelay;

  const StaggeredEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.baseDelay = const Duration(milliseconds: 35),
  });

  @override
  State< StaggeredEntrance > createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State< StaggeredEntrance >
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation< double > _opacity;
  late final Animation< Offset > _slide;
  late final Animation< double > _scale;
  Timer? _delayTimer;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    final curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _opacity = Tween< double >(begin: 0.0, end: 1.0).animate(curved);
    _slide = Tween< Offset >(begin: const Offset(0.0, 0.05), end: Offset.zero).animate(curved);
    _scale = Tween< double >(begin: 0.96, end: 1.0).animate(curved);

    final delayMs = (widget.index.clamp(0, 10)) * widget.baseDelay.inMilliseconds;
    _delayTimer = Timer(Duration(milliseconds: delayMs), () {
      if (mounted) _ctrl.forward();
    });
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SlideTransition(
      position: _slide,
      child: ScaleTransition(
        scale: _scale,
        child: FadeTransition(
          opacity: _opacity,
          child: widget.child,
        ),
      ),
    );
  }
}

/// 3. 按压微缩弹簧反馈（给卡片、按钮增加跟手质感）
class SpringPressWrapper extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;

  const SpringPressWrapper({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
  });

  @override
  State< SpringPressWrapper > createState() => _SpringPressWrapperState();
}

class _SpringPressWrapperState extends State< SpringPressWrapper > {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: Duration(milliseconds: _pressed ? 70 : 150),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// 克制的脉冲呼吸小红点（适用于未读消息、新版本更新提示）
class PulsingDot extends StatefulWidget {
  final double size;
  final Color color;

  const PulsingDot({
    super.key,
    this.size = 7.5,
    this.color = const Color(0xFFF43F5E),
  });

  @override
  State<PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) {
              final t = Curves.easeOut.transform(_ctrl.value);
              return Transform.scale(
                scale: 1.0 + t * 1.45,
                child: Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: (1.0 - t) * 0.45),
                  ),
                ),
              );
            },
          ),
          Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.color,
            ),
          ),
        ],
      ),
    );
  }
}
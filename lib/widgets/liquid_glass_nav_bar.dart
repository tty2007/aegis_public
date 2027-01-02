import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class LiquidNavItem {
  final IconData icon;
  final IconData activeIcon;
  final String label;

  const LiquidNavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });
}

/// 高级悬浮液态玻璃底栏（纤薄光学比例 + 镜面顶光 + 水滴微浮滑块 + 零负担 RepaintBoundary）
class LiquidGlassNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<LiquidNavItem> items;

  const LiquidGlassNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final accentColor =
        isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);

    const double barHeight = 62.0;
    const double outerRadius = 31.0;
    const double innerPadding = 5.0;
    const double pillRadius = outerRadius - innerPadding;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        bottomPadding > 0 ? bottomPadding + 8 : 16,
      ),
      child: Center(
        heightFactor: 1.0,
        child: RepaintBoundary(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Container(
              height: barHeight,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(outerRadius),
                boxShadow: [
                  BoxShadow(
                    color: (isDark ? Colors.black : const Color(0xFF0F172A))
                        .withValues(alpha: isDark ? 0.44 : 0.09),
                    blurRadius: 20,
                    spreadRadius: -4,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(outerRadius),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: CustomPaint(
                    foregroundPainter: _LiquidRimPainter(
                      isDark: isDark,
                      radius: outerRadius,
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(innerPadding),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(outerRadius),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: isDark
                              ? [
                                  const Color(0xFF1E293B)
                                      .withValues(alpha: 0.78),
                                  const Color(0xFF0F172A)
                                      .withValues(alpha: 0.70),
                                ]
                              : [
                                  Colors.white.withValues(alpha: 0.86),
                                  const Color(0xFFF8FAFC)
                                      .withValues(alpha: 0.76),
                                ],
                        ),
                      ),
                      child: Stack(
                        children: [
                          // 顶部极细光学镜面高光带
                          Positioned(
                            top: -innerPadding,
                            left: 28,
                            right: 28,
                            child: IgnorePointer(
                              child: Container(
                                height: 1.0,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Colors.transparent,
                                      Colors.white
                                          .withValues(alpha: isDark ? 0.34 : 0.95),
                                      Colors.transparent,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final count = items.length;
                              final itemWidth = constraints.maxWidth / count;

                              return Stack(
                                children: [
                                  // 悬浮水滴选中胶囊滑块
                                  AnimatedPositioned(
                                    duration: const Duration(milliseconds: 240),
                                    curve: Curves.easeOutCubic,
                                    left: currentIndex * itemWidth,
                                    top: 0,
                                    bottom: 0,
                                    width: itemWidth,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius:
                                            BorderRadius.circular(pillRadius),
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: isDark
                                              ? [
                                                  const Color(0xFF38BDF8)
                                                      .withValues(alpha: 0.20),
                                                  const Color(0xFF0284C7)
                                                      .withValues(alpha: 0.12),
                                                ]
                                              : [
                                                  Colors.white
                                                      .withValues(alpha: 0.98),
                                                  const Color(0xFFF0F9FF)
                                                      .withValues(alpha: 0.88),
                                                ],
                                        ),
                                        border: Border.all(
                                          color: isDark
                                              ? const Color(0xFF7DD3FC)
                                                  .withValues(alpha: 0.24)
                                              : const Color(0xFF0284C7)
                                                  .withValues(alpha: 0.08),
                                          width: 0.8,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: (isDark
                                                    ? accentColor
                                                    : const Color(0xFF0F172A))
                                                .withValues(
                                                    alpha: isDark ? 0.18 : 0.06),
                                            blurRadius: 10,
                                            offset: const Offset(0, 3),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  // 导航按钮行
                                  Row(
                                    children: [
                                      for (int i = 0; i < count; i++)
                                        Expanded(
                                          child: _LiquidNavButton(
                                            item: items[i],
                                            selected: i == currentIndex,
                                            accentColor: accentColor,
                                            isDark: isDark,
                                            onTap: () {
                                              if (i != currentIndex) {
                                                HapticFeedback.selectionClick();
                                                onTap(i);
                                              }
                                            },
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiquidNavButton extends StatelessWidget {
  final LiquidNavItem item;
  final bool selected;
  final Color accentColor;
  final bool isDark;
  final VoidCallback onTap;

  const _LiquidNavButton({
    required this.item,
    required this.selected,
    required this.accentColor,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final inactiveColor = isDark
        ? Colors.white.withValues(alpha: 0.48)
        : const Color(0xFF64748B);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: AnimatedScale(
          scale: selected ? 1.03 : 0.96,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                selected ? item.activeIcon : item.icon,
                size: 20,
                color: selected ? accentColor : inactiveColor,
              ),
              const SizedBox(height: 2.5),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                style: TextStyle(
                  fontSize: 10.5,
                  letterSpacing: 0.2,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? accentColor : inactiveColor,
                ),
                child: Text(item.label, maxLines: 1),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 液态玻璃极细折射边缘描边绘制器（顶边亮泽、底边微冷反光）
class _LiquidRimPainter extends CustomPainter {
  final bool isDark;
  final double radius;

  _LiquidRimPainter({required this.isDark, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(radius - 0.5),
    );

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.95
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isDark
            ? [
                Colors.white.withValues(alpha: 0.28),
                Colors.white.withValues(alpha: 0.05),
                const Color(0xFF38BDF8).withValues(alpha: 0.16),
              ]
            : [
                Colors.white.withValues(alpha: 0.95),
                const Color(0xFFCBD5E1).withValues(alpha: 0.28),
                const Color(0xFF0284C7).withValues(alpha: 0.12),
              ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(rect);

    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _LiquidRimPainter oldDelegate) =>
      oldDelegate.isDark != isDark || oldDelegate.radius != radius;
}

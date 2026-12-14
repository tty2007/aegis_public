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

/// 悬浮液态玻璃底栏（高折射模糊 + 顶部高光边缘 + 流体滑动胶囊）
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
    final accentColor = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, bottomPadding > 0 ? bottomPadding + 6 : 14),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Container(
            height: 66,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(33),
              boxShadow: [
                BoxShadow(
                  color: (isDark ? Colors.black : const Color(0xFF0F172A))
                      .withValues(alpha: isDark ? 0.42 : 0.12),
                  blurRadius: 26,
                  spreadRadius: -4,
                  offset: const Offset(0, 10),
                ),
                BoxShadow(
                  color: accentColor.withValues(alpha: isDark ? 0.12 : 0.08),
                  blurRadius: 16,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(33),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                child: CustomPaint(
                  foregroundPainter: _LiquidRimPainter(isDark: isDark),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(33),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: isDark
                            ? [
                          const Color(0xFF1E293B).withValues(alpha: 0.72),
                          const Color(0xFF0F172A).withValues(alpha: 0.56),
                        ]
                            : [
                          Colors.white.withValues(alpha: 0.78),
                          const Color(0xFFF0F9FF).withValues(alpha: 0.58),
                        ],
                      ),
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final count = items.length;
                        final itemWidth = constraints.maxWidth / count;

                        return Stack(
                          children: [
                            // 流体滑动高光胶囊指示器
                            AnimatedPositioned(
                              duration: const Duration(milliseconds: 340),
                              curve: Curves.easeOutBack,
                              left: currentIndex * itemWidth,
                              top: 0,
                              bottom: 0,
                              width: itemWidth,
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(27),
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: isDark
                                        ? [
                                      const Color(0xFF38BDF8).withValues(alpha: 0.28),
                                      const Color(0xFF0284C7).withValues(alpha: 0.14),
                                    ]
                                        : [
                                      Colors.white.withValues(alpha: 0.92),
                                      const Color(0xFFE0F2FE).withValues(alpha: 0.75),
                                    ],
                                  ),
                                  border: Border.all(
                                    color: isDark
                                        ? const Color(0xFF7DD3FC).withValues(alpha: 0.35)
                                        : Colors.white.withValues(alpha: 0.95),
                                    width: 1.1,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: accentColor.withValues(alpha: isDark ? 0.22 : 0.14),
                                      blurRadius: 12,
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
        ? Colors.white.withValues(alpha: 0.62)
        : const Color(0xFF475569);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: AnimatedScale(
          scale: selected ? 1.04 : 0.96,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                selected ? item.activeIcon : item.icon,
                size: 21,
                color: selected ? accentColor : inactiveColor,
              ),
              const SizedBox(height: 2),
              Text(
                item.label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? accentColor : inactiveColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 液态玻璃边缘高光折射描边绘制器（上边缘亮泽、下边缘柔和反光）
class _LiquidRimPainter extends CustomPainter {
  final bool isDark;
  _LiquidRimPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect.deflate(0.6), const Radius.circular(32.4));

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isDark
            ? [
          Colors.white.withValues(alpha: 0.36),
          Colors.white.withValues(alpha: 0.06),
          const Color(0xFF38BDF8).withValues(alpha: 0.22),
        ]
            : [
          Colors.white.withValues(alpha: 0.96),
          Colors.white.withValues(alpha: 0.32),
          const Color(0xFF0284C7).withValues(alpha: 0.18),
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(rect);

    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _LiquidRimPainter oldDelegate) => oldDelegate.isDark != isDark;
}
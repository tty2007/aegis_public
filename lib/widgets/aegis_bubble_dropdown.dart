import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 通用气泡浮窗下拉选择器：从触发按钮位置弹性撑出圆角毛玻璃菜单，全应用统一手感
class AegisBubbleDropdown<T> extends StatelessWidget {
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;
  final double height;
  final double menuWidth;
  final Color? accentColor;
  final Color? backgroundColor;
  final Color? borderColor;
  final Color? textColor;
  final IconData icon;
  final double fontSize;
  final FontWeight fontWeight;

  const AegisBubbleDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.height = 31,
    this.menuWidth = 148,
    this.accentColor,
    this.backgroundColor,
    this.borderColor,
    this.textColor,
    this.icon = Icons.unfold_more_rounded,
    this.fontSize = 13,
    this.fontWeight = FontWeight.w500,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent =
        accentColor ?? (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7));
    final fg = textColor ?? (isDark ? Colors.white : const Color(0xFF0F172A));
    final bg =
        backgroundColor ?? accent.withValues(alpha: isDark ? 0.12 : 0.06);
    final border = borderColor ?? fg.withValues(alpha: 0.12);

    final selectedItem = items.firstWhere(
      (item) => item.value == value,
      orElse: () => items.first,
    );

    return Builder(
      builder: (btnContext) => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () async {
            HapticFeedback.selectionClick();
            final box = btnContext.findRenderObject() as RenderBox?;
            if (box == null) return;
            final overlay =
                Overlay.of(btnContext).context.findRenderObject() as RenderBox;
            final offset = box.localToGlobal(Offset.zero, ancestor: overlay);
            final size = box.size;
            final screen = overlay.size;

            const double itemHeight = 38;
            final double estMenuHeight = items.length * itemHeight + 12;
            final bool openUp =
                offset.dy + size.height + estMenuHeight + 16 > screen.height;
            final double left = (offset.dx + size.width - menuWidth)
                .clamp(12.0, screen.width - menuWidth - 12.0);
            final double top = openUp
                ? (offset.dy - estMenuHeight - 6)
                    .clamp(12.0, screen.height - 12.0)
                : offset.dy + size.height + 6;

            final picked = await showGeneralDialog<T>(
              context: btnContext,
              barrierDismissible: true,
              barrierLabel: "关闭菜单",
              barrierColor: Colors.transparent,
              transitionDuration: const Duration(milliseconds: 420),
              pageBuilder: (dialogCtx, anim, __) {
                final scaleCurve = CurvedAnimation(
                  parent: anim,
                  curve: Curves.easeOutBack,
                  reverseCurve: Curves.easeInCubic,
                );
                final fadeCurve = CurvedAnimation(
                  parent: anim,
                  curve: const Interval(0.0, 0.48, curve: Curves.easeOut),
                  reverseCurve: const Interval(0.35, 1.0, curve: Curves.easeIn),
                );
                final count = items.length;
                final double step =
                    count <= 1 ? 0.0 : (0.42 / (count - 1)).clamp(0.04, 0.11);

                return Stack(
                  children: [
                    Positioned(
                      left: left,
                      top: top,
                      width: menuWidth,
                      child: FadeTransition(
                        opacity: fadeCurve,
                        child: ScaleTransition(
                          scale: Tween<double>(begin: 0.18, end: 1.0)
                              .animate(scaleCurve),
                          alignment: openUp
                              ? const Alignment(0.68, 1.0)
                              : const Alignment(0.68, -1.0),
                          child: Material(
                            color: Colors.transparent,
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF1E293B)
                                        .withValues(alpha: 0.96)
                                    : Colors.white.withValues(alpha: 0.97),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.14)
                                      : Colors.black.withValues(alpha: 0.08),
                                  width: 0.8,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(
                                        alpha: isDark ? 0.42 : 0.12),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: List.generate(count, (idx) {
                                  final item = items[idx];
                                  final isSelected = item.value == value;
                                  // 从最靠近触发按钮的那一项开始依次交错浮现
                                  final order =
                                      openUp ? (count - 1 - idx) : idx;
                                  final start =
                                      (0.08 + order * step).clamp(0.0, 0.62);
                                  final end = (start + 0.36).clamp(0.0, 1.0);
                                  final itemCurve = CurvedAnimation(
                                    parent: anim,
                                    curve: Interval(
                                      start,
                                      end,
                                      curve: Curves.easeOutCubic,
                                    ),
                                    reverseCurve: const Interval(
                                      0.0,
                                      0.55,
                                      curve: Curves.easeInCubic,
                                    ),
                                  );

                                  return FadeTransition(
                                    opacity: itemCurve,
                                    child: SlideTransition(
                                      position: Tween<Offset>(
                                        begin: Offset(
                                          0,
                                          openUp ? 0.34 : -0.34,
                                        ),
                                        end: Offset.zero,
                                      ).animate(itemCurve),
                                      child: ScaleTransition(
                                        scale: Tween<double>(
                                          begin: 0.90,
                                          end: 1.0,
                                        ).animate(itemCurve),
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(11),
                                          onTap: () {
                                            HapticFeedback.selectionClick();
                                            Navigator.pop(
                                                dialogCtx, item.value);
                                          },
                                          child: Container(
                                            height: itemHeight,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 11,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isSelected
                                                  ? accent.withValues(
                                                      alpha:
                                                          isDark ? 0.18 : 0.11,
                                                    )
                                                  : Colors.transparent,
                                              borderRadius:
                                                  BorderRadius.circular(11),
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: DefaultTextStyle(
                                                    style: TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight: isSelected
                                                          ? FontWeight.w600
                                                          : FontWeight.w400,
                                                      color: isSelected
                                                          ? accent
                                                          : (isDark
                                                              ? Colors.white
                                                              : const Color(
                                                                  0xFF0F172A)),
                                                    ),
                                                    child: item.child,
                                                  ),
                                                ),
                                                if (isSelected)
                                                  Icon(
                                                    Icons.check_rounded,
                                                    size: 16,
                                                    color: accent,
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
              transitionBuilder: (_, __, ___, child) => child,
            );

            if (picked != null && picked != value) {
              onChanged(picked);
            }
          },
          child: Container(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border, width: 0.8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DefaultTextStyle(
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: fontWeight,
                    color: fg,
                  ),
                  child: selectedItem.child,
                ),
                const SizedBox(width: 2),
                Icon(
                  icon,
                  size: 15,
                  color: fg.withValues(alpha: 0.65),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

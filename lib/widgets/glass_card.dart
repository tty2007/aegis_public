import 'dart:ui';
import 'package:flutter/material.dart';

/// 页面内容卡片（默认采用纯净实色微立体表面；仅当浮层显式开启 enableRealBlur 时启用玻璃材质）
class GlassCard extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final bool showAccentBar;
  final bool enableRealBlur;
  final VoidCallback? onTap;

  const GlassCard({
    super.key,
    required this.child,
    this.radius = 18,
    this.padding = const EdgeInsets.all(16),
    this.showAccentBar = false,
    this.enableRealBlur = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;

    final surfaceColor = enableRealBlur
        ? (dark
            ? const Color(0xFF1E293B).withValues(alpha: 0.76)
            : Colors.white.withValues(alpha: 0.82))
        : (dark ? const Color(0xFF1A2538) : Colors.white);

    final borderColor = dark
        ? (enableRealBlur
            ? const Color(0xFF38BDF8).withValues(alpha: 0.28)
            : Colors.white.withValues(alpha: 0.10))
        : (enableRealBlur
            ? Colors.white.withValues(alpha: 0.92)
            : const Color(0xFF0284C7).withValues(alpha: 0.10));

    Widget cardBody = Container(
      decoration: BoxDecoration(
        color: dark ? null : surfaceColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor, width: 0.9),
        gradient: dark
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.lerp(
                    surfaceColor,
                    Colors.white,
                    enableRealBlur ? 0.06 : 0.045,
                  )!,
                  surfaceColor,
                ],
                stops: const [0.0, 0.42],
              )
            : null,
        boxShadow: [
          BoxShadow(
            color: dark
                ? Colors.black.withValues(alpha: 0.24)
                : const Color(0xFF0F294A).withValues(alpha: 0.04),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          children: [
            // 深色模式下极淡的顶部边缘高光线，提升层次与通透感
            if (dark)
              Positioned(
                top: 0,
                left: radius,
                right: radius,
                child: IgnorePointer(
                  child: Container(
                    height: 0.7,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.transparent,
                          Colors.white.withValues(alpha: 0.16),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: padding,
              child: Row(
                children: [
                  if (showAccentBar)
                    Container(
                      width: 3.5,
                      height: 22,
                      margin: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        color: dark
                            ? const Color(0xFF38BDF8)
                            : const Color(0xFF0284C7),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  Expanded(child: child),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (enableRealBlur) {
      cardBody = ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: cardBody,
        ),
      );
    }

    if (onTap != null) {
      return GestureDetector(onTap: onTap, child: cardBody);
    }
    return cardBody;
  }
}

class SciFiButton extends StatelessWidget {
  final String text;
  final IconData? icon;
  final bool isPrimary;
  final VoidCallback onPressed;

  const SciFiButton({
    super.key,
    required this.text,
    this.icon,
    this.isPrimary = false,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(12),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            gradient: isPrimary
                ? const LinearGradient(colors: [Color(0xFF1860C6), Color(0xFF0E9BE1)])
                : null,
            color: isPrimary
                ? null
                : (dark ? Colors.white.withValues(alpha: 0.055) : Colors.white),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isPrimary
                  ? const Color(0xFF7DD3FC).withValues(alpha: 0.42)
                  : (dark
                      ? const Color(0xFF38BDF8).withValues(alpha: 0.28)
                      : const Color(0xFF0284C7).withValues(alpha: 0.26)),
              width: 0.9,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 16,
                  color: isPrimary ? Colors.white : (dark ? const Color(0xFF7DD3FC) : const Color(0xFF0284C7)),
                ),
                const SizedBox(width: 6),
              ],
              Text(
                text,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isPrimary ? Colors.white : (dark ? const Color(0xFFF0F9FF) : const Color(0xFF0F294A)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
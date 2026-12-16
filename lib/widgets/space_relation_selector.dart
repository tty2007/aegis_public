import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/space_relation_theme.dart';
import '../services/auth_space_service.dart';
import 'fluent_motion.dart';
import 'golden_toast.dart';

class SpaceRelationSelector extends StatefulWidget {
  const SpaceRelationSelector({super.key});

  @override
  State<SpaceRelationSelector> createState() => _SpaceRelationSelectorState();
}

class _SpaceRelationSelectorState extends State<SpaceRelationSelector>
    with TickerProviderStateMixin {
  AnimationController? _shimmerCtrl;
  AnimationController? _rippleCtrl;
  String? _lastAnimatedType;

  AnimationController get _safeShimmerCtrl {
    return _shimmerCtrl ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
    );
  }

  AnimationController get _safeRippleCtrl {
    return _rippleCtrl ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
    );
  }

  @override
  void initState() {
    super.initState();
    _safeShimmerCtrl;
    _safeRippleCtrl;
  }

  @override
  void dispose() {
    _shimmerCtrl?.dispose();
    _rippleCtrl?.dispose();
    super.dispose();
  }

  void _triggerSelectEffect(String type) {
    if (_lastAnimatedType == type) return;
    _lastAnimatedType = type;
    _safeShimmerCtrl.forward(from: 0.0);
    _safeRippleCtrl.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shimmerCtrl = _safeShimmerCtrl;
    final rippleCtrl = _safeRippleCtrl;

    return ListenableBuilder(
      listenable: AuthSpaceService.instance,
      builder: (context, _) {
        final auth = AuthSpaceService.instance;
        final presets = SpaceRelationTheme.presets;
        final activeIndex = presets
            .indexWhere((e) => e.type == auth.relationType)
            .clamp(0, presets.length - 1);
        final activeItem = presets[activeIndex];
        final activePrimary = activeItem.resolvePrimary(isDark);
        final activeSecondary = activeItem.resolveSecondary(isDark);

        // 首次构建记录当前类型，后续切换自动播放扫光与波纹
        _lastAnimatedType ??= activeItem.type;
        if (_lastAnimatedType != activeItem.type) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _triggerSelectEffect(activeItem.type);
          });
        }

        final row = activeIndex ~/ 2;
        final col = activeIndex % 2;

        const double itemHeight = 42.0;
        const double gap = 8.0;
        const double totalHeight = itemHeight * 2 + gap;

        final unselectedBg = isDark
            ? Colors.white.withValues(alpha: 0.035)
            : Colors.black.withValues(alpha: 0.025);
        final unselectedBorder = isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.06);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "空间关系",
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final cellWidth = (constraints.maxWidth - gap) / 2;
                final targetLeft = col * (cellWidth + gap);
                final targetTop = row * (itemHeight + gap);

                return SizedBox(
                  height: totalHeight,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // 1. 底层静态 2x2 槽位底框（固定尺寸，零重排抖动）
                      for (int r = 0; r < 2; r++)
                        for (int c = 0; c < 2; c++)
                          Positioned(
                            left: c * (cellWidth + gap),
                            top: r * (itemHeight + gap),
                            width: cellWidth,
                            height: itemHeight,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(11),
                                color: unselectedBg,
                                border: Border.all(
                                  color: unselectedBorder,
                                  width: 1.2,
                                ),
                              ),
                            ),
                          ),

                      // 2. 跨格滑动渐变高亮胶囊（弹簧阻尼滑行 + 扫光高光 + 扩散波纹）
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 340),
                        curve: Curves.easeOutBack,
                        left: targetLeft,
                        top: targetTop,
                        width: cellWidth,
                        height: itemHeight,
                        child: IgnorePointer(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(11),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                // 双色渐变底纹与发光描边
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 260),
                                  curve: Curves.easeOutCubic,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(11),
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        activePrimary.withValues(
                                            alpha: isDark ? 0.28 : 0.15),
                                        activeSecondary.withValues(
                                            alpha: isDark ? 0.14 : 0.07),
                                      ],
                                    ),
                                    border: Border.all(
                                      color: activePrimary.withValues(
                                          alpha: isDark ? 0.85 : 0.75),
                                      width: 1.5,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: activePrimary.withValues(
                                            alpha: isDark ? 0.24 : 0.14),
                                        blurRadius: 10,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                ),

                                // 中心扩散脉冲光环
                                AnimatedBuilder(
                                  animation: rippleCtrl,
                                  builder: (context, _) {
                                    final t = Curves.easeOutCubic
                                        .transform(rippleCtrl.value);
                                    if (t <= 0 || t >= 1) {
                                      return const SizedBox.shrink();
                                    }
                                    return Opacity(
                                      opacity: (1.0 - t) * 0.35,
                                      child: Transform.scale(
                                        scale: 0.4 + t * 1.1,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            gradient: RadialGradient(
                                              colors: [
                                                activePrimary.withValues(
                                                    alpha: 0.5),
                                                activePrimary.withValues(
                                                    alpha: 0.0),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),

                                // 斜向镜面扫光流光
                                AnimatedBuilder(
                                  animation: shimmerCtrl,
                                  builder: (context, _) {
                                    final t = Curves.easeInOutCubic
                                        .transform(shimmerCtrl.value);
                                    if (t <= 0 || t >= 1) {
                                      return const SizedBox.shrink();
                                    }
                                    final dx = -1.4 + t * 2.8;
                                    return FractionalTranslation(
                                      translation: Offset(dx, 0),
                                      child: Transform.rotate(
                                        angle: 0.35,
                                        child: Container(
                                          width: cellWidth * 0.45,
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: [
                                                Colors.white
                                                    .withValues(alpha: 0.0),
                                                Colors.white.withValues(
                                                    alpha: isDark ? 0.16 : 0.42),
                                                Colors.white
                                                    .withValues(alpha: 0.0),
                                              ],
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
                        ),
                      ),

                      // 3. 顶层交互文字与景深缩放
                      for (int i = 0; i < presets.length; i++)
                        Positioned(
                          left: (i % 2) * (cellWidth + gap),
                          top: (i ~/ 2) * (itemHeight + gap),
                          width: cellWidth,
                          height: itemHeight,
                          child: _buildTextCell(
                            context: context,
                            auth: auth,
                            item: presets[i],
                            selected: i == activeIndex,
                            isDark: isDark,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildTextCell({
    required BuildContext context,
    required AuthSpaceService auth,
    required SpaceRelationTheme item,
    required bool selected,
    required bool isDark,
  }) {
    final primary = item.resolvePrimary(isDark);
    final unselectedTextColor =
    isDark ? Colors.grey.shade400 : Colors.grey.shade700;

    return SpringPressWrapper(
      pressedScale: 0.94,
      onTap: () async {
        if (selected) return;
        HapticFeedback.selectionClick();
        _triggerSelectEffect(item.type);
        try {
          await auth.updateSpaceRelationType(item.type);
        } catch (e) {
          if (context.mounted) {
            showGoldenToast(
              context,
              "切换失败",
              e.toString().replaceFirst("Exception: ", ""),
            );
          }
        }
      },
      child: Container(
        color: Colors.transparent,
        alignment: Alignment.center,
        child: AnimatedScale(
          scale: selected ? 1.05 : 0.98,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutBack,
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              letterSpacing: selected ? 0.4 : 0.0,
              color: selected ? primary : unselectedTextColor,
            ),
            child: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }
}
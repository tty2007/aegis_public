import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

OverlayEntry? _activeGoldenToast;
Timer? _activeToastTimer;

/// 消息方向类型：用于区分「我发出的」「我收到的」以及「系统常规提示」
enum ToastDirection {
  neutral,  // 默认系统提示（保持原有流光琥珀金 / 错误珊瑚红）
  sent,     // 我发出的（天青蓝主题 + 右上发送图标）
  received, // 我收到的（暖阳琥珀金主题 + 左下接收图标）
}

/// 高辨识度顶部流光消息提示横幅（支持方向双色区分、弹簧滑入、流光扫过、倒计时进度条与上滑关闭）
void showGoldenToast(
    BuildContext context,
    String title,
    String subtitle, {
      Duration duration = const Duration(milliseconds: 3600),
      ToastDirection direction = ToastDirection.neutral,
    }) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  _activeToastTimer?.cancel();
  _activeGoldenToast?.remove();
  _activeGoldenToast = null;

  HapticFeedback.lightImpact();

  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _GoldenToastBanner(
      title: title,
      subtitle: subtitle,
      duration: duration,
      direction: direction,
      onDismissed: () {
        if (_activeGoldenToast == entry) {
          entry.remove();
          _activeGoldenToast = null;
        }
      },
    ),
  );

  _activeGoldenToast = entry;
  overlay.insert(entry);
}

class _GoldenToastBanner extends StatefulWidget {
  final String title;
  final String subtitle;
  final Duration duration;
  final ToastDirection direction;
  final VoidCallback onDismissed;

  const _GoldenToastBanner({
    required this.title,
    required this.subtitle,
    required this.duration,
    required this.direction,
    required this.onDismissed,
  });

  @override
  State<_GoldenToastBanner> createState() => _GoldenToastBannerState();
}

class _GoldenToastBannerState extends State<_GoldenToastBanner>
    with TickerProviderStateMixin {
  late final AnimationController _enterCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    reverseDuration: const Duration(milliseconds: 240),
  );

  late final AnimationController _progressCtrl = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  late final AnimationController _shimmerCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  bool _isClosing = false;

  @override
  void initState() {
    super.initState();
    _enterCtrl.forward();
    _shimmerCtrl.forward();
    _progressCtrl.forward().whenComplete(() {
      if (mounted && !_isClosing) {
        _dismiss();
      }
    });
  }

  Future<void> _dismiss() async {
    if (_isClosing) return;
    _isClosing = true;
    await _enterCtrl.reverse();
    if (mounted) {
      widget.onDismissed();
    }
  }

  @override
  void dispose() {
    _enterCtrl.dispose();
    _progressCtrl.dispose();
    _shimmerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topPadding = MediaQuery.paddingOf(context).top;
    final screenWidth = MediaQuery.sizeOf(context).width;

    // 1. 失败/异常类提示优先级最高，统一醒目珊瑚红
    final isError = widget.title.contains("失败") ||
        widget.title.contains("异常") ||
        widget.title.contains("缺少");

    late final Color primaryAccent;
    late final Color secondaryAccent;
    late final Color bgColor;
    late final IconData leadingIcon;

    if (isError) {
      primaryAccent = const Color(0xFFEF4444);
      secondaryAccent = const Color(0xFFFB7185);
      bgColor = isDark ? const Color(0xFF2A161D) : const Color(0xFFFFF5F5);
      leadingIcon = Icons.priority_high_rounded;
    } else {
      switch (widget.direction) {
        case ToastDirection.sent:
        // 我发出的：清澈天青蓝
          primaryAccent = const Color(0xFF0284C7);
          secondaryAccent = const Color(0xFF38BDF8);
          bgColor = isDark ? const Color(0xFF0F2537) : const Color(0xFFF0F9FF);
          leadingIcon = Icons.north_east_rounded;
          break;

        case ToastDirection.received:
        // 我收到的：暖阳琥珀金
          primaryAccent = const Color(0xFFD97706);
          secondaryAccent = const Color(0xFFFBBF24);
          bgColor = isDark ? const Color(0xFF291F12) : const Color(0xFFFFFBEB);
          leadingIcon = Icons.south_west_rounded;
          break;

        case ToastDirection.neutral:
        // 系统常规提示：保持原有风格
          primaryAccent = const Color(0xFFF59E0B);
          secondaryAccent = const Color(0xFFFBBF24);
          bgColor = isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFFFF);
          leadingIcon = Icons.notifications_active_rounded;
          break;
      }
    }

    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final subColor = isDark
        ? Colors.white.withValues(alpha: 0.78)
        : const Color(0xFF334155);

    final slideAnim = Tween<Offset>(
      begin: const Offset(0, -1.25),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _enterCtrl,
      curve: Curves.easeOutBack,
      reverseCurve: Curves.easeInCubic,
    ));

    final scaleAnim = Tween<double>(begin: 0.92, end: 1.0).animate(
      CurvedAnimation(parent: _enterCtrl, curve: Curves.easeOutBack),
    );

    return Positioned(
      top: topPadding + 10,
      left: 16,
      right: 16,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: screenWidth >= 600 ? 460 : double.infinity,
            ),
            child: SlideTransition(
              position: slideAnim,
              child: ScaleTransition(
                scale: scaleAnim,
                child: GestureDetector(
                  onTap: _dismiss,
                  onVerticalDragUpdate: (details) {
                    if (details.delta.dy < -4) {
                      _dismiss();
                    }
                  },
                  child: Material(
                    color: Colors.transparent,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Stack(
                        children: [
                          // 主卡片容器
                          Container(
                            decoration: BoxDecoration(
                              color: bgColor,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: primaryAccent.withValues(alpha: 0.78),
                                width: 1.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: primaryAccent.withValues(
                                    alpha: isDark ? 0.30 : 0.24,
                                  ),
                                  blurRadius: 22,
                                  spreadRadius: 1,
                                  offset: const Offset(0, 6),
                                ),
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: isDark ? 0.45 : 0.12,
                                  ),
                                  blurRadius: 14,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                      14, 12, 14, 11),
                                  child: Row(
                                    children: [
                                      // 左侧发光图标徽章
                                      Container(
                                        width: 36,
                                        height: 36,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          gradient: LinearGradient(
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                            colors: [
                                              primaryAccent,
                                              secondaryAccent,
                                            ],
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: primaryAccent.withValues(
                                                  alpha: 0.42),
                                              blurRadius: 8,
                                              offset: const Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: Icon(
                                          leadingIcon,
                                          color: Colors.white,
                                          size: 20,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      // 中间双行高对比文案
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              widget.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w800,
                                                color: titleColor,
                                                letterSpacing: 0.2,
                                              ),
                                            ),
                                            if (widget.subtitle.isNotEmpty) ...[
                                              const SizedBox(height: 2.5),
                                              Text(
                                                widget.subtitle,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  height: 1.3,
                                                  fontWeight: FontWeight.w500,
                                                  color: subColor,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                        color: subColor.withValues(alpha: 0.55),
                                      ),
                                    ],
                                  ),
                                ),
                                // 底部倒计时细进度条
                                AnimatedBuilder(
                                  animation: _progressCtrl,
                                  builder: (context, _) {
                                    final remain = (1.0 - _progressCtrl.value)
                                        .clamp(0.0, 1.0);
                                    return Align(
                                      alignment: Alignment.centerLeft,
                                      child: FractionallySizedBox(
                                        widthFactor: remain,
                                        child: Container(
                                          height: 3.0,
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: [
                                                primaryAccent,
                                                secondaryAccent,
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

                          // 入场瞬间扫过卡片表面的流光高光层
                          Positioned.fill(
                            child: IgnorePointer(
                              child: AnimatedBuilder(
                                animation: _shimmerCtrl,
                                builder: (context, _) {
                                  if (_shimmerCtrl.isCompleted) {
                                    return const SizedBox.shrink();
                                  }
                                  final sweep =
                                      -1.2 + _shimmerCtrl.value * 2.4;
                                  return DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment(sweep - 0.5, -0.3),
                                        end: Alignment(sweep + 0.5, 0.3),
                                        colors: [
                                          Colors.transparent,
                                          secondaryAccent.withValues(
                                            alpha: isDark ? 0.16 : 0.22,
                                          ),
                                          Colors.transparent,
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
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
import 'dart:async';
import 'dart:ui';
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
    duration: const Duration(milliseconds: 300),
    reverseDuration: const Duration(milliseconds: 210),
  );

  late final AnimationController _progressCtrl = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  bool _isClosing = false;

  @override
  void initState() {
    super.initState();
    _enterCtrl.forward();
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topPadding = MediaQuery.paddingOf(context).top;
    final screenWidth = MediaQuery.sizeOf(context).width;

    // 失败/异常类提示统一使用柔和珊瑚红
    final isError = widget.title.contains("失败") ||
        widget.title.contains("异常") ||
        widget.title.contains("缺少");

    late final Color accentColor;
    late final IconData leadingIcon;

    if (isError) {
      accentColor = isDark ? const Color(0xFFFB7185) : const Color(0xFFE11D48);
      leadingIcon = Icons.error_outline_rounded;
    } else {
      switch (widget.direction) {
        case ToastDirection.sent:
          accentColor =
              isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
          leadingIcon = Icons.north_east_rounded;
          break;
        case ToastDirection.received:
          accentColor =
              isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
          leadingIcon = Icons.south_west_rounded;
          break;
        case ToastDirection.neutral:
          accentColor =
              isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
          leadingIcon = Icons.check_rounded;
          break;
      }
    }

    final surfaceColor = isDark
        ? const Color(0xFF141E30).withValues(alpha: 0.86)
        : Colors.white.withValues(alpha: 0.90);
    final hairlineColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.06);
    final titleColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final subColor = isDark
        ? Colors.white.withValues(alpha: 0.68)
        : const Color(0xFF475569);

    final curvedAnim = CurvedAnimation(
      parent: _enterCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    final slideAnim = Tween<Offset>(
      begin: const Offset(0, -0.45),
      end: Offset.zero,
    ).animate(curvedAnim);

    final scaleAnim = Tween<double>(begin: 0.96, end: 1.0).animate(curvedAnim);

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
              maxWidth: screenWidth >= 600 ? 400 : 380,
            ),
            child: FadeTransition(
              opacity: curvedAnim,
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
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.34 : 0.09,
                              ),
                              blurRadius: 24,
                              offset: const Offset(0, 8),
                            ),
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.18 : 0.04,
                              ),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                            child: Container(
                              decoration: BoxDecoration(
                                color: surfaceColor,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: hairlineColor,
                                  width: 0.85,
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      14,
                                      11,
                                      12,
                                      10,
                                    ),
                                    child: Row(
                                      children: [
                                        // 柔和半透明图标徽章
                                        Container(
                                          width: 32,
                                          height: 32,
                                          decoration: BoxDecoration(
                                            color: accentColor.withValues(
                                              alpha: isDark ? 0.16 : 0.11,
                                            ),
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            leadingIcon,
                                            color: accentColor,
                                            size: 17,
                                          ),
                                        ),
                                        const SizedBox(width: 11),
                                        // 精简高对比文案（铺满中间区域，左右均衡）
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
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: titleColor,
                                                  letterSpacing: 0.1,
                                                ),
                                              ),
                                              if (widget.subtitle.isNotEmpty) ...[
                                                const SizedBox(height: 1.5),
                                                Text(
                                                  widget.subtitle,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    height: 1.32,
                                                    fontWeight: FontWeight.w400,
                                                    color: subColor,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Icon(
                                          Icons.close_rounded,
                                          size: 16,
                                          color:
                                              subColor.withValues(alpha: 0.48),
                                        ),
                                      ],
                                    ),
                                  ),
                                  // 极细倒计时进度线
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
                                            height: 1.8,
                                            color: accentColor.withValues(
                                              alpha: isDark ? 0.55 : 0.45,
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
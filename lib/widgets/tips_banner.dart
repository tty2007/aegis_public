import 'dart:async';
import 'package:flutter/material.dart';
import '../core/app_settings.dart';
import '../services/weather_service.dart';

class TipsBanner extends StatefulWidget {
  final AppSettings? settings;
  final VoidCallback? onTap;

  const TipsBanner({super.key, this.settings, this.onTap});

  @override
  State<TipsBanner> createState() => _TipsBannerState();
}

class _TipsBannerState extends State<TipsBanner>
    with SingleTickerProviderStateMixin {
  final ScrollController _scrollCtrl = ScrollController();
  late final AnimationController _expandCtrl;
  late final Animation<double> _expandAnim;
  Timer? _timer;
  int _currentIndex = 0;
  int _runToken = 0;
  double _textOpacity = 1.0;
  String _lastText = "";

  static const TextStyle _tipTextStyle = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
  );

  /// 合并纪念日 + 搭档贴士 + 本人自定义贴士（只读合并、自动解析天数并去重）
  List<String> _getUserTips() {
    final s = widget.settings;
    if (s == null) return const [];
    final list = <String>[];

    void addUnique(String raw) {
      final clean = AppSettings.resolveTipText(raw).trim();
      if (clean.isNotEmpty && !list.contains(clean)) {
        list.add(clean);
      }
    }

    if (s.enableMilestone && s.milestoneDate != null) {
      addUnique("${s.milestoneTitle} · 第 ${s.milestoneDays} 天");
    }
    // 搭档遇到恶劣/极端天气（雷暴/雨/雪/大风/雾霾/太冷/太热）时自动柔和提示
    final careTip = WeatherService.instance.partnerWeather?.partnerCareTip;
    if (careTip != null) {
      addUnique(careTip);
    }
    // 未来几小时降雨概率较高时提醒带伞（Open-Meteo 免费数据，0 和风额度）
    final rainTip = WeatherService.instance.upcomingRainTip;
    if (rainTip != null) {
      addUnique(rainTip);
    }
    for (final tip in s.partnerTips) {
      addUnique(tip);
    }
    for (final tip in s.customTips) {
      addUnique(tip);
    }
    return list;
  }

  bool get _hasTempTip {
    final temp = widget.settings?.unreadPartnerTip;
    return temp != null && temp.trim().isNotEmpty;
  }

  bool get _shouldShow {
    final s = widget.settings;
    if (s == null) return false;
    if (_hasTempTip) return true;
    return s.showTipsBanner && _getUserTips().isNotEmpty;
  }

  @override
  void initState() {
    super.initState();
    _expandCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      value: _shouldShow ? 1.0 : 0.0,
    );
    _expandAnim = CurvedAnimation(
      parent: _expandCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    widget.settings?.addListener(_onSettingsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _startCycle());
  }

  @override
  void didUpdateWidget(covariant TipsBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      oldWidget.settings?.removeListener(_onSettingsChanged);
      widget.settings?.addListener(_onSettingsChanged);
      _syncVisibility();
    }
  }

  void _syncVisibility() {
    if (_shouldShow) {
      if (_expandCtrl.value < 1.0) {
        _expandCtrl.forward();
      }
    } else {
      if (_expandCtrl.value > 0.0) {
        _expandCtrl.reverse();
      }
    }
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    _syncVisibility();
    setState(() {
      final tips = _getUserTips();
      if (tips.isNotEmpty) {
        _currentIndex = _currentIndex % tips.length;
      } else {
        _currentIndex = 0;
        _lastText = "";
      }
    });
    if (_shouldShow) {
      _startCycle();
    } else {
      _runToken++;
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    widget.settings?.removeListener(_onSettingsChanged);
    _runToken++;
    _timer?.cancel();
    _expandCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _nextTip() async {
    if (!mounted) return;
    final tips = _getUserTips();
    if (tips.isEmpty) return;

    setState(() => _textOpacity = 0.0);
    await Future.delayed(const Duration(milliseconds: 140));
    if (!mounted) return;

    setState(() {
      _currentIndex = (_currentIndex + 1) % tips.length;
      _textOpacity = 1.0;
    });
    _startCycle();
  }

  Future<void> _startCycle() async {
    _timer?.cancel();
    final token = ++_runToken;

    if (!_shouldShow) return;

    final isTemp = _hasTempTip;
    final tips = _getUserTips();
    if (tips.isEmpty && !isTemp) return;

    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }

    await Future.delayed(const Duration(milliseconds: 480));
    if (!mounted || token != _runToken) return;

    double maxScroll = 0.0;
    if (_scrollCtrl.hasClients && _scrollCtrl.positions.length == 1) {
      maxScroll = _scrollCtrl.position.maxScrollExtent;
    }

    if (maxScroll > 2.0) {
      await Future.delayed(const Duration(milliseconds: 900));
      if (!mounted || token != _runToken) return;

      final durationMs = ((maxScroll / 38.0) * 1000).clamp(1600, 10000).toInt();
      try {
        if (_scrollCtrl.hasClients && _scrollCtrl.positions.length == 1) {
          await _scrollCtrl.animateTo(
            maxScroll,
            duration: Duration(milliseconds: durationMs),
            curve: Curves.linear,
          );
        }
      } catch (_) {}

      if (!mounted || token != _runToken) return;
      if (isTemp) {
        _timer = Timer(const Duration(milliseconds: 1400), _startCycle);
      } else {
        _timer = Timer(const Duration(milliseconds: 1200), _nextTip);
      }
    } else if (!isTemp && tips.length > 1) {
      _timer = Timer(const Duration(milliseconds: 4000), _nextTip);
    }
  }

  double _measureTextWidth(BuildContext context, String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: _tipTextStyle),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    return painter.width;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final isTemp = _hasTempTip;

    if (isTemp) {
      _lastText = AppSettings.resolveTipText(s!.unreadPartnerTip!).trim();
    } else {
      final tips = _getUserTips();
      if (tips.isNotEmpty) {
        _lastText = tips[_currentIndex % tips.length];
      } else {
        _lastText = "";
      }
    }

    final text = _lastText;
    final isVisible = _shouldShow && text.isNotEmpty;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnimatedBuilder(
      animation: _expandAnim,
      builder: (context, _) {
        final t = _expandAnim.value.clamp(0.0, 1.0);
        if (!isVisible && t <= 0.001) {
          return const SizedBox.shrink();
        }

        return ClipRect(
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: t,
            child: Opacity(
              opacity: t,
              child: Transform.scale(
                scale: 0.92 + 0.08 * t,
                alignment: Alignment.centerLeft,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final rawMax = constraints.maxWidth;
                    if (rawMax.isNaN || (rawMax.isFinite && rawMax < 64.0)) {
                      return const SizedBox.shrink();
                    }

                    final rawTextWidth = _measureTextWidth(context, text);
                    final desiredBoxWidth = rawTextWidth + 48.0;
                    final safeMax = rawMax.isFinite
                        ? (rawMax < 64.0 ? 64.0 : rawMax)
                        : (desiredBoxWidth < 64.0 ? 64.0 : desiredBoxWidth);
                    final targetWidth = desiredBoxWidth.clamp(64.0, safeMax);

                    return GestureDetector(
                      onTap: isVisible
                          ? () {
                        if (isTemp) {
                          s?.dismissUnreadPartnerTip();
                        } else {
                          _nextTip();
                        }
                        widget.onTap?.call();
                      }
                          : null,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 450),
                        curve: Curves.easeInOutCubic,
                        width: targetWidth,
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          gradient: LinearGradient(
                            colors: isDark
                                ? [
                              const Color(0xFF1E293B)
                                  .withValues(alpha: 0.88),
                              const Color(0xFF2D1E38)
                                  .withValues(alpha: 0.88),
                            ]
                                : [
                              Colors.white.withValues(alpha: 0.92),
                              const Color(0xFFF0F7FF)
                                  .withValues(alpha: 0.92),
                            ],
                          ),
                          border: Border.all(
                            color: isTemp
                                ? const Color(0xFFF43F5E)
                                .withValues(alpha: 0.55)
                                : const Color(0xFF38BDF8)
                                .withValues(alpha: 0.45),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isTemp
                                  ? Icons.mark_chat_unread_rounded
                                  : Icons.auto_awesome,
                              size: 14,
                              color: isTemp
                                  ? const Color(0xFFF43F5E)
                                  : const Color(0xFFFBBF24),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: AnimatedOpacity(
                                opacity: _textOpacity,
                                duration: const Duration(milliseconds: 220),
                                child: ClipRect(
                                  child: SingleChildScrollView(
                                    controller: _scrollCtrl,
                                    scrollDirection: Axis.horizontal,
                                    physics:
                                    const NeverScrollableScrollPhysics(),
                                    child: Text(
                                      text,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: _tipTextStyle.copyWith(
                                        color: isDark
                                            ? const Color(0xFFE0F2FE)
                                            : const Color(0xFF1E3A5F),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
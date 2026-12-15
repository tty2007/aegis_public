import 'dart:async';
import 'package:flutter/material.dart';
import '../core/app_settings.dart';
import '../core/constants.dart';

class TipsBanner extends StatefulWidget {
  final AppSettings? settings;
  final VoidCallback? onTap;

  const TipsBanner({super.key, this.settings, this.onTap});

  @override
  State<TipsBanner> createState() => _TipsBannerState();
}

class _TipsBannerState extends State<TipsBanner> {
  final ScrollController _scrollCtrl = ScrollController();
  Timer? _timer;
  int _currentIndex = 0;
  int _runToken = 0;
  double _textOpacity = 1.0;

  static const TextStyle _tipTextStyle = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
  );

  @override
  void initState() {
    super.initState();
    widget.settings?.addListener(_onSettingsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _startCycle());
  }

  @override
  void didUpdateWidget(covariant TipsBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      oldWidget.settings?.removeListener(_onSettingsChanged);
      widget.settings?.addListener(_onSettingsChanged);
    }
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    setState(() {
      final tips = AppConstants.getTipsList(widget.settings);
      if (tips.isNotEmpty) {
        _currentIndex = _currentIndex % tips.length;
      } else {
        _currentIndex = 0;
      }
    });
    _startCycle();
  }

  @override
  void dispose() {
    widget.settings?.removeListener(_onSettingsChanged);
    _runToken++;
    _timer?.cancel();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _nextTip() async {
    if (!mounted) return;
    final tips = AppConstants.getTipsList(widget.settings);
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

    final tips = AppConstants.getTipsList(widget.settings);
    if (tips.isEmpty) return;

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
      _timer = Timer(const Duration(milliseconds: 1200), _nextTip);
    } else {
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
    if (widget.settings != null && !widget.settings!.showTipsBanner) {
      return const SizedBox.shrink();
    }

    final tips = AppConstants.getTipsList(widget.settings);
    if (tips.isEmpty) return const SizedBox.shrink();

    final text = tips[_currentIndex % tips.length];
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return LayoutBuilder(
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
          onTap: () {
            _nextTip();
            widget.onTap?.call();
          },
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
                  const Color(0xFF1E293B).withValues(alpha: 0.88),
                  const Color(0xFF2D1E38).withValues(alpha: 0.88),
                ]
                    : [
                  Colors.white.withValues(alpha: 0.92),
                  const Color(0xFFF0F7FF).withValues(alpha: 0.92),
                ],
              ),
              border: Border.all(
                color: const Color(0xFF38BDF8).withValues(alpha: 0.45),
                width: 1,
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.auto_awesome,
                    size: 14, color: Color(0xFFFBBF24)),
                const SizedBox(width: 6),
                Expanded(
                  child: AnimatedOpacity(
                    opacity: _textOpacity,
                    duration: const Duration(milliseconds: 220),
                    child: ClipRect(
                      child: SingleChildScrollView(
                        controller: _scrollCtrl,
                        scrollDirection: Axis.horizontal,
                        physics: const NeverScrollableScrollPhysics(),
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
    );
  }
}
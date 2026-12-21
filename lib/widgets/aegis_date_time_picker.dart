import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum AegisPickerMode {
  dateAndTime,
  dateOnly,
  timeOnly,
}

/// 选择器返回结果：区分「取消」、「清除」和「确定选中」
class AegisPickerResult<T> {
  final T? value;
  final bool cleared;

  const AegisPickerResult.value(this.value) : cleared = false;
  const AegisPickerResult.clear()
      : value = null,
        cleared = true;
}

/// 便捷入口：日期 + 时间（用于待办 DDL 等）
Future<AegisPickerResult<DateTime>?> showAegisDateTimePicker(
    BuildContext context, {
      String title = "选择截止时间",
      DateTime? initialDateTime,
      int minYear = 2000,
      int maxYear = 2040,
      bool allowClear = false,
    }) async {
  final now = DateTime.now();
  final init = initialDateTime ??
      DateTime(now.year, now.month, now.day, (now.hour + 2).clamp(0, 23), 0);

  return _showAegisPickerModal<DateTime>(
    context,
    title: title,
    mode: AegisPickerMode.dateAndTime,
    initialDateTime: init,
    minYear: minYear,
    maxYear: maxYear,
    allowClear: allowClear,
  );
}

/// 便捷入口：仅日期（用于纪念日、日程起止日期、重复截止日期）
Future<DateTime?> showAegisDatePicker(
    BuildContext context, {
      String title = "选择日期",
      DateTime? initialDate,
      int minYear = 1990,
      int maxYear = 2045,
    }) async {
  final now = DateTime.now();
  final init = initialDate ?? DateTime(now.year, now.month, now.day);

  final res = await _showAegisPickerModal<DateTime>(
    context,
    title: title,
    mode: AegisPickerMode.dateOnly,
    initialDateTime: init,
    minYear: minYear,
    maxYear: maxYear,
  );
  return res?.value;
}

/// 便捷入口：仅时间（用于免打扰时段、日程起止时间）
Future<TimeOfDay?> showAegisTimePicker(
    BuildContext context, {
      String title = "选择时间",
      TimeOfDay? initialTime,
    }) async {
  final now = DateTime.now();
  final t = initialTime ?? const TimeOfDay(hour: 9, minute: 0);
  final init = DateTime(now.year, now.month, now.day, t.hour, t.minute);

  final res = await _showAegisPickerModal<DateTime>(
    context,
    title: title,
    mode: AegisPickerMode.timeOnly,
    initialDateTime: init,
  );
  if (res == null || res.value == null) return null;
  return TimeOfDay(hour: res.value!.hour, minute: res.value!.minute);
}

Future<AegisPickerResult<T>?> _showAegisPickerModal<T>(
    BuildContext context, {
      required String title,
      required AegisPickerMode mode,
      required DateTime initialDateTime,
      int minYear = 1990,
      int maxYear = 2045,
      bool allowClear = false,
    }) {
  HapticFeedback.selectionClick();
  return showGeneralDialog<AegisPickerResult<T>>(
    context: context,
    barrierDismissible: true,
    barrierLabel: "关闭",
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 320),
    pageBuilder: (ctx, anim, secondAnim) => const SizedBox.shrink(),
    transitionBuilder: (ctx, anim, secondAnim, _) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      final blurSigma = curved.value * 8.0;
      final isDark = Theme.of(ctx).brightness == Brightness.dark;

      return Stack(
        alignment: Alignment.bottomCenter,
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(ctx).pop(),
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: blurSigma,
                  sigmaY: blurSigma,
                ),
                child: ColoredBox(
                  color: Colors.black.withValues(
                    alpha: (isDark ? 0.45 : 0.28) * curved.value,
                  ),
                ),
              ),
            ),
          ),
          SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.22),
              end: Offset.zero,
            ).animate(curved),
            child: FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
                alignment: Alignment.bottomCenter,
                child: _AegisDateTimePickerSheet(
                  title: title,
                  mode: mode,
                  initialDateTime: initialDateTime,
                  minYear: minYear,
                  maxYear: maxYear,
                  allowClear: allowClear,
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _AegisDateTimePickerSheet extends StatefulWidget {
  final String title;
  final AegisPickerMode mode;
  final DateTime initialDateTime;
  final int minYear;
  final int maxYear;
  final bool allowClear;

  const _AegisDateTimePickerSheet({
    required this.title,
    required this.mode,
    required this.initialDateTime,
    required this.minYear,
    required this.maxYear,
    required this.allowClear,
  });

  @override
  State<_AegisDateTimePickerSheet> createState() =>
      _AegisDateTimePickerSheetState();
}

class _AegisDateTimePickerSheetState extends State<_AegisDateTimePickerSheet> {
  late int _year;
  late int _month;
  late int _day;
  late int _hour;
  late int _minute;

  late final FixedExtentScrollController _yearCtrl;
  late final FixedExtentScrollController _monthCtrl;
  late final FixedExtentScrollController _dayCtrl;
  late final FixedExtentScrollController _hourCtrl;
  late final FixedExtentScrollController _minCtrl;

  @override
  void initState() {
    super.initState();
    final init = widget.initialDateTime;
    _year = init.year.clamp(widget.minYear, widget.maxYear);
    _month = init.month;
    final maxD = _daysInMonth(_year, _month);
    _day = init.day.clamp(1, maxD);
    _hour = init.hour;
    _minute = init.minute;

    _yearCtrl =
        FixedExtentScrollController(initialItem: _year - widget.minYear);
    _monthCtrl = FixedExtentScrollController(initialItem: _month - 1);
    _dayCtrl = FixedExtentScrollController(initialItem: _day - 1);
    _hourCtrl = FixedExtentScrollController(initialItem: _hour);
    _minCtrl = FixedExtentScrollController(initialItem: _minute);
  }

  @override
  void dispose() {
    _yearCtrl.dispose();
    _monthCtrl.dispose();
    _dayCtrl.dispose();
    _hourCtrl.dispose();
    _minCtrl.dispose();
    super.dispose();
  }

  int _daysInMonth(int y, int m) => DateTime(y, m + 1, 0).day;

  DateTime get _currentDateTime =>
      DateTime(_year, _month, _day, _hour, _minute);

  String _formatPreview() {
    final selDay = DateTime(_year, _month, _day);
    const weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"];
    final weekStr = weekdays[(selDay.weekday - 1).clamp(0, 6)];

    final y = _year.toString().padLeft(4, '0');
    final mo = _month.toString().padLeft(2, '0');
    final d = _day.toString().padLeft(2, '0');
    final h = _hour.toString().padLeft(2, '0');
    final mi = _minute.toString().padLeft(2, '0');

    final dateStr = "$y年$mo月$d日 $weekStr";
    final timeStr = "$h:$mi";

    return switch (widget.mode) {
      AegisPickerMode.dateAndTime => "$dateStr · $timeStr",
      AegisPickerMode.dateOnly => dateStr,
      AegisPickerMode.timeOnly => timeStr,
    };
  }

  Widget _buildWheel({
    required FixedExtentScrollController controller,
    required int itemCount,
    required String Function(int index) labelBuilder,
    required ValueChanged<int> onChanged,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: CupertinoPicker.builder(
        scrollController: controller,
        itemExtent: 42,
        diameterRatio: 1.35,
        squeeze: 1.08,
        selectionOverlay: const SizedBox.shrink(),
        onSelectedItemChanged: (i) {
          HapticFeedback.selectionClick();
          onChanged(i);
        },
        childCount: itemCount,
        itemBuilder: (ctx, i) => Center(
          child: Text(
            labelBuilder(i),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    final sheetBg = isDark
        ? const Color(0xFF1E293B).withValues(alpha: 0.90)
        : Colors.white.withValues(alpha: 0.88);
    final maskSolid = isDark
        ? const Color(0xFF1E293B).withValues(alpha: 0.92)
        : Colors.white.withValues(alpha: 0.90);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.white.withValues(alpha: 0.65);

    final daysCount = _daysInMonth(_year, _month);
    final previewText = _formatPreview();

    return Material(
      color: Colors.transparent,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: Container(
            decoration: BoxDecoration(
              color: sheetBg,
              borderRadius:
              const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border(
                top: BorderSide(color: borderColor, width: 1.1),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.12),
                  blurRadius: 28,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 顶部抓手
                  Container(
                    margin: const EdgeInsets.only(top: 10, bottom: 10),
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: (isDark ? Colors.white : Colors.black)
                          .withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),

                  // 标题栏 + 动态结果胶囊 + 可选清除按钮
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.title,
                                style: const TextStyle(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 3),
                                decoration: BoxDecoration(
                                  color: accent.withValues(
                                      alpha: isDark ? 0.16 : 0.10),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  previewText,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: accent,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.allowClear)
                          _BounceTap(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              Navigator.of(context)
                                  .pop(const AegisPickerResult<DateTime>.clear());
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.redAccent.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: const Text(
                                "清除",
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.redAccent,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 滚轮区（带中心高亮带 + 上下渐变隐退遮罩）
                  SizedBox(
                    height: 196,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(
                          height: 42,
                          margin: const EdgeInsets.symmetric(horizontal: 18),
                          decoration: BoxDecoration(
                            color: accent.withValues(
                              alpha: isDark ? 0.14 : 0.10,
                            ),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: accent.withValues(
                                alpha: isDark ? 0.25 : 0.20,
                              ),
                              width: 1.0,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              if (widget.mode != AegisPickerMode.timeOnly) ...[
                                _buildWheel(
                                  controller: _yearCtrl,
                                  itemCount: widget.maxYear - widget.minYear + 1,
                                  labelBuilder: (i) =>
                                  "${widget.minYear + i}年",
                                  onChanged: (i) {
                                    setState(() {
                                      _year = widget.minYear + i;
                                      final maxD = _daysInMonth(_year, _month);
                                      if (_day > maxD) {
                                        _day = maxD;
                                        WidgetsBinding.instance
                                            .addPostFrameCallback((_) {
                                          if (_dayCtrl.hasClients) {
                                            _dayCtrl.jumpToItem(maxD - 1);
                                          }
                                        });
                                      }
                                    });
                                  },
                                ),
                                _buildWheel(
                                  controller: _monthCtrl,
                                  itemCount: 12,
                                  labelBuilder: (i) => "${i + 1}月",
                                  onChanged: (i) {
                                    setState(() {
                                      _month = i + 1;
                                      final maxD = _daysInMonth(_year, _month);
                                      if (_day > maxD) {
                                        _day = maxD;
                                        WidgetsBinding.instance
                                            .addPostFrameCallback((_) {
                                          if (_dayCtrl.hasClients) {
                                            _dayCtrl.jumpToItem(maxD - 1);
                                          }
                                        });
                                      }
                                    });
                                  },
                                ),
                                _buildWheel(
                                  controller: _dayCtrl,
                                  itemCount: daysCount,
                                  labelBuilder: (i) => "${i + 1}日",
                                  onChanged: (i) => setState(() => _day = i + 1),
                                ),
                              ],
                              if (widget.mode == AegisPickerMode.dateAndTime)
                                Container(
                                  width: 1,
                                  height: 92,
                                  margin:
                                  const EdgeInsets.symmetric(horizontal: 6),
                                  color: (isDark ? Colors.white : Colors.black)
                                      .withValues(alpha: 0.08),
                                ),
                              if (widget.mode != AegisPickerMode.dateOnly) ...[
                                _buildWheel(
                                  controller: _hourCtrl,
                                  itemCount: 24,
                                  labelBuilder: (i) =>
                                      i.toString().padLeft(2, '0'),
                                  onChanged: (i) => setState(() => _hour = i),
                                ),
                                const IgnorePointer(
                                  child: Padding(
                                    padding: EdgeInsets.only(bottom: 2),
                                    child: Text(
                                      ":",
                                      style: TextStyle(
                                        fontSize: 19,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                                _buildWheel(
                                  controller: _minCtrl,
                                  itemCount: 60,
                                  labelBuilder: (i) =>
                                      i.toString().padLeft(2, '0'),
                                  onChanged: (i) => setState(() => _minute = i),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: 44,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    maskSolid,
                                    maskSolid.withValues(alpha: 0.0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 0,
                          left: 0,
                          right: 0,
                          height: 44,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    maskSolid,
                                    maskSolid.withValues(alpha: 0.0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 底部双按钮
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: _BounceTap(
                            onTap: () => Navigator.of(context).pop(),
                            child: Container(
                              height: 46,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : const Color(0xFF0F172A)
                                    .withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: (isDark ? Colors.white : Colors.black)
                                      .withValues(alpha: 0.08),
                                ),
                              ),
                              child: Text(
                                "取消",
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF475569),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _BounceTap(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              Navigator.of(context).pop(
                                AegisPickerResult<DateTime>.value(
                                    _currentDateTime),
                              );
                            },
                            child: Container(
                              height: 46,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: isDark
                                      ? const [
                                    Color(0xFF0284C7),
                                    Color(0xFF38BDF8),
                                  ]
                                      : const [
                                    Color(0xFF1860C6),
                                    Color(0xFF0E9BE1),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: [
                                  BoxShadow(
                                    color: accent.withValues(alpha: 0.30),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: const Text(
                                "确定",
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 轻量按压弹性缩放包装器
class _BounceTap extends StatefulWidget {
  final VoidCallback onTap;
  final Widget child;

  const _BounceTap({
    required this.onTap,
    required this.child,
  });

  @override
  State<_BounceTap> createState() => _BounceTapState();
}

class _BounceTapState extends State<_BounceTap> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.93 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
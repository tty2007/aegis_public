import 'dart:async';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_settings.dart';
import '../services/auth_space_service.dart';
import '../services/cloud_todo_service.dart';
import '../services/haptic_engine.dart';
import '../services/holiday_service.dart';
import '../widgets/fluent_motion.dart';
import '../widgets/aegis_bubble_dropdown.dart';
import '../widgets/glass_card.dart';
import '../widgets/golden_toast.dart';
import 'schedule_editor_page.dart';

typedef ScheduleItem = Map<String, dynamic>;

class SchedulePage extends StatefulWidget {
  final AppSettings settings;
  final CloudTodoService cloud;
  final List<ScheduleItem> myRows;
  final List<ScheduleItem> partnerRows;
  final Future<void> Function() onRefresh;
  final ValueChanged<bool>? onScrollCollapseChanged;

  const SchedulePage({
    super.key,
    required this.settings,
    required this.cloud,
    required this.myRows,
    required this.partnerRows,
    required this.onRefresh,
    this.onScrollCollapseChanged,
  });

  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage>
    with SingleTickerProviderStateMixin {
  static const Color _themeBlue = Color(0xFF0284C7);
  static const Color _myScheduleColor = Color(0xFFF59E0B);
  static const Color _partnerScheduleColor = Color(0xFF8B5CF6);
  static const int _minYear = 1970;
  static const int _maxYear = 2100;
  static const int _totalMonths = (_maxYear - _minYear + 1) * 12;
  static const int _totalYears = _maxYear - _minYear + 1;

  DateTime _focusedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _selectedDay =
      DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

  String _viewScope = "both";
  bool _isYearView = false;
  bool _isYearViewRouteOpen = false;
  final Map<int, Offset> _activePointers = {};
  final ValueNotifier<bool> _isPinching = ValueNotifier<bool>(false);
  double? _pinchInitialDistance;
  bool _pinchTriggered = false;
  int _dayDirection = 1;
  bool _isHeaderCollapsed = false;

  late final PageController _monthPageCtrl = PageController(
    initialPage: _monthToPage(_focusedMonth),
  );
  final ScrollController _scrollCtrl = ScrollController();
  late final PageController _yearPageCtrl = PageController(
    initialPage: _yearToPage(_focusedMonth.year),
  );
  // 统一年/月变形进度（0.0 = 日程表月视图，1.0 = 全屏年视图），单控制器锁步驱动两端无接缝
  late final AnimationController _yearMorphCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    value: 0.0,
  );
  int _morphAnchorMonth = DateTime.now().month;

  static int _monthToPage(DateTime m) =>
      ((m.year - _minYear) * 12 + (m.month - 1)).clamp(0, _totalMonths - 1);

  static DateTime _pageToMonth(int page) =>
      DateTime(_minYear + page ~/ 12, page % 12 + 1);

  static int _yearToPage(int year) => (year - _minYear).clamp(0, _totalYears - 1);

  static Alignment _alignmentForMonth(int m) {
    final col = (m - 1) % 3;
    final row = (m - 1) ~/ 3;
    return Alignment(-0.66 + col * 0.66, -0.56 + row * 0.42);
  }

  @override
  void dispose() {
    _monthPageCtrl.dispose();
    _scrollCtrl.dispose();
    _yearPageCtrl.dispose();
    _yearMorphCtrl.dispose();
    _isPinching.dispose();
    super.dispose();
  }

  final Set<int> _optimisticDeleted = {};
  final List<ScheduleItem> _optimisticAdded = [];
  final Map<int, ScheduleItem> _optimisticUpdated = {};
  final Map<int, int> _realToTempId = {}; // 记录 realId -> tempId，避免刷新后重播入场动画
  int _tempIdSeed = -1;

  String get _effectiveScope =>
      AuthSpaceService.instance.hasPartner ? _viewScope : "mine";

  String get _myName {
    final n = (AuthSpaceService.instance.nickname ?? "").trim();
    return n.isNotEmpty ? n : "我";
  }

  String get _partnerName {
    final n = (AuthSpaceService.instance.partnerNickname ?? "").trim();
    return n.isNotEmpty ? n : "搭档";
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final metrics = notification.metrics;

    if (metrics.maxScrollExtent <= 72.0) {
      if (_isHeaderCollapsed) {
        setState(() => _isHeaderCollapsed = false);
        widget.onScrollCollapseChanged?.call(false);
      }
      return false;
    }

    if (!_isHeaderCollapsed && metrics.pixels > 24.0) {
      setState(() => _isHeaderCollapsed = true);
      widget.onScrollCollapseChanged?.call(true);
    } else if (_isHeaderCollapsed &&
        (metrics.pixels <= 4.0 ||
            (notification is OverscrollNotification &&
                notification.overscroll < -4.0))) {
      setState(() => _isHeaderCollapsed = false);
      widget.onScrollCollapseChanged?.call(false);
    }
    return false;
  }

  String _fmtDate(DateTime d) =>
      "${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";

  DateTime? _parseDate(String dStr) {
    final parts = dStr.split("-");
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

  int? _extractMaxCount(String note) {
    final m = RegExp(r'\[COUNT:(\d+)\]').firstMatch(note);
    if (m == null) return null;
    final parsed = int.tryParse(m.group(1) ?? "");
    return (parsed != null && parsed >= 1) ? parsed : null;
  }

  DateTime? _extractUntilDate(String note) {
    final m = RegExp(r'\[UNTIL:(\d{4}-\d{2}-\d{2})\]').firstMatch(note);
    if (m == null) return null;
    return _parseDate(m.group(1) ?? "");
  }

  String _extractLocation(String note) {
    final m = RegExp(r'\[LOC:([^\]]*)\]').firstMatch(note);
    return (m?.group(1) ?? "").trim();
  }

  String _stripTags(String note) {
    return note
        .replaceAll(RegExp(r'\[[A-Z]+(?::[^\]]*)?\]'), "")
        .replaceAll(RegExp(r'\s{2,}'), " ")
        .trim();
  }

  String _formatDetailDate(DateTime d) {
    const weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"];
    final weekStr = weekdays[(d.weekday - 1).clamp(0, 6)];
    final nowYear = DateTime.now().year;
    final datePart = d.year == nowYear
        ? "${d.month}月${d.day}日"
        : "${d.year}年${d.month}月${d.day}日";
    return "$datePart（$weekStr）";
  }

  String _categoryLabel(String category) {
    switch (category) {
      case "birthday":
        return "生日";
      case "anniversary":
      case "life":
        return "纪念日";
      case "countdown":
        return "倒数日";
      default:
        return "";
    }
  }

  String _extractRepeatLabel(String note, String category) {
    String base = "";
    if (note.contains("[DAILY]")) {
      base = "每天重复";
    } else if (note.contains("[WEEKLY]")) {
      base = "每周重复";
    } else if (note.contains("[MONTHLY]")) {
      base = "每月重复";
    } else if (note.contains("[YEARLY]") ||
        category == "life" ||
        category == "birthday" ||
        category == "anniversary") {
      base = "每年重复";
    } else {
      final m = RegExp(r'\[CUSTOM:(\d+):(day|week|month|year)\]')
          .firstMatch(note);
      if (m != null) {
        final n = m.group(1) ?? "1";
        final u = m.group(2) ?? "day";
        final uLabel = switch (u) {
          "week" => "周",
          "month" => "个月",
          "year" => "年",
          _ => "天",
        };
        base = "每$n$uLabel重复";
      }
    }
    if (base.isEmpty) return "";
    final until = _extractUntilDate(note);
    if (until != null) {
      return "$base（至${until.month}/${until.day}）";
    }
    final maxCount = _extractMaxCount(note);
    return maxCount != null ? "$base（共$maxCount次）" : base;
  }

  String _formatRemindItem(int mins) {
    if (mins == 0) return "准时";
    if (mins == 60) return "提前1小时";
    if (mins == 120) return "提前2小时";
    if (mins == 1440) return "提前1天";
    return "提前$mins分钟";
  }

  String _extractRemindSummary(String note) {
    final hasAlarm = note.contains("[ALARM]");
    final reminds = RegExp(r'\[REMIND:(\d+)\]')
        .allMatches(note)
        .map((m) => int.tryParse(m.group(1) ?? ""))
        .whereType<int>()
        .toSet()
        .toList()
      ..sort();
    final parts = <String>[];
    if (reminds.isNotEmpty) {
      parts.add("${reminds.map(_formatRemindItem).join("、")}提醒");
    }
    if (hasAlarm) parts.add("闹钟");
    return parts.join("·");
  }

  bool _matchesScheduleDate(
      DateTime orig, DateTime target, String note, String category) {
    final o = DateTime(orig.year, orig.month, orig.day);
    final t = DateTime(target.year, target.month, target.day);
    if (t.isBefore(o)) return false;

    // 跳过已单独删除的重复实例
    final tStr = _fmtDate(t);
    if (note.contains("[EXDATE:$tStr]")) return false;

    final until = _extractUntilDate(note);
    if (until != null && t.isAfter(until)) return false;

    final maxCount = _extractMaxCount(note);
    int? occIndex;

    if (note.contains("[DAILY]")) {
      occIndex = t.difference(o).inDays;
    } else if (note.contains("[WEEKLY]")) {
      final days = t.difference(o).inDays;
      if (days % 7 == 0) occIndex = days ~/ 7;
    } else if (note.contains("[MONTHLY]")) {
      final expectedDay = o.day.clamp(1, _daysInMonth(t.year, t.month));
      if (t.day == expectedDay) {
        occIndex = (t.year - o.year) * 12 + (t.month - o.month);
      }
    } else if (note.contains("[YEARLY]") ||
        category == "life" ||
        category == "birthday" ||
        category == "anniversary") {
      if (t.month == o.month) {
        final expectedDay = o.day.clamp(1, _daysInMonth(t.year, t.month));
        if (t.day == expectedDay) occIndex = t.year - o.year;
      }
    } else {
      final m = RegExp(r'\[CUSTOM:(\d+):(day|week|month|year)\]')
          .firstMatch(note);
      if (m != null) {
        final interval = (int.tryParse(m.group(1) ?? "1") ?? 1).clamp(1, 999);
        final unit = m.group(2) ?? "day";
        if (unit == "day") {
          final days = t.difference(o).inDays;
          if (days % interval == 0) occIndex = days ~/ interval;
        } else if (unit == "week") {
          final days = t.difference(o).inDays;
          final step = interval * 7;
          if (days % step == 0) occIndex = days ~/ step;
        } else if (unit == "month") {
          final monthDiff = (t.year - o.year) * 12 + (t.month - o.month);
          if (monthDiff >= 0 && monthDiff % interval == 0) {
            final expectedDay = o.day.clamp(1, _daysInMonth(t.year, t.month));
            if (t.day == expectedDay) occIndex = monthDiff ~/ interval;
          }
        } else if (unit == "year") {
          final yearDiff = t.year - o.year;
          if (yearDiff >= 0 && yearDiff % interval == 0 && t.month == o.month) {
            final expectedDay = o.day.clamp(1, _daysInMonth(t.year, t.month));
            if (t.day == expectedDay) occIndex = yearDiff ~/ interval;
          }
        }
      } else if (o == t) {
        occIndex = 0;
      }
    }

    if (occIndex == null || occIndex < 0) return false;
    if (maxCount != null && occIndex >= maxCount) return false;
    return true;
  }

  List<ScheduleItem> get _effectiveMyRows {
    final existingIds = <int>{};
    final list = <ScheduleItem>[];
    for (final r in widget.myRows) {
      final id = r["id"] as int;
      existingIds.add(id);
      if (_optimisticDeleted.contains(id)) continue;
      final override = _optimisticUpdated[id];
      list.add(override != null ? {...r, ...override} : r);
    }
    _optimisticAdded.removeWhere((item) {
      final realId = item["_realId"] as int?;
      return realId != null && existingIds.contains(realId);
    });
    for (final temp in _optimisticAdded) {
      final id = temp["id"] as int;
      if (!_optimisticDeleted.contains(id)) {
        final override = _optimisticUpdated[id];
        list.add(override != null ? {...temp, ...override} : temp);
      }
    }
    return list;
  }

  List<ScheduleItem> _eventsForDay(DateTime day) {
    final targetStr = _fmtDate(day);
    final res = <ScheduleItem>[];
    final scope = _effectiveScope;

    void collect(List<ScheduleItem> rows, bool isPartner) {
      for (final r in rows) {
        final src = (r["source"] ?? "todo").toString();
        if (src != "schedule") continue;

        final dStr = (r["date_str"] ?? "").toString();
        final note = (r["note"] ?? "").toString();
        final cat = (r["category"] ?? "schedule").toString();
        final origDate = _parseDate(dStr);
        final matched = origDate != null
            ? _matchesScheduleDate(origDate, day, note, cat)
            : (dStr == targetStr);
        if (matched) {
          res.add({
            ...r,
            "_is_partner": isPartner,
            "_cat_label": _categoryLabel(cat),
            "_repeat_label": _extractRepeatLabel(note, cat),
            "_remind_label": _extractRemindSummary(note),
          });
        }
      }
    }

    if (scope == "mine" || scope == "both") collect(_effectiveMyRows, false);
    if (scope == "partner" || scope == "both") collect(widget.partnerRows, true);
    return res;
  }

  void _selectDay(DateTime target) {
    final normalized = DateTime(target.year, target.month, target.day);
    final targetMonth = DateTime(normalized.year, normalized.month);
    final monthChanged = targetMonth != _focusedMonth;
    if (!_isYearView &&
        _fmtDate(normalized) == _fmtDate(_selectedDay) &&
        !monthChanged) {
      return;
    }
    setState(() {
      _dayDirection = normalized.isBefore(_selectedDay) ? -1 : 1;
      _selectedDay = normalized;
      if (monthChanged) {
        _focusedMonth = targetMonth;
      }
      _isYearView = false;
    });
    if (monthChanged) {
      final targetPage = _monthToPage(targetMonth);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_monthPageCtrl.hasClients) return;
        final currentPage = _monthPageCtrl.page?.round() ?? targetPage;
        if ((currentPage - targetPage).abs() <= 2) {
          _monthPageCtrl.animateToPage(
            targetPage,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
          );
        } else {
          _monthPageCtrl.jumpToPage(targetPage);
        }
      });
    }
  }

  void _jumpToYearMonth(
    int year,
    int month, {
    bool exitYearView = true,
    bool triggerHaptic = true,
  }) {
    final target = DateTime(year.clamp(_minYear, _maxYear), month);
    final targetPage = _monthToPage(target);
    if (_scrollCtrl.hasClients && _scrollCtrl.offset != 0.0) {
      _scrollCtrl.jumpTo(0.0);
    }
    if (_isHeaderCollapsed) {
      _isHeaderCollapsed = false;
      widget.onScrollCollapseChanged?.call(false);
    }
    if (_monthPageCtrl.hasClients) {
      _monthPageCtrl.jumpToPage(targetPage);
    }
    setState(() {
      _focusedMonth = target;
      if (exitYearView) _isYearView = false;
    });
    if (!_monthPageCtrl.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_monthPageCtrl.hasClients) return;
        if (_scrollCtrl.hasClients && _scrollCtrl.offset != 0.0) {
          _scrollCtrl.jumpTo(0.0);
        }
        _monthPageCtrl.jumpToPage(targetPage);
      });
    }
  }

  void _handlePinchPointerDown(PointerDownEvent e) {
    _activePointers[e.pointer] = e.position;
    if (_activePointers.length == 2) {
      if (!_isPinching.value) _isPinching.value = true;
      _morphAnchorMonth = _focusedMonth.month;
      final pts = _activePointers.values.toList(growable: false);
      _pinchInitialDistance = (pts[0] - pts[1]).distance;
      _pinchTriggered = false;
    } else if (_activePointers.length > 2) {
      if (!_isPinching.value) _isPinching.value = true;
      _pinchInitialDistance = null;
    }
  }

  void _handlePinchPointerMove(PointerMoveEvent e) {
    if (!_activePointers.containsKey(e.pointer)) return;
    _activePointers[e.pointer] = e.position;
    if (_pinchTriggered ||
        _isYearViewRouteOpen ||
        _activePointers.length != 2) {
      return;
    }
    final initDist = _pinchInitialDistance;
    if (initDist == null || initDist < 90.0) return;

    final pts = _activePointers.values.toList(growable: false);
    final curDist = (pts[0] - pts[1]).distance;
    final ratio = 1.0 - (curDist / initDist);
    if (ratio > 0.01) {
      final next = (ratio / 0.56).clamp(0.0, 0.48);
      if ((next - _yearMorphCtrl.value).abs() >= 0.002) {
        _yearMorphCtrl.value = next;
      }
    }
    if (curDist <= initDist * 0.72 || (initDist - curDist) >= 58.0) {
      _pinchTriggered = true;
      _toggleYearView(toYear: true, fromPinch: true);
    }
  }

  void _handlePinchPointerEnd(PointerEvent e) {
    _activePointers.remove(e.pointer);
    if (_activePointers.length < 2) {
      if (!_pinchTriggered &&
          !_isYearViewRouteOpen &&
          _yearMorphCtrl.value > 0.0) {
        _yearMorphCtrl.animateTo(
          0.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
      _pinchInitialDistance = null;
      _pinchTriggered = false;
    }
    if (_activePointers.isEmpty && _isPinching.value) {
      _isPinching.value = false;
    }
  }

  void _toggleYearView({bool? toYear, bool fromPinch = false}) {
    if (toYear == false || _isYearViewRouteOpen) return;
    _isYearViewRouteOpen = true;
    _activePointers.clear();
    _pinchInitialDistance = null;
    _pinchTriggered = false;
    if (_isPinching.value) _isPinching.value = false;

    _morphAnchorMonth = _focusedMonth.month;
    final double startMorph =
        fromPinch ? _yearMorphCtrl.value.clamp(0.0, 0.55) : 0.0;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSundayStart = widget.settings.weekStartDay == 7;

    final route = PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: Duration(milliseconds: fromPinch ? 280 : 340),
      reverseTransitionDuration: const Duration(milliseconds: 340),
      pageBuilder: (ctx, anim, __) {
        return _YearMorphRouteSync(
          animation: anim,
          startMorph: startMorph,
          onProgress: (v) {
            if (mounted && _yearMorphCtrl.value != v) {
              _yearMorphCtrl.value = v;
            }
          },
          child: _FullScreenYearViewPage(
            initialYear: _focusedMonth.year,
            selectedMonth: _focusedMonth.month,
            minYear: _minYear,
            maxYear: _maxYear,
            isSundayStart: isSundayStart,
            isDark: isDark,
            themeBlue: _themeBlue,
            morphProgress: _yearMorphCtrl,
            anchorMonthGetter: () => _morphAnchorMonth,
            onPickMonth: (y, m) {
              // 在 t == 1.0（底层日程表完全隐藏）的瞬间一次性同步切好目标月份，后续 340ms 展开全程零 setState / jumpToPage
              _morphAnchorMonth = m;
              if (mounted) {
                _jumpToYearMonth(
                  y,
                  m,
                  exitYearView: true,
                  triggerHaptic: false,
                );
              }
              Navigator.of(ctx).pop();
            },
          ),
        );
      },
    );

    Navigator.of(context).push(route).then((_) {
      _isYearViewRouteOpen = false;
      if (!mounted) return;
      if (_yearMorphCtrl.value != 0.0) {
        _yearMorphCtrl.value = 0.0;
      }
    });
  }

  void _goToday() {
    final now = DateTime.now();
    if (_isYearView) {
      final targetYearPage = _yearToPage(now.year);
      setState(() {
        _focusedMonth = DateTime(now.year, now.month);
        _selectedDay = DateTime(now.year, now.month, now.day);
      });
      if (_yearPageCtrl.hasClients) {
        final cur = _yearPageCtrl.page?.round() ?? targetYearPage;
        if ((cur - targetYearPage).abs() <= 3) {
          _yearPageCtrl.animateToPage(
            targetYearPage,
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
          );
        } else {
          _yearPageCtrl.jumpToPage(targetYearPage);
        }
      }
    } else {
      _selectDay(now);
    }
  }

  Future<void> _showYearMonthPicker() async {
    HapticFeedback.selectionClick();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final now = DateTime.now();
    const int minYear = 1970;
    const int maxYear = 2100;
    const int yearCount = maxYear - minYear + 1;
    const double itemExtent = 38.0;
    const double wheelHeight = 190.0;

    int tempYear = _focusedMonth.year.clamp(minYear, maxYear);
    int tempMonth = _focusedMonth.month;

    final yearCtrl = FixedExtentScrollController(
      initialItem: tempYear - minYear,
    );
    final monthCtrl = FixedExtentScrollController(
      initialItem: tempMonth - 1,
    );

    final picked = await showDialog<DateTime>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
          Widget buildWheelFade(Widget child) => ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [0.0, 0.25, 0.75, 1.0],
                ).createShader(bounds),
                blendMode: BlendMode.dstIn,
                child: child,
              );

          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF151F32) : Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.black.withValues(alpha: 0.06),
              ),
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
            title: Text(
              "选择年份与月份",
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: textColor,
              ),
            ),
            contentPadding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
            content: SizedBox(
              width: 268,
              height: wheelHeight,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // 统一居中选中高亮条
                  IgnorePointer(
                    child: Container(
                      height: itemExtent,
                      decoration: BoxDecoration(
                        color: _themeBlue.withValues(
                          alpha: isDark ? 0.16 : 0.09,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _themeBlue.withValues(
                            alpha: isDark ? 0.36 : 0.24,
                          ),
                          width: 0.9,
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      // 年份滚轮（支持快速大幅甩动跳转）
                      Expanded(
                        flex: 3,
                        child: buildWheelFade(
                          ListWheelScrollView.useDelegate(
                            controller: yearCtrl,
                            itemExtent: itemExtent,
                            perspective: 0.004,
                            diameterRatio: 1.5,
                            physics: const FixedExtentScrollPhysics(
                              parent: BouncingScrollPhysics(),
                            ),
                            onSelectedItemChanged: (idx) {
                              HapticFeedback.selectionClick();
                              setDialogState(() => tempYear = minYear + idx);
                            },
                            childDelegate: ListWheelChildBuilderDelegate(
                              childCount: yearCount,
                              builder: (_, idx) {
                                final y = minYear + idx;
                                final selected = y == tempYear;
                                return Center(
                                  child: Text(
                                    "$y 年",
                                    style: TextStyle(
                                      fontSize: selected ? 18 : 14.5,
                                      fontWeight: selected
                                          ? FontWeight.w800
                                          : FontWeight.w500,
                                      color: selected
                                          ? textColor
                                          : textColor.withValues(alpha: 0.42),
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      // 月份滚轮
                      Expanded(
                        flex: 2,
                        child: buildWheelFade(
                          ListWheelScrollView.useDelegate(
                            controller: monthCtrl,
                            itemExtent: itemExtent,
                            perspective: 0.004,
                            diameterRatio: 1.5,
                            physics: const FixedExtentScrollPhysics(
                              parent: BouncingScrollPhysics(),
                            ),
                            onSelectedItemChanged: (idx) {
                              HapticFeedback.selectionClick();
                              setDialogState(() => tempMonth = idx + 1);
                            },
                            childDelegate: ListWheelChildBuilderDelegate(
                              childCount: 12,
                              builder: (_, idx) {
                                final m = idx + 1;
                                final selected = m == tempMonth;
                                return Center(
                                  child: Text(
                                    "$m 月",
                                    style: TextStyle(
                                      fontSize: selected ? 18 : 14.5,
                                      fontWeight: selected
                                          ? FontWeight.w800
                                          : FontWeight.w500,
                                      color: selected
                                          ? textColor
                                          : textColor.withValues(alpha: 0.42),
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actionsPadding: const EdgeInsets.fromLTRB(12, 0, 14, 12),
            actions: [
              TextButton(
                onPressed: () {
                  HapticFeedback.selectionClick();
                  yearCtrl.animateToItem(
                    (now.year - minYear).clamp(0, yearCount - 1),
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                  );
                  monthCtrl.animateToItem(
                    now.month - 1,
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                  );
                  setDialogState(() {
                    tempYear = now.year;
                    tempMonth = now.month;
                  });
                },
                child: const Text("回到本月"),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text("取消"),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(
                  ctx,
                  DateTime(tempYear, tempMonth),
                ),
                child: const Text("确定"),
              ),
            ],
          );
        },
      ),
    );

    yearCtrl.dispose();
    monthCtrl.dispose();

    if (picked != null && mounted) {
      _jumpToYearMonth(picked.year, picked.month);
    }
  }

  Future<void> _showScheduleDetailSheet(ScheduleItem ev) async {
    unawaited(HapticEngine.instance.lightTap());
    final isPartner = ev["_is_partner"] == true;
    final roleColor = isPartner ? _partnerScheduleColor : _myScheduleColor;
    final creatorName = isPartner ? _partnerName : _myName;
    final title = (ev["title"] ?? "").toString();
    final catLabel = (ev["_cat_label"] ?? "").toString();
    final timeRange = (ev["time_range"] ?? "全天").toString();
    final rawNote = (ev["note"] ?? "").toString();
    final location = _extractLocation(rawNote);
    final repeatLabel = (ev["_repeat_label"] ?? "").toString();
    final remindLabel = (ev["_remind_label"] ?? "").toString();
    final remark = _stripTags(rawNote);
    final dateText = "${_formatDetailDate(_selectedDay)} $timeRange";

    await showGeneralDialog<void>(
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
        final sheetBg = isDark
            ? const Color(0xFF1E293B).withValues(alpha: 0.90)
            : Colors.white.withValues(alpha: 0.88);
        final borderColor = isDark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.white.withValues(alpha: 0.65);
        final subTextColor = isDark
            ? Colors.white.withValues(alpha: 0.78)
            : const Color(0xFF334155);
        final iconBtnBg = isDark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFFF1F5F9);
        final bottomInset = MediaQuery.paddingOf(ctx).bottom;

        Widget infoRow(IconData icon, String text) {
          return Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(icon, size: 19, color: subTextColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.45,
                      color: isDark ? Colors.white : const Color(0xFF1E293B),
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        return Stack(
          alignment: Alignment.bottomCenter,
          children: [
            // 背景模糊与遮罩随动画同步渐显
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
            // 底部毛玻璃卡片阻尼上滑 + 微缩放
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
                  child: Material(
                    color: Colors.transparent,
                    child: ClipRRect(
                      borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(28)),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                        child: Container(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
                          ),
                          decoration: BoxDecoration(
                            color: sheetBg,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(28),
                            ),
                            border: Border(
                              top: BorderSide(color: borderColor, width: 1.1),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: isDark ? 0.42 : 0.12,
                                ),
                                blurRadius: 28,
                                offset: const Offset(0, -6),
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // 顶部拖拽指示条
                              Container(
                                margin:
                                const EdgeInsets.only(top: 10, bottom: 6),
                                width: 40,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: (isDark ? Colors.white : Colors.black)
                                      .withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                              // 标题栏 + 右上角编辑/关闭按钮
                              Padding(
                                padding:
                                const EdgeInsets.fromLTRB(22, 6, 16, 4),
                                child: Row(
                                  children: [
                                    const Text(
                                      "日程详情",
                                      style: TextStyle(
                                        fontSize: 19,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const Spacer(),
                                    if (!isPartner) ...[
                                      Material(
                                        color: iconBtnBg,
                                        shape: const CircleBorder(),
                                        clipBehavior: Clip.antiAlias,
                                        child: InkWell(
                                          onTap: () {
                                            Navigator.pop(ctx);
                                            unawaited(
                                                _openEditor(editingRow: ev));
                                          },
                                          child: const SizedBox(
                                            width: 36,
                                            height: 36,
                                            child: Icon(
                                              Icons.edit_outlined,
                                              size: 18,
                                              color: _themeBlue,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                    ],
                                    Material(
                                      color: iconBtnBg,
                                      shape: const CircleBorder(),
                                      clipBehavior: Clip.antiAlias,
                                      child: InkWell(
                                        onTap: () => Navigator.pop(ctx),
                                        child: SizedBox(
                                          width: 36,
                                          height: 36,
                                          child: Icon(
                                            Icons.close_rounded,
                                            size: 19,
                                            color: subTextColor,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              // 中间可滚动详情内容
                              Flexible(
                                child: SingleChildScrollView(
                                  padding:
                                  const EdgeInsets.fromLTRB(22, 14, 22, 10),
                                  child: Column(
                                    crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                    children: [
                                      // 标题行 + 分类 + 归属标签
                                      Row(
                                        crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                        children: [
                                          Container(
                                            width: 4,
                                            height: 22,
                                            margin: const EdgeInsets.only(
                                                right: 10),
                                            decoration: BoxDecoration(
                                              color: roleColor,
                                              borderRadius:
                                              BorderRadius.circular(999),
                                            ),
                                          ),
                                          if (catLabel.isNotEmpty) ...[
                                            Container(
                                              padding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 2),
                                              margin: const EdgeInsets.only(
                                                  right: 8),
                                              decoration: BoxDecoration(
                                                color: _themeBlue.withValues(
                                                    alpha: 0.12),
                                                borderRadius:
                                                BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                catLabel,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: _themeBlue,
                                                ),
                                              ),
                                            ),
                                          ],
                                          Expanded(
                                            child: Text(
                                              title,
                                              style: const TextStyle(
                                                fontSize: 19,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          if (AuthSpaceService
                                              .instance.hasPartner) ...[
                                            const SizedBox(width: 8),
                                            Container(
                                              padding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 9,
                                                  vertical: 3),
                                              decoration: BoxDecoration(
                                                color: roleColor.withValues(
                                                    alpha: 0.14),
                                                borderRadius:
                                                BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                creatorName,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: roleColor,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      infoRow(Icons.schedule_rounded, dateText),
                                      if (location.isNotEmpty)
                                        infoRow(Icons.location_on_outlined,
                                            location),
                                      if (repeatLabel.isNotEmpty)
                                        infoRow(
                                            Icons.repeat_rounded, repeatLabel),
                                      if (remindLabel.isNotEmpty)
                                        infoRow(
                                            Icons.notifications_none_rounded,
                                            remindLabel),
                                      if (remark.isNotEmpty)
                                        infoRow(Icons.notes_rounded, remark),
                                      infoRow(Icons.people_outline_rounded,
                                          "创建者：$creatorName"),
                                    ],
                                  ),
                                ),
                              ),
                              // 底部操作按钮（仅本人的日程显示删除与编辑）
                              Padding(
                                padding: EdgeInsets.fromLTRB(
                                    22, 16, 22, bottomInset + 20),
                                child: isPartner
                                    ? SizedBox(
                                  width: double.infinity,
                                  height: 44,
                                  child: FilledButton.tonal(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: iconBtnBg,
                                      shape: const StadiumBorder(),
                                    ),
                                    onPressed: () => Navigator.pop(ctx),
                                    child: const Text(
                                      "关闭",
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                )
                                    : Row(
                                  children: [
                                    Expanded(
                                      child: SizedBox(
                                        height: 44,
                                        child: OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor:
                                            Colors.redAccent,
                                            side: BorderSide(
                                              color: Colors.redAccent
                                                  .withValues(
                                                  alpha: 0.45),
                                            ),
                                            shape: const StadiumBorder(),
                                          ),
                                          icon: const Icon(
                                              Icons
                                                  .delete_outline_rounded,
                                              size: 18),
                                          label: const Text(
                                            "删除日程",
                                            style: TextStyle(
                                                fontWeight:
                                                FontWeight.w600),
                                          ),
                                          onPressed: () {
                                            Navigator.pop(ctx);
                                            unawaited(
                                                _deleteSchedule(ev));
                                          },
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: SizedBox(
                                        height: 44,
                                        child: FilledButton.icon(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: _themeBlue,
                                            foregroundColor: Colors.white,
                                            shape: const StadiumBorder(),
                                          ),
                                          icon: const Icon(
                                              Icons.edit_outlined,
                                              size: 18),
                                          label: const Text(
                                            "编辑",
                                            style: TextStyle(
                                                fontWeight:
                                                FontWeight.w600),
                                          ),
                                          onPressed: () {
                                            Navigator.pop(ctx);
                                            unawaited(_openEditor(
                                                editingRow: ev));
                                          },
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
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openEditor({ScheduleItem? editingRow}) async {
    unawaited(HapticEngine.instance.lightTap());
    final res = await Navigator.of(context).push<ScheduleEditorResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ScheduleEditorPage(
          editingRow: editingRow,
          initialDate: _selectedDay,
          defaultRemindMins: widget.settings.scheduleDefaultRemindMins,
        ),
      ),
    );
    if (res == null || !mounted) return;

    if (editingRow == null) {
      final tempId = _tempIdSeed--;
      final tempRow = <String, dynamic>{
        "id": tempId,
        "owner": widget.settings.userRole,
        "title": res.title,
        "is_done": false,
        "source": "schedule",
        "date_str": res.dateStr,
        "time_range": res.timeRange,
        "category": res.category,
        "note": res.note,
      };
      setState(() {
        if (_viewScope == "partner") _viewScope = "both";
        _optimisticAdded.add(tempRow);
      });

      try {
        final created = await widget.cloud.addSchedule(
          owner: widget.settings.userRole,
          title: res.title,
          dateStr: res.dateStr,
          timeRange: res.timeRange,
          category: res.category,
          note: res.note,
        );
        final realId = created["id"] as int?;
        if (realId != null) {
          tempRow["_realId"] = realId;
          _realToTempId[realId] = tempId;
        }
        unawaited(widget.onRefresh());
      } catch (_) {
        if (!mounted) return;
        setState(() => _optimisticAdded.removeWhere((e) => e["id"] == tempId));
        showGoldenToast(context, "保存失败", "网络波动，未能添加「${res.title}」");
      }
    } else {
      final id = editingRow["id"] as int;
      final targetId = id.isNegative ? (editingRow["_realId"] as int?) : id;
      if (targetId == null) return;

      final patch = {
        "title": res.title,
        "date_str": res.dateStr,
        "time_range": res.timeRange,
        "category": res.category,
        "note": res.note,
      };
      final prev = _optimisticUpdated[id];
      setState(() => _optimisticUpdated[id] = patch);

      try {
        await widget.cloud.updateSchedule(
          targetId,
          title: res.title,
          dateStr: res.dateStr,
          timeRange: res.timeRange,
          category: res.category,
          note: res.note,
        );
        await widget.onRefresh();
        if (mounted) {
          setState(() => _optimisticUpdated.remove(id));
        }
      } catch (_) {
        if (!mounted) return;
        setState(() {
          if (prev != null) {
            _optimisticUpdated[id] = prev;
          } else {
            _optimisticUpdated.remove(id);
          }
        });
        showGoldenToast(context, "修改失败", "网络波动，已恢复原内容");
      }
    }
  }

  Future<void> _deleteSchedule(ScheduleItem ev) async {
    final title = (ev["title"] ?? "").toString();
    final repeatLabel = (ev["_repeat_label"] ?? "").toString();
    final isRepeating = repeatLabel.isNotEmpty;
    final dayStr = _fmtDate(_selectedDay);

    String? action; // "one" | "all"
    if (isRepeating) {
      action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 0),
          contentPadding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
          title: const Row(
            children: [
              Icon(Icons.event_busy_rounded, color: Colors.redAccent),
              SizedBox(width: 8),
              Text(
                "删除重复日程",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                "「$title」为$repeatLabel\n请选择删除范围：",
                style: const TextStyle(fontSize: 14, height: 1.5),
              ),
              const SizedBox(height: 18),
              FilledButton.tonal(
                style: FilledButton.styleFrom(
                  backgroundColor: _themeBlue.withValues(alpha: 0.12),
                  foregroundColor: _themeBlue,
                  minimumSize: const Size.fromHeight(44),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => Navigator.pop(ctx, "one"),
                child: Text(
                  "仅删除 ${_selectedDay.month}/${_selectedDay.day} 这一次",
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 10),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.redAccent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(44),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => Navigator.pop(ctx, "all"),
                child: const Text(
                  "删除全部",
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 4),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(40),
                ),
                onPressed: () => Navigator.pop(ctx),
                child: const Text("取消"),
              ),
            ],
          ),
        ),
      );
    } else {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.redAccent),
              SizedBox(width: 8),
              Text("确认删除"),
            ],
          ),
          content: Text("确定要删除「$title」吗？删除后无法恢复。"),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("取消"),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text("删除"),
            ),
          ],
        ),
      );
      if (confirmed == true) action = "all";
    }

    if (action == null || !mounted) return;

    final id = ev["id"] as int;
    final targetId = id.isNegative ? (ev["_realId"] as int?) : id;
    if (targetId == null) return;

    if (action == "one") {
      // 仅排除当前日期
      final oldNote = (ev["note"] ?? "").toString();
      final exTag = "[EXDATE:$dayStr]";
      final newNote = oldNote.contains(exTag)
          ? oldNote
          : [oldNote.trim(), exTag].where((e) => e.isNotEmpty).join(" ");

      final prev = _optimisticUpdated[id];
      setState(() {
        _optimisticUpdated[id] = {
          ...?prev,
          "note": newNote,
        };
      });

      try {
        await widget.cloud.updateSchedule(
          targetId,
          title: title,
          dateStr: (ev["date_str"] ?? "").toString(),
          timeRange: (ev["time_range"] ?? "全天").toString(),
          category: (ev["category"] ?? "schedule").toString(),
          note: newNote,
        );
        await widget.onRefresh();
        if (mounted) {
          setState(() => _optimisticUpdated.remove(id));
          showGoldenToast(context, "已删除", "仅移除了 $dayStr 的日程");
        }
      } catch (_) {
        if (!mounted) return;
        setState(() {
          if (prev != null) {
            _optimisticUpdated[id] = prev;
          } else {
            _optimisticUpdated.remove(id);
          }
        });
        showGoldenToast(context, "删除失败", "网络波动，该日程已恢复");
      }
      return;
    }

    // 删除全部
    setState(() => _optimisticDeleted.add(id));
    try {
      await widget.cloud.deleteTodo(targetId);
      await widget.onRefresh();
      if (mounted) {
        _optimisticDeleted.remove(id);
        _realToTempId.remove(targetId);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _optimisticDeleted.remove(id));
      showGoldenToast(context, "删除失败", "网络波动，该日程已恢复");
    }
  }

  Widget _buildScopeSwitcher() {
    if (!AuthSpaceService.instance.hasPartner) {
      return const SizedBox.shrink();
    }
    final scopeOptions = [
      ("both", "双方日程"),
      ("mine", "$_myName的日程"),
      ("partner", "$_partnerName的日程"),
    ];

    return Align(
      alignment: Alignment.centerLeft,
      child: StaggeredEntrance(
        index: 0,
        child: GlassCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.visibility_outlined,
                  size: 17, color: _themeBlue),
              const SizedBox(width: 6),
              const Text(
                "日程视角：",
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 4),
              AegisBubbleDropdown<String>(
                value: _viewScope,
                height: 34,
                menuWidth: 148,
                accentColor: _themeBlue,
                textColor: _themeBlue,
                backgroundColor: _themeBlue.withValues(alpha: 0.12),
                borderColor: _themeBlue.withValues(alpha: 0.48),
                icon: Icons.keyboard_arrow_down_rounded,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                items: [
                  for (final (key, label) in scopeOptions)
                    DropdownMenuItem<String>(
                      value: key,
                      child: Text(label),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _viewScope = v);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRoleLegendItem(Color color, String label,
      {Color? secondaryColor}) {
    final isMerged = secondaryColor != null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: isMerged ? 8.0 : 7.0,
          height: isMerged ? 8.0 : 7.0,
          decoration: BoxDecoration(
            color: isMerged ? null : color,
            gradient: isMerged
                ? LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              stops: const [0.5, 0.5],
              colors: [color, secondaryColor],
            )
                : null,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: Colors.grey.shade600,
          ),
        ),
      ],
    );
  }

  /// 极轻量计算整页 42 天是否有我的/对方日程（bit 0 = 我，bit 1 = 对方），零 Map 分配与标签正则开销
  List<int> _computeMonthDotFlags(DateTime gridStart) {
    final flags = List<int>.filled(42, 0);
    final scope = _effectiveScope;

    void mark(List<ScheduleItem> rows, int bit) {
      for (final r in rows) {
        final src = (r["source"] ?? "todo").toString();
        if (src != "schedule") continue;

        final dStr = (r["date_str"] ?? "").toString();
        final note = (r["note"] ?? "").toString();
        final cat = (r["category"] ?? "schedule").toString();
        final origDate = _parseDate(dStr);

        if (origDate == null) {
          for (int i = 0; i < 42; i++) {
            if ((flags[i] & bit) != 0) continue;
            if (dStr == _fmtDate(gridStart.add(Duration(days: i)))) {
              flags[i] |= bit;
              break;
            }
          }
          continue;
        }

        final isRecurring = note.contains("[DAILY]") ||
            note.contains("[WEEKLY]") ||
            note.contains("[MONTHLY]") ||
            note.contains("[YEARLY]") ||
            note.contains("[CUSTOM:") ||
            cat == "birthday" ||
            cat == "anniversary";

        if (!isRecurring) {
          final diff = DateTime(origDate.year, origDate.month, origDate.day)
              .difference(DateTime(gridStart.year, gridStart.month, gridStart.day))
              .inDays;
          if (diff >= 0 && diff < 42) {
            flags[diff] |= bit;
          }
          continue;
        }

        for (int i = 0; i < 42; i++) {
          if ((flags[i] & bit) != 0) continue;
          final d = gridStart.add(Duration(days: i));
          if (_matchesScheduleDate(origDate, d, note, cat)) {
            flags[i] |= bit;
          }
        }
      }
    }

    if (scope == "mine" || scope == "both") mark(_effectiveMyRows, 1);
    if (scope == "partner" || scope == "both") mark(widget.partnerRows, 2);
    return flags;
  }

  Widget _buildMonthGridPage({
    required DateTime month,
    required bool isSundayStart,
    required String todayStr,
    required String selStr,
    required double cellWidth,
    required double cellHeight,
  }) {
    final firstDay = DateTime(month.year, month.month, 1);
    final leadingDays =
        isSundayStart ? (firstDay.weekday % 7) : (firstDay.weekday - 1);
    final gridStart = firstDay.subtract(Duration(days: leadingDays));
    final dotFlags = _computeMonthDotFlags(gridStart);

    int? selCol;
    int? selRow;
    for (int i = 0; i < 42; i++) {
      if (_fmtDate(gridStart.add(Duration(days: i))) == selStr) {
        selCol = i % 7;
        selRow = i ~/ 7;
        break;
      }
    }

    return RepaintBoundary(
      child: Stack(
        children: [
          if (selCol != null && selRow != null)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOutCubic,
              left: selCol * cellWidth + 2,
              top: selRow * cellHeight + 2,
              width: cellWidth - 4,
              height: cellHeight - 4,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    color: _themeBlue.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _themeBlue, width: 1.4),
                  ),
                ),
              ),
            ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int row = 0; row < 6; row++)
                Row(
                  children: [
                    for (int col = 0; col < 7; col++)
                      Builder(
                        builder: (_) {
                          final idx = row * 7 + col;
                          final d = gridStart.add(Duration(days: idx));
                          final dStr = _fmtDate(d);
                          final inMonth = d.month == month.month;
                          final isSel = dStr == selStr;
                          final isToday = dStr == todayStr;

                          final flag = dotFlags[idx];
                          final hasMine = (flag & 1) != 0;
                          final hasPartnerEv = (flag & 2) != 0;
                          final hasAny = flag != 0;
                          final isBoth = hasMine && hasPartnerEv;
                          final lunar = LunarCalendar.of(d);
                          final holiday = HolidayService.instance.getHoliday(d);

                          return SizedBox(
                            width: cellWidth,
                            height: cellHeight,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _selectDay(d),
                              child: Container(
                                margin: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  color: (!isSel && isToday)
                                      ? _themeBlue.withValues(alpha: 0.08)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                  border: (!isSel && isToday)
                                      ? Border.all(
                                          color: _themeBlue
                                              .withValues(alpha: 0.42),
                                          width: 1,
                                        )
                                      : null,
                                ),
                                child: Stack(
                                  children: [
                                    if (holiday != null)
                                      Positioned(
                                        top: 5,
                                        right: 6,
                                        child: Text(
                                          holiday.isOffDay ? "休" : "班",
                                          style: TextStyle(
                                            fontSize: 8.0,
                                            height: 1.0,
                                            fontWeight: FontWeight.w700,
                                            color: (holiday.isOffDay
                                                    ? const Color(0xFF10B981)
                                                    : const Color(0xFFEF4444))
                                                .withValues(
                                              alpha: inMonth ? 0.95 : 0.45,
                                            ),
                                          ),
                                        ),
                                      ),
                                    Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            "${d.day}",
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              height: 1.15,
                                              fontWeight: (isSel || isToday)
                                                  ? FontWeight.bold
                                                  : FontWeight.normal,
                                              color: isSel
                                                  ? _themeBlue
                                                  : (inMonth
                                                      ? (isToday
                                                          ? _themeBlue
                                                          : null)
                                                      : Colors.grey),
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            lunar.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.clip,
                                            style: TextStyle(
                                              fontSize: 8.5,
                                              height: 1.05,
                                              fontWeight: lunar.isHighlight
                                                  ? FontWeight.w600
                                                  : FontWeight.normal,
                                              color: lunar.isHighlight
                                                  ? _themeBlue.withValues(
                                                      alpha:
                                                          inMonth ? 0.92 : 0.42,
                                                    )
                                                  : Colors.grey.withValues(
                                                      alpha:
                                                          inMonth ? 0.85 : 0.42,
                                                    ),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          SizedBox(
                                            height: 5.5,
                                            child: hasAny
                                                ? Center(
                                                    child: Container(
                                                      width: isBoth ? 6.0 : 5.0,
                                                      height:
                                                          isBoth ? 6.0 : 5.0,
                                                      decoration: BoxDecoration(
                                                        shape: BoxShape.circle,
                                                        color: isBoth
                                                            ? null
                                                            : (hasMine
                                                                ? _myScheduleColor
                                                                : _partnerScheduleColor),
                                                        gradient: isBoth
                                                            ? const LinearGradient(
                                                                begin: Alignment
                                                                    .centerLeft,
                                                                end: Alignment
                                                                    .centerRight,
                                                                stops: [
                                                                  0.5,
                                                                  0.5,
                                                                ],
                                                                colors: [
                                                                  _myScheduleColor,
                                                                  _partnerScheduleColor,
                                                                ],
                                                              )
                                                            : null,
                                                      ),
                                                    ),
                                                  )
                                                : null,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 仿 HyperOS 日历的 3×4 全年迷你月历页（支持左右丝滑切年、点击任意月份缩放进入月视图）
  Widget _buildYearGridPage({
    required int year,
    required bool isSundayStart,
    required DateTime now,
    required bool isDark,
  }) {
    final weekShort = isSundayStart
        ? const ["日", "一", "二", "三", "四", "五", "六"]
        : const ["一", "二", "三", "四", "五", "六", "日"];
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);

    return LayoutBuilder(
      builder: (context, constraints) {
        const double mainSpacing = 4.0;
        const double crossSpacing = 6.0;
        final cellW = (constraints.maxWidth - crossSpacing * 2) / 3.0;
        final cellH = (constraints.maxHeight - mainSpacing * 3) / 4.0;
        final aspect = (cellW / cellH.clamp(40.0, 240.0)).clamp(0.55, 1.5);

        return GridView.builder(
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: mainSpacing,
            crossAxisSpacing: crossSpacing,
            childAspectRatio: aspect,
          ),
          itemCount: 12,
          itemBuilder: (ctx, idx) {
        final month = idx + 1;
        final isThisMonth = year == now.year && month == now.month;
        final isFocused =
            year == _focusedMonth.year && month == _focusedMonth.month;
        final firstDay = DateTime(year, month, 1);
        final daysInMonth = DateTime(year, month + 1, 0).day;
        final leading =
            isSundayStart ? (firstDay.weekday % 7) : (firstDay.weekday - 1);

        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _jumpToYearMonth(year, month, exitYearView: true),
            child: Container(
              padding: const EdgeInsets.fromLTRB(4, 3, 4, 2),
              decoration: BoxDecoration(
                color: isFocused
                    ? _themeBlue.withValues(alpha: isDark ? 0.14 : 0.07)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: isFocused
                    ? Border.all(
                        color: _themeBlue.withValues(alpha: 0.35),
                        width: 0.85,
                      )
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "$month月",
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.05,
                      fontWeight: FontWeight.w800,
                      color: isThisMonth ? _themeBlue : textColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  Row(
                    children: [
                      for (final w in weekShort)
                        Expanded(
                          child: Center(
                            child: Text(
                              w,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 6.8,
                                height: 1.0,
                                fontWeight: FontWeight.w600,
                                color: (w == "六" || w == "日")
                                    ? _themeBlue.withValues(alpha: 0.65)
                                    : textColor.withValues(alpha: 0.38),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 1),
                  Expanded(
                    child: Column(
                      children: [
                        for (int r = 0; r < 6; r++)
                          Expanded(
                            child: Row(
                              children: [
                                for (int c = 0; c < 7; c++)
                                  Expanded(
                                    child: Builder(
                                      builder: (_) {
                                        final cellIdx = r * 7 + c;
                                        final day = cellIdx - leading + 1;
                                        if (day < 1 || day > daysInMonth) {
                                          return const SizedBox.shrink();
                                        }
                                        final isTodayCell =
                                            isThisMonth && day == now.day;
                                        return Center(
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Container(
                                              width: 12,
                                              height: 12,
                                              alignment: Alignment.center,
                                              decoration: isTodayCell
                                                  ? const BoxDecoration(
                                                      color: _themeBlue,
                                                      shape: BoxShape.circle,
                                                    )
                                                  : null,
                                              child: Text(
                                                "$day",
                                                style: TextStyle(
                                                  fontSize: 7.8,
                                                  height: 1.0,
                                                  fontWeight: isTodayCell
                                                      ? FontWeight.w800
                                                      : FontWeight.w500,
                                                  color: isTodayCell
                                                      ? Colors.white
                                                      : textColor.withValues(
                                                          alpha: 0.78,
                                                        ),
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
          },
        );
      },
    );
  }

  Widget _buildCalendarCard() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isSundayStart = widget.settings.weekStartDay == 7;
    final now = DateTime.now();
    final todayStr = _fmtDate(now);
    final selStr = _fmtDate(_selectedDay);
    final hasPartner = AuthSpaceService.instance.hasPartner;

    final isViewingToday = _isYearView
        ? (_focusedMonth.year == now.year)
        : (_focusedMonth.year == now.year && _focusedMonth.month == now.month);

    final weekHeaders = isSundayStart
        ? const ["日", "一", "二", "三", "四", "五", "六"]
        : const ["一", "二", "三", "四", "五", "六", "日"];

    return GlassCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => _toggleYearView(),
                      onLongPress: _showYearMonthPicker,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _isYearView
                                  ? "${_focusedMonth.year}年"
                                  : "${_focusedMonth.year}年${_focusedMonth.month}月",
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(width: 2),
                            AnimatedRotation(
                              turns: _isYearView ? 0.5 : 0.0,
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                              child: Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 20,
                                color: (isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A))
                                    .withValues(alpha: 0.58),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // 远离本月/今年时柔和浮现的「今」快捷回跳胶囊
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                switchInCurve: Curves.easeOutBack,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => ScaleTransition(
                  scale: Tween<double>(begin: 0.72, end: 1.0).animate(anim),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                child: !isViewingToday
                    ? Padding(
                        key: const ValueKey<String>("today_pill"),
                        padding: const EdgeInsets.only(right: 6),
                        child: SpringPressWrapper(
                          pressedScale: 0.90,
                          onTap: _goToday,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: _themeBlue,
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: [
                                BoxShadow(
                                  color: _themeBlue.withValues(alpha: 0.30),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: const Text(
                              "今",
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(key: ValueKey<String>("no_today")),
              ),
              // 极简「年」全景入口按钮（点击弹出全屏 120fps 缩放年视图）
              SpringPressWrapper(
                pressedScale: 0.92,
                onTap: () => _toggleYearView(toYear: true),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: (isDark ? Colors.white : const Color(0xFF0F172A))
                        .withValues(alpha: isDark ? 0.08 : 0.06),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.calendar_view_month_rounded,
                        size: 14,
                        color: _themeBlue,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        "年视图",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.86)
                              : const Color(0xFF0F172A).withValues(alpha: 0.78),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // 月视图：原生 PageView 1:1 跟手左右滑动切月
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                for (final h in weekHeaders)
                  Expanded(
                    child: Center(
                      child: Text(
                        h,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: (h == "六" || h == "日")
                              ? _themeBlue.withValues(alpha: 0.85)
                              : Colors.grey.shade600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              HolidayService.instance.ensureYearLoaded(_focusedMonth.year);
              final cellWidth = constraints.maxWidth / 7.0;
              final cellHeight = cellWidth / 0.88;
              return SizedBox(
                height: cellHeight * 6.0,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _isPinching,
                  builder: (_, pinching, __) => PageView.builder(
                    controller: _monthPageCtrl,
                    physics: pinching
                        ? const NeverScrollableScrollPhysics()
                        : const BouncingScrollPhysics(),
                    itemCount: _totalMonths,
                    onPageChanged: (page) {
                      final nextMonth = _pageToMonth(page);
                      if (nextMonth != _focusedMonth) {
                        setState(() => _focusedMonth = nextMonth);
                      }
                    },
                    itemBuilder: (_, page) => _buildMonthGridPage(
                      month: _pageToMonth(page),
                      isSundayStart: isSundayStart,
                      todayStr: todayStr,
                      selStr: selStr,
                      cellWidth: cellWidth,
                      cellHeight: cellHeight,
                    ),
                  ),
                ),
              );
            },
          ),
          if (hasPartner) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _buildRoleLegendItem(_myScheduleColor, "$_myName的日程"),
                const SizedBox(width: 12),
                _buildRoleLegendItem(
                  _partnerScheduleColor,
                  "$_partnerName的日程",
                ),
                const SizedBox(width: 12),
                _buildRoleLegendItem(
                  _myScheduleColor,
                  "双方均有",
                  secondaryColor: _partnerScheduleColor,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _formatSelectedDayHeader(int count) {
    final nowYear = DateTime.now().year;
    final datePart = _selectedDay.year == nowYear
        ? "${_selectedDay.month}月${_selectedDay.day}日"
        : "${_selectedDay.year}年${_selectedDay.month}月${_selectedDay.day}日";
    final holiday = HolidayService.instance.getHoliday(_selectedDay);
    final lunar = LunarCalendar.of(_selectedDay);
    final extra = (holiday != null && holiday.name.isNotEmpty)
        ? holiday.name
        : (lunar.isHighlight ? lunar.label : "");
    if (extra.isNotEmpty) {
      return "$datePart · $extra · 共 $count 项安排";
    }
    return "$datePart · 共 $count 项安排";
  }

  Widget _buildDetailCard() {
    final dayEvents = _eventsForDay(_selectedDay);
    final dayKey = _fmtDate(_selectedDay);

    return GlassCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _formatSelectedDayHeader(dayEvents.length),
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const Divider(height: 16),
          if (dayEvents.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  "当日暂无安排，点击右下角 + 新建",
                  style: TextStyle(color: Colors.grey, fontSize: 13),
                ),
              ),
            )
          else
            Column(
              children: [
                for (int i = 0; i < dayEvents.length; i++)
                  Builder(
                    builder: (context) {
                      final ev = dayEvents[i];
                      final evId = ev["id"] as int;
                      final stableKeyId = _realToTempId[evId] ?? evId;
                      final isPartner = ev["_is_partner"] == true;
                      final roleColor = isPartner
                          ? _partnerScheduleColor
                          : _myScheduleColor;
                      final catLabel = (ev["_cat_label"] ?? "").toString();

                      return StaggeredEntrance(
                        key: ValueKey("ev-$stableKeyId"),
                        index: i,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Material(
                            color: Theme.of(context).brightness ==
                                Brightness.dark
                                ? Colors.white.withValues(alpha: 0.05)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(12),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _showScheduleDetailSheet(ev),
                              child: Padding(
                                padding:
                                const EdgeInsets.fromLTRB(10, 8, 4, 8),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 3.5,
                                      height: 32,
                                      margin: const EdgeInsets.only(right: 10),
                                      decoration: BoxDecoration(
                                        color: roleColor,
                                        borderRadius:
                                        BorderRadius.circular(999),
                                      ),
                                    ),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              if (catLabel.isNotEmpty) ...[
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 5,
                                                      vertical: 1),
                                                  margin: const EdgeInsets.only(
                                                      right: 6),
                                                  decoration: BoxDecoration(
                                                    color: _themeBlue
                                                        .withValues(
                                                        alpha: 0.12),
                                                    borderRadius:
                                                    BorderRadius.circular(
                                                        4),
                                                  ),
                                                  child: Text(
                                                    catLabel,
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                      FontWeight.w700,
                                                      color: _themeBlue,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                              Expanded(
                                                child: Text(
                                                  ev["title"] ?? "",
                                                  maxLines: 1,
                                                  overflow:
                                                  TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 14.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              if (isPartner &&
                                                  AuthSpaceService
                                                      .instance.hasPartner) ...[
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 6,
                                                      vertical: 1.5),
                                                  decoration: BoxDecoration(
                                                    color: roleColor.withValues(
                                                        alpha: 0.14),
                                                    borderRadius:
                                                    BorderRadius.circular(
                                                        5),
                                                  ),
                                                  child: Text(
                                                    _partnerName,
                                                    style: TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                      FontWeight.w700,
                                                      color: roleColor,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            [
                                              ev["time_range"] ?? "全天",
                                              if ((ev["_repeat_label"] ?? "")
                                                  .toString()
                                                  .isNotEmpty)
                                                ev["_repeat_label"],
                                              if ((ev["_remind_label"] ?? "")
                                                  .toString()
                                                  .isNotEmpty)
                                                ev["_remind_label"],
                                            ].join(" · "),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey.shade600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (!isPartner) ...[
                                      IconButton(
                                        tooltip: "编辑",
                                        visualDensity: VisualDensity.compact,
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                          minWidth: 34,
                                          minHeight: 34,
                                        ),
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 18,
                                          color: _themeBlue,
                                        ),
                                        onPressed: () =>
                                            _openEditor(editingRow: ev),
                                      ),
                                      IconButton(
                                        tooltip: "删除",
                                        visualDensity: VisualDensity.compact,
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                          minWidth: 34,
                                          minHeight: 34,
                                        ),
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          size: 18,
                                          color: Colors.redAccent,
                                        ),
                                        onPressed: () => _deleteSchedule(ev),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.settings,
        AuthSpaceService.instance,
        HolidayService.instance,
      ]),
      builder: (context, _) {
        final hasPartner = AuthSpaceService.instance.hasPartner;
        final screenSize = MediaQuery.sizeOf(context);
        final screenWidth = screenSize.width;
        final screenHeight = screenSize.height;
        final isWide = screenWidth >= 640 ||
            MediaQuery.orientationOf(context) == Orientation.landscape;
        final bottomInset = MediaQuery.paddingOf(context).bottom + 112;

        final scopeBar = AnimatedBuilder(
          animation: _yearMorphCtrl,
          builder: (_, child) {
            final t = _yearMorphCtrl.value;
            final slideT =
                Curves.easeInOutCubic.transform((t / 0.62).clamp(0.0, 1.0));
            final fade = 1.0 -
                Curves.easeOutQuad.transform((t / 0.56).clamp(0.0, 1.0));
            return Transform.translate(
              offset: Offset(0, -40.0 * slideT),
              child: FadeTransition(
                opacity: AlwaysStoppedAnimation<double>(fade.clamp(0.0, 1.0)),
                child: child,
              ),
            );
          },
          child: RepaintBoundary(child: _buildScopeSwitcher()),
        );

        // 复刻参考视频：月历网格本身往目标月份在 3×4 年视图中的方位缩放（1.0 <-> 0.44x）并位移落位
        final calendarCard = AnimatedBuilder(
          animation: _yearMorphCtrl,
          builder: (_, child) {
            final t = _yearMorphCtrl.value;
            final moveT =
                Curves.easeInOutCubic.transform((t / 0.72).clamp(0.0, 1.0));
            final fade = 1.0 -
                Curves.easeOutQuad.transform((t / 0.62).clamp(0.0, 1.0));
            final col = (_morphAnchorMonth - 1) % 3;
            final row = (_morphAnchorMonth - 1) ~/ 3;
            final dx = (col - 1) * (screenWidth * 0.30);
            final dy = (-0.12 + row * 0.19) * screenHeight;
            final scale = 1.0 - 0.56 * moveT;
            return Transform.translate(
              offset: Offset(dx * moveT, dy * moveT),
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.center,
                child: FadeTransition(
                  opacity: AlwaysStoppedAnimation<double>(fade.clamp(0.0, 1.0)),
                  child: child,
                ),
              ),
            );
          },
          child: RepaintBoundary(
            child: StaggeredEntrance(index: 1, child: _buildCalendarCard()),
          ),
        );

        // 复刻参考视频：下方日程详情卡片向下滑退淡出 / 从下方上浮渐显
        final detailCard = AnimatedBuilder(
          animation: _yearMorphCtrl,
          builder: (_, child) {
            final t = _yearMorphCtrl.value;
            final slideT =
                Curves.easeInOutCubic.transform((t / 0.68).clamp(0.0, 1.0));
            return Transform.translate(
              offset: Offset(0, 52.0 * slideT),
              child: FadeTransition(
                opacity: AlwaysStoppedAnimation<double>(
                    (1.0 - slideT).clamp(0.0, 1.0)),
                child: child,
              ),
            );
          },
          child: RepaintBoundary(
            child: StaggeredEntrance(index: 2, child: _buildDetailCard()),
          ),
        );

        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _handlePinchPointerDown,
          onPointerMove: _handlePinchPointerMove,
          onPointerUp: _handlePinchPointerEnd,
          onPointerCancel: _handlePinchPointerEnd,
          child: Stack(
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: _onScrollNotification,
                child: isWide
                    ? SingleChildScrollView(
                        controller: _scrollCtrl,
                        physics: const ClampingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(16, 12, 16, bottomInset),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (hasPartner) ...[
                              scopeBar,
                              const SizedBox(height: 12),
                            ],
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(flex: 3, child: calendarCard),
                                const SizedBox(width: 14),
                                Expanded(flex: 2, child: detailCard),
                              ],
                            ),
                          ],
                        ),
                      )
                    : ListView(
                        controller: _scrollCtrl,
                        padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset),
                        children: [
                          if (hasPartner) ...[
                            scopeBar,
                            const SizedBox(height: 12),
                          ],
                          calendarCard,
                          const SizedBox(height: 12),
                          detailCard,
                        ],
                      ),
              ),
              // 右下角新建悬浮按钮（避开底部毛玻璃导航栏）
              Positioned(
                right: 20,
                bottom: MediaQuery.paddingOf(context).bottom + 92,
                child: AnimatedBuilder(
                  animation: _yearMorphCtrl,
                  builder: (_, child) {
                    final t = _yearMorphCtrl.value;
                    final fade = 1.0 -
                        Curves.easeOutQuad
                            .transform((t / 0.56).clamp(0.0, 1.0));
                    return Transform.translate(
                      offset: Offset(0, 28.0 * (1.0 - fade)),
                      child: FadeTransition(
                        opacity:
                            AlwaysStoppedAnimation<double>(fade.clamp(0.0, 1.0)),
                        child: child,
                      ),
                    );
                  },
                  child: RepaintBoundary(
                    child: FloatingActionButton(
                      heroTag: "schedule_add_fab",
                      backgroundColor: _themeBlue,
                      foregroundColor: Colors.white,
                      elevation: 4,
                      shape: const CircleBorder(),
                      onPressed: () => _openEditor(),
                      child: const Icon(Icons.add_rounded, size: 28),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 路由动画进度与底层 _yearMorphCtrl 帧级同步桥接器
class _YearMorphRouteSync extends StatefulWidget {
  final Animation<double> animation;
  final double startMorph;
  final ValueChanged<double> onProgress;
  final Widget child;

  const _YearMorphRouteSync({
    required this.animation,
    required this.startMorph,
    required this.onProgress,
    required this.child,
  });

  @override
  State<_YearMorphRouteSync> createState() => _YearMorphRouteSyncState();
}

class _YearMorphRouteSyncState extends State<_YearMorphRouteSync> {
  @override
  void initState() {
    super.initState();
    widget.animation.addListener(_sync);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  @override
  void didUpdateWidget(covariant _YearMorphRouteSync oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeListener(_sync);
      widget.animation.addListener(_sync);
    }
  }

  @override
  void dispose() {
    widget.animation.removeListener(_sync);
    super.dispose();
  }

  void _sync() {
    final a = widget.animation;
    final bool reversing = a.status == AnimationStatus.reverse ||
        a.status == AnimationStatus.dismissed;
    final double v = reversing
        ? a.value
        : (widget.startMorph + (1.0 - widget.startMorph) * a.value);
    widget.onProgress(v.clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 全屏 120fps 年视图页（仿 HyperOS 日历：大字号年份 + 疏朗 3×4 全年画布绘制 + 左右滑动切年 + 浮现「今」按钮）
class _FullScreenYearViewPage extends StatefulWidget {
  final int initialYear;
  final int selectedMonth;
  final int minYear;
  final int maxYear;
  final bool isSundayStart;
  final bool isDark;
  final Color themeBlue;
  final ValueListenable<double> morphProgress;
  final int Function() anchorMonthGetter;
  final void Function(int year, int month) onPickMonth;

  const _FullScreenYearViewPage({
    required this.initialYear,
    required this.selectedMonth,
    required this.minYear,
    required this.maxYear,
    required this.isSundayStart,
    required this.isDark,
    required this.themeBlue,
    required this.morphProgress,
    required this.anchorMonthGetter,
    required this.onPickMonth,
  });

  @override
  State<_FullScreenYearViewPage> createState() =>
      _FullScreenYearViewPageState();
}

class _FullScreenYearViewPageState extends State<_FullScreenYearViewPage> {
  late final PageController _pageCtrl;
  late int _currentYear;
  bool _picked = false;
  final Map<int, Offset> _monthTapDownPos = {};
  final GlobalKey _yearGridKey = GlobalKey();

  int get _yearCount => widget.maxYear - widget.minYear + 1;

  @override
  void initState() {
    super.initState();
    _currentYear = widget.initialYear.clamp(widget.minYear, widget.maxYear);
    _pageCtrl = PageController(initialPage: _currentYear - widget.minYear);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  void _handleYearGridTapUp(PointerUpEvent e) {
    final down = _monthTapDownPos.remove(e.pointer);
    if (down == null || _picked) return;
    if ((e.position - down).distance >= 24.0) return;

    final box =
        _yearGridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;

    const double padLeft = 18.0;
    const double padTop = 6.0;
    const double padRight = 18.0;
    const double padBottom = 28.0;
    const double colGap = 18.0;
    const double rowGap = 20.0;

    final origin = box.localToGlobal(Offset.zero);
    final innerW = box.size.width - padLeft - padRight;
    final innerH = box.size.height - padTop - padBottom;
    if (innerW <= 0 || innerH <= 0) return;

    final localX = e.position.dx - origin.dx - padLeft;
    final localY = e.position.dy - origin.dy - padTop;
    if (localX < -8 ||
        localX > innerW + 8 ||
        localY < -8 ||
        localY > innerH + 8) {
      return;
    }

    final cellW = (innerW - colGap * 2) / 3.0;
    final cellH = (innerH - rowGap * 3) / 4.0;
    final col = (localX / (cellW + colGap)).floor().clamp(0, 2);
    final row = (localY / (cellH + rowGap)).floor().clamp(0, 3);
    final month = row * 3 + col + 1;

    final page = _pageCtrl.hasClients
        ? (_pageCtrl.page?.round() ?? (_currentYear - widget.minYear))
        : (_currentYear - widget.minYear);
    final year = (widget.minYear + page).clamp(widget.minYear, widget.maxYear);

    _picked = true;
    widget.onPickMonth(year, month);
  }

  void _jumpToThisYear() {
    final nowYear = DateTime.now().year.clamp(widget.minYear, widget.maxYear);
    final targetPage = nowYear - widget.minYear;
    final currentPage = _pageCtrl.page?.round() ?? targetPage;
    if ((currentPage - targetPage).abs() <= 3) {
      _pageCtrl.animateToPage(
        targetPage,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } else {
      _pageCtrl.jumpToPage(targetPage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final now = DateTime.now();
    final isThisYear = _currentYear == now.year;
    final bgColor = isDark ? const Color(0xFF0F172A) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // 纯色背景遮罩：随统一进度 t 平滑遮盖/让出主界面顶栏与底部导航栏
          Positioned.fill(
            child: ValueListenableBuilder<double>(
              valueListenable: widget.morphProgress,
              builder: (_, t, __) {
                final bgAlpha = Curves.easeInOutQuad
                    .transform(((t - 0.12) / 0.56).clamp(0.0, 1.0));
                return ColoredBox(
                  color: bgColor.withValues(alpha: bgAlpha),
                );
              },
            ),
          ),
          // 3×4 年视图整体以锚点月份为中心缩放（1.78x <-> 1.0x）与淡入淡出，与底层月历展开/收拢无缝镜像接力
          SafeArea(
            child: ValueListenableBuilder<double>(
              valueListenable: widget.morphProgress,
              builder: (_, t, child) {
                final yT = Curves.easeOutCubic
                    .transform(((t - 0.32) / 0.68).clamp(0.0, 1.0));
                if (yT <= 0.001) return const SizedBox.shrink();
                final anchor = _SchedulePageState._alignmentForMonth(
                  widget.anchorMonthGetter(),
                );
                final scale = 1.78 - 0.78 * yT;
                return Transform.scale(
                  scale: scale,
                  alignment: anchor,
                  child: FadeTransition(
                    opacity: AlwaysStoppedAnimation<double>(yT.clamp(0.0, 1.0)),
                    child: child,
                  ),
                );
              },
              child: RepaintBoundary(
                child: Stack(
                  children: [
                    Column(
                      children: [
                        // 顶部极简大号年份栏（对齐参考图，无多余装饰）
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
                          child: Row(
                            children: [
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 180),
                                transitionBuilder: (child, anim) =>
                                    FadeTransition(opacity: anim, child: child),
                                child: Text(
                                  "$_currentYear",
                                  key: ValueKey<int>(_currentYear),
                                  style: TextStyle(
                                    fontSize: 34,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.8,
                                    color: textColor,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              const Spacer(),
                              Material(
                                color: (isDark ? Colors.white : textColor)
                                    .withValues(alpha: isDark ? 0.08 : 0.05),
                                shape: const CircleBorder(),
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: () {
                                    Navigator.of(context).pop();
                                  },
                                  child: SizedBox(
                                    width: 36,
                                    height: 36,
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 20,
                                      color: textColor.withValues(alpha: 0.72),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // 全屏无边框 3×4 疏朗画布年视图（外层 Listener 绕过 PageView 惯性吞点击）
                        Expanded(
                          child: Listener(
                            key: _yearGridKey,
                            behavior: HitTestBehavior.translucent,
                            onPointerDown: (e) {
                              _monthTapDownPos[e.pointer] = e.position;
                            },
                            onPointerCancel: (e) {
                              _monthTapDownPos.remove(e.pointer);
                            },
                            onPointerUp: _handleYearGridTapUp,
                            child: PageView.builder(
                              controller: _pageCtrl,
                              physics: const PageScrollPhysics(
                                parent: ClampingScrollPhysics(),
                              ),
                              itemCount: _yearCount,
                              onPageChanged: (page) {
                                setState(
                                    () => _currentYear = widget.minYear + page);
                              },
                              itemBuilder: (_, page) {
                                final year = widget.minYear + page;
                                return RepaintBoundary(
                                  child: Padding(
                                    padding:
                                        const EdgeInsets.fromLTRB(18, 6, 18, 28),
                                    child: LayoutBuilder(
                                      builder: (_, constraints) {
                                        const double colGap = 18.0;
                                        const double rowGap = 20.0;
                                        final cellW =
                                            (constraints.maxWidth - colGap * 2) /
                                                3.0;
                                        final cellH = (constraints.maxHeight -
                                                rowGap * 3) /
                                            4.0;
                                        final aspect =
                                            (cellW / cellH.clamp(90.0, 360.0));

                                        return GridView.builder(
                                          physics:
                                              const NeverScrollableScrollPhysics(),
                                          gridDelegate:
                                              SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: 3,
                                            crossAxisSpacing: colGap,
                                            mainAxisSpacing: rowGap,
                                            childAspectRatio: aspect,
                                          ),
                                          itemCount: 12,
                                          itemBuilder: (_, idx) {
                                            final month = idx + 1;
                                            final isCurrentMonth =
                                                year == now.year &&
                                                    month == now.month;
                                            return CustomPaint(
                                              painter: _MiniMonthPainter(
                                                year: year,
                                                month: month,
                                                today: now,
                                                isCurrentMonth: isCurrentMonth,
                                                isSundayStart:
                                                    widget.isSundayStart,
                                                isDark: isDark,
                                                accent: widget.themeBlue,
                                              ),
                                            );
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                    // 底部居中的「今」悬浮回跳按钮
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 22,
                      child: IgnorePointer(
                        ignoring: isThisYear,
                        child: Center(
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 220),
                            opacity: isThisYear ? 0.0 : 1.0,
                            child: AnimatedScale(
                              duration: const Duration(milliseconds: 260),
                              curve: Curves.easeOutBack,
                              scale: isThisYear ? 0.72 : 1.0,
                              child: GestureDetector(
                                onTap: _jumpToThisYear,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: widget.themeBlue,
                                    borderRadius: BorderRadius.circular(999),
                                    boxShadow: [
                                      BoxShadow(
                                        color: widget.themeBlue
                                            .withValues(alpha: 0.36),
                                        blurRadius: 16,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  child: const Text(
                                    "今",
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单月份极速 CustomPainter（替代 42 个 Text Widget，确保年视图滑动锁满帧率、零溢出）
class _MiniMonthPainter extends CustomPainter {
  final int year;
  final int month;
  final DateTime today;
  final bool isCurrentMonth;
  final bool isSundayStart;
  final bool isDark;
  final Color accent;

  _MiniMonthPainter({
    required this.year,
    required this.month,
    required this.today,
    required this.isCurrentMonth,
    required this.isSundayStart,
    required this.isDark,
    required this.accent,
  });

  static final Map<String, TextPainter> _textCache = {};

  static TextPainter _cachedPainter({
    required String text,
    required double fontSize,
    required FontWeight fontWeight,
    required Color color,
    bool tabular = false,
  }) {
    final key =
        '$text|$fontSize|${fontWeight.index}|${color.toARGB32()}|${tabular ? 1 : 0}';
    final cached = _textCache[key];
    if (cached != null) return cached;
    if (_textCache.length > 512) {
      _textCache.clear();
    }
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: fontWeight,
          color: color,
          fontFeatures:
              tabular ? const [FontFeature.tabularFigures()] : null,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    _textCache[key] = tp;
    return tp;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
    final weekendColor =
        isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
    final weekColor = textColor.withValues(alpha: 0.72);
    final dayColor = textColor.withValues(alpha: 0.86);

    final monthPainter = _cachedPainter(
      text: "$month月",
      fontSize: 19,
      fontWeight: FontWeight.w700,
      color: isCurrentMonth ? accent : textColor,
      tabular: true,
    );
    monthPainter.paint(canvas, const Offset(1, 0));

    final weekTop = monthPainter.height + 9;
    final colW = size.width / 7.0;
    final weekLabels = isSundayStart
        ? const ["日", "一", "二", "三", "四", "五", "六"]
        : const ["一", "二", "三", "四", "五", "六", "日"];

    for (int i = 0; i < 7; i++) {
      final wp = _cachedPainter(
        text: weekLabels[i],
        fontSize: 9.2,
        fontWeight: FontWeight.w500,
        color: weekColor,
      );
      wp.paint(
        canvas,
        Offset(i * colW + (colW - wp.width) / 2, weekTop),
      );
    }

    final gridTop = weekTop + 17.0;
    final gridH = (size.height - gridTop).clamp(60.0, 260.0);
    final rowH = gridH / 6.0;
    final firstDay = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final leading =
        isSundayStart ? (firstDay.weekday % 7) : (firstDay.weekday - 1);
    final dayFontSize = ((rowH * 0.56).clamp(9.0, 11.4) * 2).round() / 2.0;
    final todayPaint = Paint()..color = accent;

    for (int day = 1; day <= daysInMonth; day++) {
      final idx = leading + day - 1;
      final r = idx ~/ 7;
      final c = idx % 7;
      final cx = c * colW + colW / 2;
      final cy = gridTop + r * rowH + rowH / 2;
      final isToday = isCurrentMonth && day == today.day;
      final isWeekend = weekLabels[c] == "六" || weekLabels[c] == "日";

      if (isToday) {
        final rect = Rect.fromCenter(
          center: Offset(cx, cy),
          width: (colW * 0.94).clamp(13.0, 18.0),
          height: (rowH * 0.86).clamp(13.0, 18.0),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(4)),
          todayPaint,
        );
      }

      final dp = _cachedPainter(
        text: "$day",
        fontSize: dayFontSize,
        fontWeight: isToday ? FontWeight.w800 : FontWeight.w500,
        color: isToday
            ? Colors.white
            : (isWeekend ? weekendColor : dayColor),
        tabular: true,
      );
      dp.paint(canvas, Offset(cx - dp.width / 2, cy - dp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _MiniMonthPainter old) =>
      old.year != year ||
      old.month != month ||
      old.isSundayStart != isSundayStart ||
      old.isDark != isDark ||
      old.isCurrentMonth != isCurrentMonth;
}
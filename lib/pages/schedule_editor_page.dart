import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/haptic_engine.dart';
import '../widgets/golden_toast.dart';

class ScheduleEditorResult {
  final String title;
  final String dateStr;
  final String timeRange;
  final String category;
  final String note;

  const ScheduleEditorResult({
    required this.title,
    required this.dateStr,
    required this.timeRange,
    required this.category,
    required this.note,
  });
}

class ScheduleEditorPage extends StatefulWidget {
  final Map<String, dynamic>? editingRow;
  final DateTime initialDate;
  final int defaultRemindMins;

  const ScheduleEditorPage({
    super.key,
    this.editingRow,
    required this.initialDate,
    this.defaultRemindMins = 15,
  });

  @override
  State<ScheduleEditorPage> createState() => _ScheduleEditorPageState();
}

class _ScheduleEditorPageState extends State<ScheduleEditorPage> {
  static const Color _accentBlue = Color(0xFF0284C7);

  static const _categories = [
    ("schedule", "日程"),
    ("birthday", "生日"),
    ("anniversary", "纪念日"),
    ("countdown", "倒数日"),
  ];

  late final TextEditingController _titleCtrl;
  late final TextEditingController _locationCtrl;
  late final TextEditingController _remarkCtrl;

  String _category = "schedule";
  bool _isAllDay = false;
  late DateTime _startDate;
  late DateTime _endDate;
  TimeOfDay _startTime = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay _endTime = const TimeOfDay(hour: 10, minute: 0);

  // "none" | "daily" | "weekly" | "monthly" | "yearly" | "custom"
  String _repeatType = "none";
  int _customInterval = 2;
  String _customUnit = "day"; // "day" | "week" | "month" | "year"

  // "never" | "date" | "count"
  String _repeatEndType = "never";
  late DateTime _repeatUntilDate;
  int _repeatCount = 5;

  // 提醒（提前分钟数列表，空表示无提醒）
  List<int> _remindMinsList = [];
  bool _alarmEnabled = false;

  bool get _isEditing => widget.editingRow != null;
  int get _categoryIndex {
    final idx = _categories.indexWhere((e) => e.$1 == _category);
    return idx < 0 ? 0 : idx;
  }

  @override
  void initState() {
    super.initState();
    final row = widget.editingRow;
    final baseDate = DateTime(
      widget.initialDate.year,
      widget.initialDate.month,
      widget.initialDate.day,
    );

    _startDate = baseDate;
    _endDate = baseDate;
    _repeatUntilDate = baseDate.add(const Duration(days: 30));

    if (row != null) {
      final rawTitle = (row["title"] ?? "").toString();
      final rawDate = (row["date_str"] ?? "").toString();
      final rawRange = (row["time_range"] ?? "全天").toString();
      final rawCat = (row["category"] ?? "schedule").toString();
      final rawNote = (row["note"] ?? "").toString();

      _titleCtrl = TextEditingController(text: rawTitle);
      _category = _normalizeCategory(rawCat);

      final parsedStart = _parseDate(rawDate) ?? baseDate;
      _startDate = parsedStart;
      _endDate = parsedStart;
      _repeatUntilDate = parsedStart.add(const Duration(days: 30));

      final range = _parseTimeRange(rawRange);
      _isAllDay = !range.isTimed;
      _startTime = range.start;
      _endTime = range.end;

      _parseTagsFromNote(rawNote, rawCat);
      _locationCtrl = TextEditingController(text: _extractLocation(rawNote));
      _remarkCtrl = TextEditingController(text: _stripTags(rawNote));
    } else {
      _titleCtrl = TextEditingController();
      _locationCtrl = TextEditingController();
      _remarkCtrl = TextEditingController();
      _remindMinsList =
      widget.defaultRemindMins >= 0 ? [widget.defaultRemindMins] : [];
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _locationCtrl.dispose();
    _remarkCtrl.dispose();
    super.dispose();
  }

  String _normalizeCategory(String raw) {
    switch (raw) {
      case "birthday":
      case "anniversary":
      case "countdown":
      case "schedule":
        return raw;
      case "life":
        return "anniversary";
      default:
        return "schedule";
    }
  }

  String _fmtDateSlash(DateTime d) =>
      "${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}";

  String _fmtDateIso(DateTime d) =>
      "${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";

  String _fmtTime(TimeOfDay t) =>
      "${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}";

  int _toMinutes(TimeOfDay t) => t.hour * 60 + t.minute;

  DateTime? _parseDate(String dStr) {
    final parts = dStr.split("-");
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  TimeOfDay? _parseTimeOfDay(String raw) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(raw.trim());
    if (m == null) return null;
    final h = int.tryParse(m.group(1) ?? "");
    final min = int.tryParse(m.group(2) ?? "");
    if (h == null || min == null || h < 0 || h > 23 || min < 0 || min > 59) {
      return null;
    }
    return TimeOfDay(hour: h, minute: min);
  }

  ({bool isTimed, TimeOfDay start, TimeOfDay end}) _parseTimeRange(String raw) {
    final text = raw.trim();
    if (text.isEmpty || text == "全天") {
      return (
      isTimed: false,
      start: const TimeOfDay(hour: 9, minute: 0),
      end: const TimeOfDay(hour: 10, minute: 0),
      );
    }
    final parts = text.split(RegExp(r'\s*[-–~至]\s*'));
    final s = parts.isNotEmpty ? _parseTimeOfDay(parts[0]) : null;
    final e = parts.length > 1 ? _parseTimeOfDay(parts[1]) : null;
    if (s != null) {
      final fallbackMins = _toMinutes(s) + 60;
      final fallbackEnd = fallbackMins >= 24 * 60
          ? const TimeOfDay(hour: 23, minute: 59)
          : TimeOfDay(hour: fallbackMins ~/ 60, minute: fallbackMins % 60);
      return (isTimed: true, start: s, end: e ?? fallbackEnd);
    }
    return (
    isTimed: false,
    start: const TimeOfDay(hour: 9, minute: 0),
    end: const TimeOfDay(hour: 10, minute: 0),
    );
  }

  void _parseTagsFromNote(String note, String rawCat) {
    if (note.contains("[DAILY]")) {
      _repeatType = "daily";
    } else if (note.contains("[WEEKLY]")) {
      _repeatType = "weekly";
    } else if (note.contains("[MONTHLY]")) {
      _repeatType = "monthly";
    } else if (note.contains("[YEARLY]") || rawCat == "life") {
      _repeatType = "yearly";
    } else {
      final cm = RegExp(r'\[CUSTOM:(\d+):(day|week|month|year)\]')
          .firstMatch(note);
      if (cm != null) {
        _repeatType = "custom";
        _customInterval = (int.tryParse(cm.group(1) ?? "2") ?? 2).clamp(1, 365);
        _customUnit = cm.group(2) ?? "day";
      }
    }

    final untilMatch =
    RegExp(r'\[UNTIL:(\d{4}-\d{2}-\d{2})\]').firstMatch(note);
    final countMatch = RegExp(r'\[COUNT:(\d+)\]').firstMatch(note);
    if (untilMatch != null) {
      final d = _parseDate(untilMatch.group(1) ?? "");
      if (d != null) {
        _repeatEndType = "date";
        _repeatUntilDate = d;
      }
    } else if (countMatch != null) {
      final c = int.tryParse(countMatch.group(1) ?? "");
      if (c != null && c >= 1) {
        _repeatEndType = "count";
        _repeatCount = c.clamp(1, 999);
      }
    }

    final remindMatches = RegExp(r'\[REMIND:(\d+)\]').allMatches(note);
    _remindMinsList = remindMatches
        .map((m) => int.tryParse(m.group(1) ?? ""))
        .whereType<int>()
        .toSet()
        .toList()
      ..sort();

    _alarmEnabled = note.contains("[ALARM]");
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

  String _buildNote() {
    final parts = <String>[];
    if (_category == "birthday" || _category == "anniversary") {
      if (_repeatType == "none") {
        parts.add("[YEARLY]");
      }
    }
    if (_repeatType != "none") {
      switch (_repeatType) {
        case "daily":
          parts.add("[DAILY]");
          break;
        case "weekly":
          parts.add("[WEEKLY]");
          break;
        case "monthly":
          parts.add("[MONTHLY]");
          break;
        case "yearly":
          parts.add("[YEARLY]");
          break;
        case "custom":
          parts.add("[CUSTOM:$_customInterval:$_customUnit]");
          break;
      }
      if (_repeatEndType == "date") {
        parts.add("[UNTIL:${_fmtDateIso(_repeatUntilDate)}]");
      } else if (_repeatEndType == "count") {
        parts.add("[COUNT:$_repeatCount]");
      }
    }

    for (final mins in _remindMinsList) {
      parts.add("[REMIND:$mins]");
    }
    if (_alarmEnabled) {
      parts.add("[ALARM]");
    }

    final loc = _locationCtrl.text.trim();
    if (loc.isNotEmpty) {
      parts.add("[LOC:$loc]");
    }
    final remark = _remarkCtrl.text.trim();
    if (remark.isNotEmpty) {
      parts.add(remark);
    }
    return parts.join(" ");
  }

  String _repeatSummary() {
    switch (_repeatType) {
      case "daily":
        return "每天";
      case "weekly":
        return "每周";
      case "monthly":
        return "每月";
      case "yearly":
        return "每年";
      case "custom":
        final u = switch (_customUnit) {
          "week" => "周",
          "month" => "个月",
          "year" => "年",
          _ => "天",
        };
        return "每$_customInterval$u";
      default:
        return "永不";
    }
  }

  String _repeatEndSummary() {
    switch (_repeatEndType) {
      case "date":
        return _fmtDateSlash(_repeatUntilDate);
      case "count":
        return "$_repeatCount 次";
      default:
        return "永不";
    }
  }

  String _remindSummary() {
    if (_remindMinsList.isEmpty) return "无";
    return _remindMinsList.map(_formatRemindOption).join("、");
  }

  String _formatRemindOption(int mins) {
    if (mins == 0) return "准时";
    if (mins < 60) return "提前$mins分钟";
    if (mins == 60) return "提前1小时";
    if (mins == 120) return "提前2小时";
    if (mins == 1440) return "提前1天";
    return "提前$mins分钟";
  }

  // ==================== 底部滚轮选择器 ====================

  Future<DateTime?> _showDateWheelPicker({
    required String title,
    required DateTime initial,
    int minYear = 2000,
    int maxYear = 2040,
  }) async {
    int year = initial.year.clamp(minYear, maxYear);
    int month = initial.month;
    int day = initial.day;

    final yearCtrl = FixedExtentScrollController(initialItem: year - minYear);
    final monthCtrl = FixedExtentScrollController(initialItem: month - 1);
    final initDays = DateTime(year, month + 1, 0).day;
    final dayCtrl = FixedExtentScrollController(
      initialItem: (day - 1).clamp(0, initDays - 1),
    );

    final result = await showModalBottomSheet<DateTime>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
        final highlightBg = isDark
            ? Colors.white.withValues(alpha: 0.09)
            : const Color(0xFFF1F5F9);

        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final daysCount = DateTime(year, month + 1, 0).day;
            if (day > daysCount) {
              day = daysCount;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (dayCtrl.hasClients) {
                  dayCtrl.jumpToItem(daysCount - 1);
                }
              });
            }

            return Container(
              height: 310,
              decoration: BoxDecoration(
                color: bg,
                borderRadius:
                const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 16, bottom: 8),
                    child: Text(
                      title,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  Expanded(
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(
                          height: 40,
                          margin: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            color: highlightBg,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              Expanded(
                                child: CupertinoPicker(
                                  scrollController: yearCtrl,
                                  itemExtent: 40,
                                  selectionOverlay: const SizedBox.shrink(),
                                  onSelectedItemChanged: (i) {
                                    setModalState(() => year = minYear + i);
                                  },
                                  children: [
                                    for (int y = minYear; y <= maxYear; y++)
                                      Center(child: Text("$y年")),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: CupertinoPicker(
                                  scrollController: monthCtrl,
                                  itemExtent: 40,
                                  selectionOverlay: const SizedBox.shrink(),
                                  onSelectedItemChanged: (i) {
                                    setModalState(() => month = i + 1);
                                  },
                                  children: [
                                    for (int m = 1; m <= 12; m++)
                                      Center(child: Text("$m月")),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: CupertinoPicker(
                                  scrollController: dayCtrl,
                                  itemExtent: 40,
                                  selectionOverlay: const SizedBox.shrink(),
                                  onSelectedItemChanged: (i) {
                                    day = i + 1;
                                  },
                                  children: [
                                    for (int d = 1; d <= daysCount; d++)
                                      Center(child: Text("$d日")),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  _wheelActions(
                    ctx,
                    onConfirm: () =>
                        Navigator.pop(ctx, DateTime(year, month, day)),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    yearCtrl.dispose();
    monthCtrl.dispose();
    dayCtrl.dispose();
    return result;
  }

  Future<TimeOfDay?> _showTimeWheelPicker({
    required String title,
    required TimeOfDay initial,
  }) async {
    int hour = initial.hour;
    int minute = initial.minute;

    final hourCtrl = FixedExtentScrollController(initialItem: hour);
    final minCtrl = FixedExtentScrollController(initialItem: minute);

    final result = await showModalBottomSheet<TimeOfDay>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
        final highlightBg = isDark
            ? Colors.white.withValues(alpha: 0.09)
            : const Color(0xFFF1F5F9);

        return Container(
          height: 300,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 8),
                child: Text(
                  title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      height: 40,
                      margin: const EdgeInsets.symmetric(horizontal: 24),
                      decoration: BoxDecoration(
                        color: highlightBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    const IgnorePointer(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: 2),
                        child: Text(
                          ":",
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Row(
                        children: [
                          Expanded(
                            child: CupertinoPicker(
                              scrollController: hourCtrl,
                              itemExtent: 40,
                              selectionOverlay: const SizedBox.shrink(),
                              onSelectedItemChanged: (i) => hour = i,
                              children: [
                                for (int h = 0; h < 24; h++)
                                  Center(
                                    child: Text(
                                      h.toString().padLeft(2, '0'),
                                      style: const TextStyle(
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: CupertinoPicker(
                              scrollController: minCtrl,
                              itemExtent: 40,
                              selectionOverlay: const SizedBox.shrink(),
                              onSelectedItemChanged: (i) => minute = i,
                              children: [
                                for (int m = 0; m < 60; m++)
                                  Center(
                                    child: Text(
                                      m.toString().padLeft(2, '0'),
                                      style: const TextStyle(
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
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
              _wheelActions(
                ctx,
                onConfirm: () =>
                    Navigator.pop(ctx, TimeOfDay(hour: hour, minute: minute)),
              ),
            ],
          ),
        );
      },
    );

    hourCtrl.dispose();
    minCtrl.dispose();
    return result;
  }

  Future<int?> _showNumberWheelPicker({
    required String title,
    required int initial,
    required int min,
    required int max,
    required String unit,
  }) async {
    int selected = initial.clamp(min, max);
    final ctrl = FixedExtentScrollController(initialItem: selected - min);

    final result = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
        final highlightBg = isDark
            ? Colors.white.withValues(alpha: 0.09)
            : const Color(0xFFF1F5F9);

        return Container(
          height: 290,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 8),
                child: Text(
                  title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      height: 40,
                      margin: const EdgeInsets.symmetric(horizontal: 24),
                      decoration: BoxDecoration(
                        color: highlightBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    CupertinoPicker(
                      scrollController: ctrl,
                      itemExtent: 40,
                      selectionOverlay: const SizedBox.shrink(),
                      onSelectedItemChanged: (i) => selected = min + i,
                      children: [
                        for (int n = min; n <= max; n++)
                          Center(child: Text("$n $unit")),
                      ],
                    ),
                  ],
                ),
              ),
              _wheelActions(
                ctx,
                onConfirm: () => Navigator.pop(ctx, selected),
              ),
            ],
          ),
        );
      },
    );

    ctrl.dispose();
    return result;
  }

  Widget _wheelActions(BuildContext ctx, {required VoidCallback onConfirm}) {
    final isDark = Theme.of(ctx).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 8, 20, MediaQuery.paddingOf(ctx).bottom + 16),
      child: Row(
        children: [
          Expanded(
            child: FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : const Color(0xFFF1F5F9),
                minimumSize: const Size.fromHeight(44),
              ),
              onPressed: () => Navigator.pop(ctx),
              child: const Text("取消"),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _accentBlue,
                minimumSize: const Size.fromHeight(44),
              ),
              onPressed: onConfirm,
              child: const Text("确定"),
            ),
          ),
        ],
      ),
    );
  }

  // ==================== 重复 / 结束重复 / 提醒 二级页 ====================

  Future<void> _openRepeatPicker() async {
    unawaited(HapticEngine.instance.mechanicalTick());
    final res = await Navigator.of(context)
        .push<({String type, int interval, String unit})>(
      MaterialPageRoute(
        builder: (_) => _RepeatPickerPage(
          initialType: _repeatType,
          initialInterval: _customInterval,
          initialUnit: _customUnit,
        ),
      ),
    );
    if (res != null && mounted) {
      setState(() {
        _repeatType = res.type;
        _customInterval = res.interval;
        _customUnit = res.unit;
      });
    }
  }

  Future<void> _openRepeatEndPicker() async {
    unawaited(HapticEngine.instance.mechanicalTick());
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1E293B) : Colors.white;

    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 16, bottom: 8),
              child: Text(
                "结束重复",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            for (final (key, label) in const [
              ("never", "永不"),
              ("date", "截止日期"),
              ("count", "重复次数"),
            ])
              ListTile(
                title: Text(label),
                trailing: _repeatEndType == key
                    ? const Icon(Icons.check_rounded, color: _accentBlue)
                    : null,
                onTap: () => Navigator.pop(ctx, key),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (choice == null || !mounted) return;
    if (choice == "never") {
      setState(() => _repeatEndType = "never");
    } else if (choice == "date") {
      final picked = await _showDateWheelPicker(
        title: "选择结束重复日期",
        initial: _repeatUntilDate.isBefore(_startDate)
            ? _startDate
            : _repeatUntilDate,
        minYear: _startDate.year,
      );
      if (picked != null && mounted) {
        setState(() {
          _repeatEndType = "date";
          _repeatUntilDate = picked;
        });
      }
    } else if (choice == "count") {
      final c = await _showNumberWheelPicker(
        title: "选择重复次数",
        initial: _repeatCount,
        min: 1,
        max: 200,
        unit: "次",
      );
      if (c != null && mounted) {
        setState(() {
          _repeatEndType = "count";
          _repeatCount = c;
        });
      }
    }
  }

  Future<void> _openRemindPicker() async {
    unawaited(HapticEngine.instance.mechanicalTick());
    final res = await Navigator.of(context).push<List<int>>(
      MaterialPageRoute(
        builder: (_) => _RemindPickerPage(initial: _remindMinsList),
      ),
    );
    if (res != null && mounted) {
      setState(() => _remindMinsList = res);
    }
  }

  void _save() {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      showGoldenToast(context, "提示", "请输入标题");
      return;
    }

    final effectiveAllDay = _category != "schedule" || _isAllDay;
    if (!effectiveAllDay &&
        _fmtDateIso(_startDate) == _fmtDateIso(_endDate) &&
        _toMinutes(_endTime) < _toMinutes(_startTime)) {
      showGoldenToast(context, "时间设置异常", "结束时间不能早于开始时间");
      return;
    }

    final timeRange = effectiveAllDay
        ? "全天"
        : "${_fmtTime(_startTime)} - ${_fmtTime(_endTime)}";
    final result = ScheduleEditorResult(
      title: title,
      dateStr: _fmtDateIso(_startDate),
      timeRange: timeRange,
      category: _category,
      note: _buildNote(),
    );
    Navigator.of(context).pop(result);
  }

  // ==================== UI 组件 ====================

  Widget _groupCard(List<Widget> children) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }

  Widget _pillBadge(String text, VoidCallback onTap) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        unawaited(HapticEngine.instance.mechanicalTick());
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white : const Color(0xFF0F172A),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  Widget _hairline() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Divider(
      height: 1,
      thickness: 0.5,
      indent: 16,
      endIndent: 16,
      color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.07),
    );
  }

  Widget _navRow({
    required String title,
    required String value,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Text(title, style: const TextStyle(fontSize: 15)),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: (isDark ? Colors.white : const Color(0xFF0F172A))
                        .withValues(alpha: 0.55),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 19,
                color: (isDark ? Colors.white : const Color(0xFF0F172A))
                    .withValues(alpha: 0.35),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 顶部滑动胶囊分类切换栏
  Widget _buildCategoryTabs(bool isDark) {
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : const Color(0xFFE9EEF5),
        borderRadius: BorderRadius.circular(14),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tabWidth = constraints.maxWidth / _categories.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                left: _categoryIndex * tabWidth,
                top: 0,
                bottom: 0,
                width: tabWidth,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(11),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.07),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (key, label) in _categories)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (_category == key) return;
                          unawaited(HapticEngine.instance.mechanicalTick());
                          setState(() => _category = key);
                        },
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: _category == key
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: _category == key
                                  ? _accentBlue
                                  : (isDark
                                  ? Colors.white70
                                  : const Color(0xFF475569)),
                            ),
                            child: Text(label),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF4F6F9);
    final isSchedule = _category == "schedule";
    final showEndRepeat = isSchedule && _repeatType != "none";
    final showTimePills = isSchedule && !_isAllDay;

    final titleHint = switch (_category) {
      "birthday" => "输入寿星姓名或标题",
      "anniversary" => "输入纪念日标题",
      "countdown" => "输入倒数日标题",
      _ => "准备做什么？",
    };

    return Scaffold(
      backgroundColor: pageBg,
      appBar: AppBar(
        backgroundColor: pageBg,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, size: 24),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          _isEditing ? "编辑" : "新建",
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.check_rounded, size: 26, color: _accentBlue),
            onPressed: _save,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
            16, 6, 16, MediaQuery.paddingOf(context).bottom + 28),
        children: [
          _buildCategoryTabs(isDark),
          const SizedBox(height: 14),

          // 标题卡片
          _groupCard([
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  AnimatedBuilder(
                    animation: _titleCtrl,
                    builder: (context, _) {
                      if (_titleCtrl.text.isNotEmpty) {
                        return const SizedBox.shrink();
                      }
                      return IgnorePointer(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            titleHint,
                            style: TextStyle(
                              fontSize: 16,
                              color: (isDark ? Colors.white : const Color(0xFF0F172A))
                                  .withValues(alpha: 0.35),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  TextField(
                    controller: _titleCtrl,
                    autofocus: false,
                    onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w500),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                    ),
                  ),
                ],
              ),
            ),
          ]),
          const SizedBox(height: 12),

          // 时间与日期卡片
          _groupCard([
            _AnimatedSection(
              visible: isSchedule,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 52,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          const Text("全天事件", style: TextStyle(fontSize: 15)),
                          const Spacer(),
                          Switch.adaptive(
                            value: _isAllDay,
                            onChanged: (v) {
                              HapticFeedback.selectionClick();
                              setState(() => _isAllDay = v);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  _hairline(),
                ],
              ),
            ),
            SizedBox(
              height: 54,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Text(
                      isSchedule ? "开始" : "日期",
                      style: const TextStyle(fontSize: 15),
                    ),
                    const Spacer(),
                    _pillBadge(_fmtDateSlash(_startDate), () async {
                      final picked = await _showDateWheelPicker(
                        title: isSchedule ? "选择开始日期" : "选择日期",
                        initial: _startDate,
                      );
                      if (picked != null && mounted) {
                        setState(() {
                          _startDate = picked;
                          if (_endDate.isBefore(_startDate)) {
                            _endDate = _startDate;
                          }
                        });
                      }
                    }),
                    _AnimatedSection(
                      visible: showTimePills,
                      axis: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(width: 8),
                          _pillBadge(_fmtTime(_startTime), () async {
                            final picked = await _showTimeWheelPicker(
                              title: "选择开始时间",
                              initial: _startTime,
                            );
                            if (picked != null && mounted) {
                              setState(() {
                                _startTime = picked;
                                if (_fmtDateIso(_startDate) ==
                                    _fmtDateIso(_endDate) &&
                                    _toMinutes(_endTime) <=
                                        _toMinutes(_startTime)) {
                                  final next = _toMinutes(_startTime) + 60;
                                  _endTime = next >= 24 * 60
                                      ? const TimeOfDay(hour: 23, minute: 59)
                                      : TimeOfDay(
                                      hour: next ~/ 60, minute: next % 60);
                                }
                              });
                            }
                          }),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _AnimatedSection(
              visible: isSchedule,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _hairline(),
                  SizedBox(
                    height: 54,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          const Text("结束", style: TextStyle(fontSize: 15)),
                          const Spacer(),
                          _pillBadge(_fmtDateSlash(_endDate), () async {
                            final picked = await _showDateWheelPicker(
                              title: "选择结束日期",
                              initial: _endDate,
                              minYear: _startDate.year,
                            );
                            if (picked != null && mounted) {
                              if (picked.isBefore(_startDate)) {
                                showGoldenToast(
                                    context, "提示", "结束日期不能早于开始日期");
                                return;
                              }
                              setState(() => _endDate = picked);
                            }
                          }),
                          _AnimatedSection(
                            visible: showTimePills,
                            axis: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(width: 8),
                                _pillBadge(_fmtTime(_endTime), () async {
                                  final picked = await _showTimeWheelPicker(
                                    title: "选择结束时间",
                                    initial: _endTime,
                                  );
                                  if (picked != null && mounted) {
                                    if (_fmtDateIso(_startDate) ==
                                        _fmtDateIso(_endDate) &&
                                        _toMinutes(picked) <
                                            _toMinutes(_startTime)) {
                                      showGoldenToast(
                                          context, "时间设置异常", "结束时间不能早于开始时间");
                                      return;
                                    }
                                    setState(() => _endTime = picked);
                                  }
                                }),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ]),
          const SizedBox(height: 12),

          // 重复与提醒卡片
          _groupCard([
            _AnimatedSection(
              visible: isSchedule,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _navRow(
                    title: "重复",
                    value: _repeatSummary(),
                    onTap: _openRepeatPicker,
                  ),
                  _AnimatedSection(
                    visible: showEndRepeat,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _hairline(),
                        _navRow(
                          title: "结束重复",
                          value: _repeatEndSummary(),
                          onTap: _openRepeatEndPicker,
                        ),
                      ],
                    ),
                  ),
                  _hairline(),
                ],
              ),
            ),
            _navRow(
              title: "提醒",
              value: _remindSummary(),
              onTap: _openRemindPicker,
            ),
            _hairline(),
            SizedBox(
              height: 52,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    const Text("闹钟提醒", style: TextStyle(fontSize: 15)),
                    const Spacer(),
                    Switch.adaptive(
                      value: _alarmEnabled,
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        setState(() => _alarmEnabled = v);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ]),
          const SizedBox(height: 12),

          // 地点与备注卡片
          _groupCard([
            _AnimatedSection(
              visible: isSchedule,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: TextField(
                      controller: _locationCtrl,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintText: "地点",
                        hintStyle: TextStyle(
                          color:
                          (isDark ? Colors.white : const Color(0xFF0F172A))
                              .withValues(alpha: 0.35),
                        ),
                      ),
                    ),
                  ),
                  _hairline(),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: TextField(
                controller: _remarkCtrl,
                maxLines: 3,
                minLines: 2,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  hintText: "备注",
                  hintStyle: TextStyle(
                    color: (isDark ? Colors.white : const Color(0xFF0F172A))
                        .withValues(alpha: 0.35),
                  ),
                ),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

/// 重复周期二级选择页
class _RepeatPickerPage extends StatefulWidget {
  final String initialType;
  final int initialInterval;
  final String initialUnit;

  const _RepeatPickerPage({
    required this.initialType,
    required this.initialInterval,
    required this.initialUnit,
  });

  @override
  State<_RepeatPickerPage> createState() => _RepeatPickerPageState();
}

class _RepeatPickerPageState extends State<_RepeatPickerPage> {
  static const Color _accentBlue = Color(0xFF0284C7);
  late String _type;
  late int _interval;
  late String _unit;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType;
    _interval = widget.initialInterval;
    _unit = widget.initialUnit;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF4F6F9);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;

    const options = [
      ("none", "永不"),
      ("daily", "每天"),
      ("weekly", "每周"),
      ("monthly", "每月"),
      ("yearly", "每年"),
      ("custom", "自定义"),
    ];

    return Scaffold(
      backgroundColor: pageBg,
      appBar: AppBar(
        backgroundColor: pageBg,
        elevation: 0,
        centerTitle: true,
        title: const Text("重复",
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            icon: const Icon(Icons.check_rounded, color: _accentBlue),
            onPressed: () => Navigator.pop(
              context,
              (type: _type, interval: _interval, unit: _unit),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              children: [
                for (int i = 0; i < options.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 0.5,
                      indent: 16,
                      endIndent: 16,
                      color: (isDark ? Colors.white : Colors.black)
                          .withValues(alpha: 0.07),
                    ),
                  ListTile(
                    title: Text(options[i].$2),
                    trailing: _type == options[i].$1
                        ? const Icon(Icons.check_rounded, color: _accentBlue)
                        : null,
                    onTap: () {
                      unawaited(HapticEngine.instance.mechanicalTick());
                      setState(() => _type = options[i].$1);
                      if (options[i].$1 != "custom") {
                        Navigator.pop(
                          context,
                          (
                          type: _type,
                          interval: _interval,
                          unit: _unit,
                          ),
                        );
                      }
                    },
                  ),
                ],
              ],
            ),
          ),
          _AnimatedSection(
            visible: _type == "custom",
            child: Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Container(
                padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text("频率", style: TextStyle(fontSize: 15)),
                        const Spacer(),
                        DropdownButton<String>(
                          value: _unit,
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(value: "day", child: Text("天")),
                            DropdownMenuItem(value: "week", child: Text("周")),
                            DropdownMenuItem(value: "month", child: Text("月")),
                            DropdownMenuItem(value: "year", child: Text("年")),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _unit = v);
                          },
                        ),
                      ],
                    ),
                    const Divider(height: 20),
                    Row(
                      children: [
                        const Text("每隔", style: TextStyle(fontSize: 15)),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                          onPressed: _interval > 1
                              ? () => setState(() => _interval--)
                              : null,
                        ),
                        Text(
                          "$_interval",
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: _accentBlue,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline_rounded),
                          onPressed: _interval < 99
                              ? () => setState(() => _interval++)
                              : null,
                        ),
                      ],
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

/// 提醒时间多选二级页
class _RemindPickerPage extends StatefulWidget {
  final List<int> initial;

  const _RemindPickerPage({required this.initial});

  @override
  State<_RemindPickerPage> createState() => _RemindPickerPageState();
}

class _RemindPickerPageState extends State<_RemindPickerPage> {
  static const Color _accentBlue = Color(0xFF0284C7);
  late Set<int> _selected;

  static const _options = [
    (0, "准时"),
    (5, "提前5分钟"),
    (10, "提前10分钟"),
    (15, "提前15分钟"),
    (30, "提前30分钟"),
    (60, "提前1小时"),
    (120, "提前2小时"),
    (1440, "提前1天"),
  ];

  @override
  void initState() {
    super.initState();
    _selected = Set<int>.from(widget.initial);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF4F6F9);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;

    return Scaffold(
      backgroundColor: pageBg,
      appBar: AppBar(
        backgroundColor: pageBg,
        elevation: 0,
        centerTitle: true,
        title: const Text("提醒",
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            icon: const Icon(Icons.check_rounded, color: _accentBlue),
            onPressed: () {
              final list = _selected.toList()..sort();
              Navigator.pop(context, list);
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              children: [
                ListTile(
                  title: const Text("无提醒"),
                  trailing: _selected.isEmpty
                      ? const Icon(Icons.check_rounded, color: _accentBlue)
                      : null,
                  onTap: () {
                    unawaited(HapticEngine.instance.mechanicalTick());
                    setState(() => _selected.clear());
                  },
                ),
                for (final (mins, label) in _options) ...[
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 16,
                    endIndent: 16,
                    color: (isDark ? Colors.white : Colors.black)
                        .withValues(alpha: 0.07),
                  ),
                  ListTile(
                    title: Text(label),
                    trailing: _selected.contains(mins)
                        ? const Icon(Icons.check_rounded, color: _accentBlue)
                        : null,
                    onTap: () {
                      unawaited(HapticEngine.instance.mechanicalTick());
                      setState(() {
                        if (_selected.contains(mins)) {
                          _selected.remove(mins);
                        } else {
                          _selected.add(mins);
                        }
                      });
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 真正保留子树的平滑展开/收起容器（支持纵向与横向）
class _AnimatedSection extends StatefulWidget {
  final bool visible;
  final Widget child;
  final Axis axis;

  const _AnimatedSection({
    required this.visible,
    required this.child,
    this.axis = Axis.vertical,
  });

  @override
  State<_AnimatedSection> createState() => _AnimatedSectionState();
}

class _AnimatedSectionState extends State<_AnimatedSection>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _sizeAnim;
  late final Animation<double> _fadeAnim;
  late final Animation<Offset> _slideAnim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 220),
      value: widget.visible ? 1.0 : 0.0,
    );
    final curved = CurvedAnimation(
      parent: _ctrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _sizeAnim = curved;
    _fadeAnim = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.15, 1.0, curve: Curves.easeOut),
      reverseCurve: const Interval(0.0, 0.7, curve: Curves.easeIn),
    );
    _slideAnim = Tween<Offset>(
      begin: widget.axis == Axis.vertical
          ? const Offset(0, -0.14)
          : const Offset(-0.14, 0),
      end: Offset.zero,
    ).animate(curved);
  }

  @override
  void didUpdateWidget(covariant _AnimatedSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) {
      if (widget.visible) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = FadeTransition(
      opacity: _fadeAnim,
      child: SlideTransition(
        position: _slideAnim,
        child: widget.child,
      ),
    );

    return IgnorePointer(
      ignoring: !widget.visible,
      child: SizeTransition(
        sizeFactor: _sizeAnim,
        axis: widget.axis,
        axisAlignment: -1.0,
        child: widget.axis == Axis.horizontal
            ? Align(
          alignment: Alignment.centerLeft,
          child: content,
        )
            : content,
      ),
    );
  }
}
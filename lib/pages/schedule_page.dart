import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_settings.dart';
import '../services/auth_space_service.dart';
import '../services/cloud_todo_service.dart';
import '../services/haptic_engine.dart';
import '../widgets/glass_card.dart';
import '../widgets/golden_toast.dart';
import '../widgets/fluent_motion.dart';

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

class _SchedulePageState extends State<SchedulePage> {
  static const Color _themeBlue = Color(0xFF0284C7);
  static const Color _myScheduleColor = Color(0xFFF59E0B); // 我的日程：琥珀橙
  static const Color _partnerScheduleColor = Color(0xFF8B5CF6); // 搭档日程：罗兰紫

  DateTime _focusedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _selectedDay =
  DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
  final TextEditingController _titleCtrl = TextEditingController();

  // 视角筛选："mine"（只看自己） | "partner"（只看对方） | "both"（双方同屏）
  String _viewScope = "both";
  int _monthDirection = 1;
  int _dayDirection = 1;
  bool _isHeaderCollapsed = false;

  // 重复周期："none" | "daily" | "monthly" | "halfyearly" | "yearly" | "custom"
  String _repeatType = "none";
  int _customInterval = 2;
  String _customUnit = "day";

  // 重复次数："infinite"（无限循环） | "count"（限定次数）
  String _repeatLimitType = "infinite";
  int _repeatCount = 5;

  TextEditingController? _intervalCtrl;
  final FocusNode _intervalFocus = FocusNode();

  TextEditingController? _countCtrl;
  final FocusNode _countFocus = FocusNode();

  bool _isTimedSchedule = false;
  TimeOfDay _startTime = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay _endTime = const TimeOfDay(hour: 10, minute: 0);

  TextEditingController get _safeIntervalCtrl {
    _intervalCtrl ??= TextEditingController(text: "$_customInterval");
    return _intervalCtrl!;
  }

  TextEditingController get _safeCountCtrl {
    _countCtrl ??= TextEditingController(text: "$_repeatCount");
    return _countCtrl!;
  }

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

    final hasEnoughContentToScroll = metrics.maxScrollExtent > 72.0;

    if (!hasEnoughContentToScroll) {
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

  @override
  void initState() {
    super.initState();
    _intervalCtrl = TextEditingController(text: "$_customInterval");
    _intervalFocus.addListener(() {
      if (!_intervalFocus.hasFocus) {
        _commitIntervalInput();
      }
    });

    _countCtrl = TextEditingController(text: "$_repeatCount");
    _countFocus.addListener(() {
      if (!_countFocus.hasFocus) {
        _commitCountInput();
      }
    });
  }

  void _setCustomInterval(int val) {
    final clamped = val.clamp(1, 365);
    if (clamped != _customInterval) {
      unawaited(HapticEngine.instance.mechanicalTick());
    }
    setState(() {
      _customInterval = clamped;
      final str = "$clamped";
      final ctrl = _safeIntervalCtrl;
      if (ctrl.text != str) {
        ctrl.value = TextEditingValue(
          text: str,
          selection: TextSelection.collapsed(offset: str.length),
        );
      }
    });
  }

  void _commitIntervalInput() {
    final parsed = int.tryParse(_safeIntervalCtrl.text.trim());
    _setCustomInterval(parsed ?? 1);
  }

  void _setRepeatCount(int val) {
    final clamped = val.clamp(1, 999);
    if (clamped != _repeatCount) {
      unawaited(HapticEngine.instance.mechanicalTick());
    }
    setState(() {
      _repeatCount = clamped;
      final str = "$clamped";
      final ctrl = _safeCountCtrl;
      if (ctrl.text != str) {
        ctrl.value = TextEditingValue(
          text: str,
          selection: TextSelection.collapsed(offset: str.length),
        );
      }
    });
  }

  void _commitCountInput() {
    final parsed = int.tryParse(_safeCountCtrl.text.trim());
    _setRepeatCount(parsed ?? 1);
  }

  String _formatTimeOfDay(TimeOfDay t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return "$hh:$mm";
  }

  int _toMinutes(TimeOfDay t) => t.hour * 60 + t.minute;

  Future<void> _pickStartTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _startTime,
      helpText: "选择开始时间",
    );
    if (picked == null) return;
    setState(() {
      _startTime = picked;
      if (_toMinutes(_endTime) <= _toMinutes(_startTime)) {
        final nextMins = _toMinutes(_startTime) + 60;
        if (nextMins >= 24 * 60) {
          _endTime = const TimeOfDay(hour: 23, minute: 59);
        } else {
          _endTime = TimeOfDay(hour: nextMins ~/ 60, minute: nextMins % 60);
        }
      }
    });
  }

  Future<void> _pickEndTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _endTime,
      helpText: "选择结束时间",
    );
    if (picked == null) return;
    if (_toMinutes(picked) < _toMinutes(_startTime)) {
      if (mounted) {
        showGoldenToast(context, "时间设置异常", "结束时间不能早于开始时间");
      }
      return;
    }
    setState(() => _endTime = picked);
  }

  final Set<int> _optimisticDeleted = {};
  final List<ScheduleItem> _optimisticAdded = [];
  int _tempIdSeed = -1;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _intervalCtrl?.dispose();
    _intervalFocus.dispose();
    _countCtrl?.dispose();
    _countFocus.dispose();
    super.dispose();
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

  String _buildRepeatTag() {
    final tags = <String>[];
    if (_repeatType != "none") {
      switch (_repeatType) {
        case "daily":
          tags.add("[DAILY]");
          break;
        case "monthly":
          tags.add("[MONTHLY]");
          break;
        case "halfyearly":
          tags.add("[HALFYEARLY]");
          break;
        case "yearly":
          tags.add("[YEARLY]");
          break;
        case "custom":
          tags.add("[CUSTOM:$_customInterval:$_customUnit]");
          break;
      }
      if (_repeatLimitType == "count") {
        tags.add("[COUNT:$_repeatCount]");
      }
    }
    final defRemind = widget.settings.scheduleDefaultRemindMins;
    if (defRemind > 0) {
      tags.add("[REMIND:$defRemind]");
    }
    return tags.join(" ");
  }

  String _extractRemindLabel(String note) {
    final m = RegExp(r'\[REMIND:(\d+)\]').firstMatch(note);
    if (m == null) return "";
    final mins = int.tryParse(m.group(1) ?? "") ?? 0;
    return mins > 0 ? "提前$mins分钟提醒" : "";
  }

  int? _extractMaxCount(String note) {
    final m = RegExp(r'\[COUNT:(\d+)\]').firstMatch(note);
    if (m == null) return null;
    final parsed = int.tryParse(m.group(1) ?? "");
    return (parsed != null && parsed >= 1) ? parsed : null;
  }

  String _extractRepeatLabel(String note, String category) {
    String base = "";
    if (note.contains("[DAILY]")) {
      base = "每天重复";
    } else if (note.contains("[MONTHLY]")) {
      base = "每月重复";
    } else if (note.contains("[HALFYEARLY]")) {
      base = "每半年重复";
    } else if (note.contains("[YEARLY]") || category == "life") {
      base = "每年重复";
    } else {
      final m = RegExp(r'\[CUSTOM:(\d+):(day|week|month)\]').firstMatch(note);
      if (m != null) {
        final n = m.group(1) ?? "1";
        final u = m.group(2) ?? "day";
        final uLabel = u == "week" ? "周" : (u == "month" ? "个月" : "天");
        base = "每$n$uLabel重复";
      }
    }
    if (base.isEmpty) return "";
    final maxCount = _extractMaxCount(note);
    return maxCount != null ? "$base（共$maxCount次）" : base;
  }

  bool _matchesScheduleDate(
      DateTime orig, DateTime target, String note, String category) {
    final o = DateTime(orig.year, orig.month, orig.day);
    final t = DateTime(target.year, target.month, target.day);
    if (t.isBefore(o)) return false;

    final maxCount = _extractMaxCount(note);
    int? occIndex;

    if (note.contains("[DAILY]")) {
      occIndex = t.difference(o).inDays;
    } else if (note.contains("[MONTHLY]")) {
      final expectedDay = o.day.clamp(1, _daysInMonth(t.year, t.month));
      if (t.day == expectedDay) {
        occIndex = (t.year - o.year) * 12 + (t.month - o.month);
      }
    } else if (note.contains("[HALFYEARLY]")) {
      final monthDiff = (t.year - o.year) * 12 + (t.month - o.month);
      if (monthDiff >= 0 && monthDiff % 6 == 0) {
        final expectedDay = o.day.clamp(1, _daysInMonth(t.year, t.month));
        if (t.day == expectedDay) {
          occIndex = monthDiff ~/ 6;
        }
      }
    } else if (note.contains("[YEARLY]") || category == "life") {
      if (t.month == o.month) {
        final expectedDay = o.day.clamp(1, _daysInMonth(t.year, t.month));
        if (t.day == expectedDay) {
          occIndex = t.year - o.year;
        }
      }
    } else {
      final m = RegExp(r'\[CUSTOM:(\d+):(day|week|month)\]').firstMatch(note);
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
      list.add(r);
    }
    _optimisticAdded.removeWhere((item) {
      final realId = item["_realId"] as int?;
      return realId != null && existingIds.contains(realId);
    });
    for (final temp in _optimisticAdded) {
      final id = temp["id"] as int;
      if (!_optimisticDeleted.contains(id)) {
        list.add(temp);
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
        final cat = (r["category"] ?? "academic").toString();
        final origDate = _parseDate(dStr);
        final matched = origDate != null
            ? _matchesScheduleDate(origDate, day, note, cat)
            : (dStr == targetStr);
        if (matched) {
          res.add({
            ...r,
            "_is_partner": isPartner,
            "_repeat_label": _extractRepeatLabel(note, cat),
            "_remind_label": _extractRemindLabel(note),
          });
        }
      }
    }

    if (scope == "mine" || scope == "both") {
      collect(_effectiveMyRows, false);
    }
    if (scope == "partner" || scope == "both") {
      collect(widget.partnerRows, true);
    }
    return res;
  }

  void _selectDay(DateTime target) {
    final normalized = DateTime(target.year, target.month, target.day);
    final targetMonth = DateTime(normalized.year, normalized.month);
    if (_fmtDate(normalized) == _fmtDate(_selectedDay) &&
        targetMonth == _focusedMonth) {
      return;
    }

    unawaited(HapticEngine.instance.mechanicalTick());

    setState(() {
      _dayDirection = normalized.isBefore(_selectedDay) ? -1 : 1;
      _selectedDay = normalized;
      if (targetMonth != _focusedMonth) {
        _monthDirection = targetMonth.isBefore(_focusedMonth) ? -1 : 1;
        _focusedMonth = targetMonth;
      }
    });
  }

  void _changeMonth(int delta) {
    unawaited(HapticEngine.instance.mechanicalTick());
    setState(() {
      _monthDirection = delta >= 0 ? 1 : -1;
      _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month + delta);
    });
  }

  Future<void> _addSchedule() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) return;

    if (_isTimedSchedule && _toMinutes(_endTime) < _toMinutes(_startTime)) {
      showGoldenToast(context, "时间设置异常", "结束时间不能早于开始时间");
      return;
    }

    if (_repeatType == "custom") {
      _commitIntervalInput();
    }
    if (_repeatType != "none" && _repeatLimitType == "count") {
      _commitCountInput();
    }

    unawaited(HapticEngine.instance.lightTap());
    FocusManager.instance.primaryFocus?.unfocus();
    _titleCtrl.clear();
    final dateStr = _fmtDate(_selectedDay);
    final tags = _buildRepeatTag();
    final category = _repeatType == "yearly" ? "life" : "academic";
    final timeRange = _isTimedSchedule
        ? "${_formatTimeOfDay(_startTime)} - ${_formatTimeOfDay(_endTime)}"
        : "全天";
    final tempId = _tempIdSeed--;

    final tempRow = <String, dynamic>{
      "id": tempId,
      "owner": widget.settings.userRole,
      "title": title,
      "is_done": false,
      "source": "schedule",
      "date_str": dateStr,
      "time_range": timeRange,
      "category": category,
      "note": tags,
    };

    setState(() {
      if (_viewScope == "partner") {
        _viewScope = "both";
      }
      _optimisticAdded.add(tempRow);
    });

    try {
      final created = await widget.cloud.addSchedule(
        owner: widget.settings.userRole,
        title: title,
        dateStr: dateStr,
        timeRange: timeRange,
        category: category,
        note: tags,
      );
      final realId = created["id"] as int?;
      if (realId != null) {
        tempRow["_realId"] = realId;
        if (_optimisticDeleted.contains(tempId)) {
          unawaited(widget.cloud.deleteTodo(realId));
        }
      }
      unawaited(widget.onRefresh());
    } catch (_) {
      if (!mounted) return;
      setState(() => _optimisticAdded.removeWhere((e) => e["id"] == tempId));
      showGoldenToast(context, "同步失败", "网络波动，未能保存日程「$title」");
    }
  }

  Future<void> _deleteSchedule(ScheduleItem ev) async {
    final title = (ev["title"] ?? "").toString();
    final repeatLabel = (ev["_repeat_label"] ?? "").toString();
    final confirmMsg = repeatLabel.isNotEmpty
        ? "确定要删除「$title」吗？\n（该日程为$repeatLabel，删除后所有周期将一并移除且无法恢复）"
        : "确定要删除「$title」吗？删除后无法恢复。";

    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: "取消",
      transitionDuration: const Duration(milliseconds: 220),
      transitionBuilder: (ctx, anim, secondAnim, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.90, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (ctx, anim, secondAnim) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.redAccent),
            SizedBox(width: 8),
            Text("确认删除日程"),
          ],
        ),
        content: Text(confirmMsg),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("取消")),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("删除"),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final id = ev["id"] as int;
    setState(() => _optimisticDeleted.add(id));

    final targetId = id.isNegative ? (ev["_realId"] as int?) : id;
    if (targetId == null) return;

    try {
      await widget.cloud.deleteTodo(targetId);
      await widget.onRefresh();
      if (mounted) {
        _optimisticDeleted.remove(id);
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
          child: LayoutBuilder(
            builder: (context, constraints) {
              final maxDropdownWidth =
              (constraints.maxWidth - 115.0).clamp(80.0, 220.0);

              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.visibility_outlined,
                      size: 17, color: _themeBlue),
                  const SizedBox(width: 6),
                  const Text(
                    "日程视角：",
                    style:
                    TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Container(
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: _themeBlue.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _themeBlue.withValues(alpha: 0.48),
                          width: 1,
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _viewScope,
                          isDense: true,
                          borderRadius: BorderRadius.circular(10),
                          icon: const Icon(Icons.keyboard_arrow_down_rounded,
                              size: 18, color: _themeBlue),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: _themeBlue,
                          ),
                          items: [
                            for (final (key, label) in scopeOptions)
                              DropdownMenuItem<String>(
                                value: key,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: maxDropdownWidth - 38.0,
                                  ),
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _viewScope = v);
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable:
      Listenable.merge([widget.settings, AuthSpaceService.instance]),
      builder: (context, _) {
        final hasPartner = AuthSpaceService.instance.hasPartner;
        final screenWidth = MediaQuery.sizeOf(context).width;
        final isLandscapeOrTablet = screenWidth >= 640 ||
            MediaQuery.orientationOf(context) == Orientation.landscape;
        final bottomInset = MediaQuery.paddingOf(context).bottom + 96;
        final scopeBar = _buildScopeSwitcher();
        final calendarCard =
        StaggeredEntrance(index: 1, child: _buildCalendarCard());
        final detailCard = StaggeredEntrance(
          index: 2,
          child: _buildDetailCard(
              isCompactRightPane: isLandscapeOrTablet && screenWidth < 740),
        );

        if (isLandscapeOrTablet) {
          return NotificationListener<ScrollNotification>(
            onNotification: _onScrollNotification,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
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
            ),
          );
        }

        return NotificationListener<ScrollNotification>(
          onNotification: _onScrollNotification,
          child: ListView(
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
        );
      },
    );
  }

  Widget _buildRoleLegendItem(
      Color color,
      String label, {
        Color? secondaryColor,
      }) {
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

  Widget _buildCalendarCard() {
    final firstDay = DateTime(_focusedMonth.year, _focusedMonth.month, 1);
    final isSundayStart = widget.settings.weekStartDay == 7;
    final startOffset =
    isSundayStart ? (firstDay.weekday % 7) : (firstDay.weekday - 1);
    final gridStart = firstDay.subtract(Duration(days: startOffset));
    final todayStr = _fmtDate(DateTime.now());
    final selStr = _fmtDate(_selectedDay);
    final scope = _effectiveScope;
    final hasPartner = AuthSpaceService.instance.hasPartner;

    int? selCol;
    int? selRow;
    for (int i = 0; i < 42; i++) {
      if (_fmtDate(gridStart.add(Duration(days: i))) == selStr) {
        selCol = i % 7;
        selRow = i ~/ 7;
        break;
      }
    }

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
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  child: Align(
                    key: ValueKey<String>(
                        "${_focusedMonth.year}-${_focusedMonth.month}"),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      "${_focusedMonth.year}年${_focusedMonth.month}月",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: "上一年",
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
                icon: const Icon(Icons.keyboard_double_arrow_left_rounded,
                    size: 20),
                onPressed: () => _changeMonth(-12),
              ),
              IconButton(
                tooltip: "上个月",
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
                icon: const Icon(Icons.chevron_left_rounded, size: 22),
                onPressed: () => _changeMonth(-1),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(40, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => _selectDay(DateTime.now()),
                child: const Text("今天",
                    style: TextStyle(fontWeight: FontWeight.w600)),
              ),
              IconButton(
                tooltip: "下个月",
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
                icon: const Icon(Icons.chevron_right_rounded, size: 22),
                onPressed: () => _changeMonth(1),
              ),
              IconButton(
                tooltip: "下一年",
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
                icon: const Icon(Icons.keyboard_double_arrow_right_rounded,
                    size: 20),
                onPressed: () => _changeMonth(12),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                for (int i = 0; i < 7; i++)
                  Expanded(
                    child: Center(
                      child: Text(
                        weekHeaders[i],
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: (weekHeaders[i] == "六" ||
                              weekHeaders[i] == "日")
                              ? _themeBlue.withValues(alpha: 0.85)
                              : Colors.grey.shade600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) {
              final slide = Tween<Offset>(
                begin: Offset(0.06 * _monthDirection, 0.0),
                end: Offset.zero,
              ).animate(anim);
              return FadeTransition(
                opacity: anim,
                child: SlideTransition(position: slide, child: child),
              );
            },
            child: LayoutBuilder(
              key: ValueKey<String>(
                  "grid-${_focusedMonth.year}-${_focusedMonth.month}-$scope-$isSundayStart"),
              builder: (context, constraints) {
                final cellWidth = constraints.maxWidth / 7.0;
                final cellHeight = cellWidth / 1.05;
                final totalHeight = cellHeight * 6.0;

                return SizedBox(
                  height: totalHeight,
                  child: Stack(
                    children: [
                      if (selCol != null && selRow != null)
                        AnimatedPositioned(
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                          left: selCol * cellWidth + 2,
                          top: selRow * cellHeight + 2,
                          width: cellWidth - 4,
                          height: cellHeight - 4,
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    _themeBlue.withValues(alpha: 0.24),
                                    const Color(0xFF38BDF8)
                                        .withValues(alpha: 0.14),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: _themeBlue,
                                  width: 1.5,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: _themeBlue.withValues(alpha: 0.16),
                                    blurRadius: 8,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 7,
                          childAspectRatio: 1.05,
                        ),
                        itemCount: 42,
                        itemBuilder: (ctx, idx) {
                          final d = gridStart.add(Duration(days: idx));
                          final dStr = _fmtDate(d);
                          final inMonth = d.month == _focusedMonth.month;
                          final isSel = dStr == selStr;
                          final isToday = dStr == todayStr;

                          final dayEvents = _eventsForDay(d);
                          final hasMine = dayEvents
                              .any((e) => e["_is_partner"] != true);
                          final hasPartnerEv = dayEvents
                              .any((e) => e["_is_partner"] == true);
                          final hasAny = hasMine || hasPartnerEv;
                          final isBoth = hasMine && hasPartnerEv;

                          return SpringPressWrapper(
                            pressedScale: 0.88,
                            onTap: () => _selectDay(d),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              margin: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                color: (!isSel && isToday)
                                    ? _themeBlue.withValues(alpha: 0.08)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                                border: (!isSel && isToday)
                                    ? Border.all(
                                  color:
                                  _themeBlue.withValues(alpha: 0.42),
                                  width: 1,
                                )
                                    : null,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  AnimatedScale(
                                    scale: isSel ? 1.12 : 1.0,
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeOutBack,
                                    child: Text(
                                      "${d.day}",
                                      style: TextStyle(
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
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 2.5),
                                  SizedBox(
                                    height: 7.0,
                                    child: Center(
                                      child: AnimatedScale(
                                        scale: hasAny ? 1.0 : 0.0,
                                        duration:
                                        const Duration(milliseconds: 220),
                                        curve: Curves.easeOutBack,
                                        child: AnimatedContainer(
                                          duration:
                                          const Duration(milliseconds: 240),
                                          width: isBoth ? 6.8 : 5.6,
                                          height: isBoth ? 6.8 : 5.6,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: isBoth
                                                ? null
                                                : (hasMine
                                                ? _myScheduleColor
                                                : _partnerScheduleColor),
                                            gradient: isBoth
                                                ? const LinearGradient(
                                              begin: Alignment.centerLeft,
                                              end: Alignment.centerRight,
                                              stops: [0.5, 0.5],
                                              colors: [
                                                _myScheduleColor,
                                                _partnerScheduleColor,
                                              ],
                                            )
                                                : null,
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
                    ],
                  ),
                );
              },
            ),
          ),
          if (hasPartner) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _buildRoleLegendItem(_myScheduleColor, "$_myName的日程"),
                const SizedBox(width: 12),
                _buildRoleLegendItem(_partnerScheduleColor, "$_partnerName的日程"),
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

  Widget _buildTimeBox({
    required String label,
    required String timeText,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
        decoration: BoxDecoration(
          color: _themeBlue.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _themeBlue.withValues(alpha: 0.35),
            width: 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    timeText,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: _themeBlue,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.edit_calendar_outlined,
                size: 15, color: _themeBlue),
          ],
        ),
      ),
    );
  }

  Widget _buildNumberStepper({
    required TextEditingController controller,
    required FocusNode focusNode,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
    required VoidCallback onCommit,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: value > min ? () => onChanged(value - 1) : null,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Icon(
              Icons.remove_circle_outline,
              size: 18,
              color: value > min ? _themeBlue : Colors.grey,
            ),
          ),
        ),
        SizedBox(
          width: 46,
          height: 28,
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ],
            onTapOutside: (_) => focusNode.unfocus(),
            onChanged: (v) {
              final parsed = int.tryParse(v);
              if (parsed != null && parsed >= min) {
                onChanged(parsed.clamp(min, max));
              }
            },
            onSubmitted: (_) => onCommit(),
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
              color: _themeBlue,
            ),
            decoration: InputDecoration(
              isDense: true,
              contentPadding:
              const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              filled: true,
              fillColor: _themeBlue.withValues(alpha: 0.10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide:
                BorderSide(color: _themeBlue.withValues(alpha: 0.35)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide:
                BorderSide(color: _themeBlue.withValues(alpha: 0.35)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: _themeBlue, width: 1.3),
              ),
            ),
          ),
        ),
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: value < max ? () => onChanged(value + 1) : null,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Icon(
              Icons.add_circle_outline,
              size: 18,
              color: value < max ? _themeBlue : Colors.grey,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRepeatSelector() {
    const options = [
      ("none", "不重复"),
      ("daily", "每天"),
      ("monthly", "每个月"),
      ("halfyearly", "每半年"),
      ("yearly", "每年"),
      ("custom", "自定义时间"),
    ];

    final isActive = _repeatType != "none";

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.repeat_rounded, size: 16, color: _themeBlue),
            const SizedBox(width: 6),
            const Text(
              "重复周期：",
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: isActive
                    ? _themeBlue.withValues(alpha: 0.14)
                    : _themeBlue.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isActive
                      ? _themeBlue.withValues(alpha: 0.55)
                      : _themeBlue.withValues(alpha: 0.25),
                  width: 1,
                ),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _repeatType,
                  isDense: true,
                  borderRadius: BorderRadius.circular(10),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded,
                      size: 18, color: _themeBlue),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                    color: _themeBlue,
                  ),
                  items: [
                    for (final (key, label) in options)
                      DropdownMenuItem<String>(
                        value: key,
                        child: Text(label),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _repeatType = v);
                  },
                ),
              ),
            ),
          ],
        ),
        ClipRect(
          child: AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _repeatType == "custom"
                ? Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: _themeBlue.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _themeBlue.withValues(alpha: 0.30),
                    width: 1,
                  ),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text("每隔",
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(width: 2),
                      _buildNumberStepper(
                        controller: _safeIntervalCtrl,
                        focusNode: _intervalFocus,
                        value: _customInterval,
                        min: 1,
                        max: 365,
                        onChanged: _setCustomInterval,
                        onCommit: _commitIntervalInput,
                      ),
                      const SizedBox(width: 2),
                      Container(
                        height: 28,
                        padding:
                        const EdgeInsets.symmetric(horizontal: 7),
                        decoration: BoxDecoration(
                          color: _themeBlue.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: _themeBlue.withValues(alpha: 0.45),
                            width: 1,
                          ),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _customUnit,
                            isDense: true,
                            borderRadius: BorderRadius.circular(8),
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: _themeBlue,
                            ),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _themeBlue,
                            ),
                            items: const [
                              DropdownMenuItem(
                                  value: "day", child: Text("天")),
                              DropdownMenuItem(
                                  value: "week", child: Text("周")),
                              DropdownMenuItem(
                                  value: "month", child: Text("个月")),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _customUnit = v);
                              }
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Text("重复一次",
                          style: TextStyle(
                              fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                ),
              ),
            )
                : const SizedBox(width: double.infinity, height: 0),
          ),
        ),
        ClipRect(
          child: AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: isActive
                ? Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: _themeBlue.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _themeBlue.withValues(alpha: 0.30),
                    width: 1,
                  ),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text("重复次数：",
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600)),
                      Container(
                        height: 28,
                        padding:
                        const EdgeInsets.symmetric(horizontal: 7),
                        decoration: BoxDecoration(
                          color: _themeBlue.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: _themeBlue.withValues(alpha: 0.45),
                            width: 1,
                          ),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _repeatLimitType,
                            isDense: true,
                            borderRadius: BorderRadius.circular(8),
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: _themeBlue,
                            ),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _themeBlue,
                            ),
                            items: const [
                              DropdownMenuItem(
                                  value: "infinite", child: Text("无限循环")),
                              DropdownMenuItem(
                                  value: "count", child: Text("限定次数")),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _repeatLimitType = v);
                              }
                            },
                          ),
                        ),
                      ),
                      if (_repeatLimitType == "count") ...[
                        const SizedBox(width: 2),
                        _buildNumberStepper(
                          controller: _safeCountCtrl,
                          focusNode: _countFocus,
                          value: _repeatCount,
                          min: 1,
                          max: 999,
                          onChanged: _setRepeatCount,
                          onCommit: _commitCountInput,
                        ),
                        const SizedBox(width: 2),
                        const Text("次（含本次）",
                            style: TextStyle(
                                fontSize: 12, color: Colors.grey)),
                      ],
                    ],
                  ),
                ),
              ),
            )
                : const SizedBox(width: double.infinity, height: 0),
          ),
        ),
      ],
    );
  }

  String _formatSelectedDayHeader(int eventCount) {
    final nowYear = DateTime.now().year;
    final datePart = _selectedDay.year == nowYear
        ? "${_selectedDay.month}月${_selectedDay.day}日"
        : "${_selectedDay.year}年${_selectedDay.month}月${_selectedDay.day}日";
    return "$datePart · 共 $eventCount 项安排";
  }

  Widget _buildDetailCard({bool isCompactRightPane = false}) {
    final dayEvents = _eventsForDay(_selectedDay);
    final dayKey = _fmtDate(_selectedDay);
    final scope = _effectiveScope;

    return GlassCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) {
              return Stack(
                alignment: Alignment.centerLeft,
                children: [
                  ...previousChildren,
                  if (currentChild != null) currentChild,
                ],
              );
            },
            transitionBuilder: (child, anim) {
              final slide = Tween<Offset>(
                begin: Offset(0.0, 0.18 * _dayDirection),
                end: Offset.zero,
              ).animate(anim);
              return FadeTransition(
                opacity: anim,
                child: SlideTransition(position: slide, child: child),
              );
            },
            child: Align(
              key: ValueKey<String>("$dayKey-${dayEvents.length}-$scope"),
              alignment: Alignment.centerLeft,
              child: Text(
                _formatSelectedDayHeader(dayEvents.length),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _titleCtrl,
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  decoration: const InputDecoration(
                      hintText: "添加当日日程...", isDense: true),
                  onSubmitted: (_) => _addSchedule(),
                ),
              ),
              SpringPressWrapper(
                pressedScale: 0.90,
                child: IconButton(
                  icon: const Icon(Icons.add_circle, color: _themeBlue),
                  onPressed: _addSchedule,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.access_time_rounded,
                  size: 16, color: _themeBlue),
              const SizedBox(width: 6),
              const Text(
                "日程时限：",
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              SciFiButton(
                text: _isTimedSchedule ? "定时日程" : "全天日程",
                icon:
                _isTimedSchedule ? Icons.schedule : Icons.wb_sunny_outlined,
                isPrimary: _isTimedSchedule,
                onPressed: () =>
                    setState(() => _isTimedSchedule = !_isTimedSchedule),
              ),
            ],
          ),
          ClipRect(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: _isTimedSchedule
                  ? Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: isCompactRightPane
                    ? Column(
                  children: [
                    _buildTimeBox(
                      label: "开始时间",
                      timeText: _formatTimeOfDay(_startTime),
                      onTap: _pickStartTime,
                    ),
                    const SizedBox(height: 8),
                    _buildTimeBox(
                      label: "结束时间",
                      timeText: _formatTimeOfDay(_endTime),
                      onTap: _pickEndTime,
                    ),
                  ],
                )
                    : Row(
                  children: [
                    Expanded(
                      child: _buildTimeBox(
                        label: "开始时间",
                        timeText: _formatTimeOfDay(_startTime),
                        onTap: _pickStartTime,
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Text("至",
                          style: TextStyle(
                              color: Colors.grey, fontSize: 12.5)),
                    ),
                    Expanded(
                      child: _buildTimeBox(
                        label: "结束时间",
                        timeText: _formatTimeOfDay(_endTime),
                        onTap: _pickEndTime,
                      ),
                    ),
                  ],
                ),
              )
                  : const SizedBox(width: double.infinity, height: 0),
            ),
          ),
          const SizedBox(height: 10),
          _buildRepeatSelector(),
          const Divider(),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 240),
            firstCurve: Curves.easeOutCubic,
            secondCurve: Curves.easeOutCubic,
            sizeCurve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            crossFadeState: dayEvents.isEmpty
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            firstChild: const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text("当日暂无日程安排", style: TextStyle(color: Colors.grey)),
              ),
            ),
            secondChild: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (currentChild, previousChildren) {
                return Stack(
                  alignment: Alignment.topLeft,
                  children: [
                    ...previousChildren,
                    if (currentChild != null) currentChild,
                  ],
                );
              },
              child: dayEvents.isEmpty
                  ? const SizedBox(
                  key: ValueKey<String>("none"),
                  width: double.infinity,
                  height: 0)
                  : Column(
                key: ValueKey<String>("events-$dayKey-$scope"),
                children: [
                  for (int i = 0; i < dayEvents.length; i++)
                    Builder(
                      builder: (context) {
                        final ev = dayEvents[i];
                        final isPartner = ev["_is_partner"] == true;
                        final roleColor = isPartner
                            ? _partnerScheduleColor
                            : _myScheduleColor;

                        return StaggeredEntrance(
                          key: ValueKey<Object>("ev-${ev["id"]}"),
                          index: i,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                Container(
                                  width: 3.5,
                                  height: 30,
                                  margin:
                                  const EdgeInsets.only(right: 10),
                                  decoration: BoxDecoration(
                                    color: roleColor,
                                    borderRadius:
                                    BorderRadius.circular(999),
                                  ),
                                ),
                                Expanded(
                                  child: ListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    title: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            ev["title"] ?? "",
                                            maxLines: 1,
                                            overflow:
                                            TextOverflow.ellipsis,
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
                                              color: roleColor
                                                  .withValues(alpha: 0.14),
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
                                    subtitle: Text(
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
                                    ),
                                    trailing: isPartner
                                        ? null
                                        : IconButton(
                                      icon: const Icon(
                                          Icons.delete_outline,
                                          size: 18,
                                          color: Colors.redAccent),
                                      onPressed: () =>
                                          _deleteSchedule(ev),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
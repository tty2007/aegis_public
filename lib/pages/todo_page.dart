import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_settings.dart';
import '../services/cloud_todo_service.dart';
import '../services/haptic_engine.dart';
import '../widgets/glass_card.dart';
import '../widgets/vivid_progress_ring.dart';
import '../widgets/golden_toast.dart';
import '../widgets/fluent_motion.dart';

typedef TodoItem = Map< String, dynamic >;

class TodoPage extends StatefulWidget {
  final AppSettings settings;
  final CloudTodoService cloud;
  final List< Map< String, dynamic > > myRows;
  final List< Map< String, dynamic > > partnerRows;
  final Future< void > Function() onRefresh;
  final ValueChanged< bool >? onScrollCollapseChanged;

  const TodoPage({
    super.key,
    required this.settings,
    required this.cloud,
    required this.myRows,
    required this.partnerRows,
    required this.onRefresh,
    this.onScrollCollapseChanged,
  });

  @override
  State< TodoPage > createState() => _TodoPageState();
}

class _TodoPageState extends State< TodoPage > {
  final TextEditingController _inputCtrl = TextEditingController();
  bool _isPartnerScope = false;
  bool _isGridMode = false;
  String _filter = "all";
  DateTime? _selectedDdl;
  bool _isPinned = false;

  bool _onListScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final metrics = notification.metrics;

    // 1. 仅当待办内容超过一屏（可滚动距离 > 72px）时，才启用上滑隐藏标题栏与进度环粘滞效果
    final hasEnoughContentToScroll = metrics.maxScrollExtent > 72.0;

    if (!hasEnoughContentToScroll) {
      if (_isPinned) {
        setState(() => _isPinned = false);
        widget.onScrollCollapseChanged?.call(false);
      }
      return false;
    }

    // 2. 内容占满一屏且向上滑动超过 24px 时，隐藏顶部标题栏并激活进度环粘滞阴影
    if (!_isPinned && metrics.pixels > 24.0) {
      setState(() => _isPinned = true);
      widget.onScrollCollapseChanged?.call(true);
    }
    // 3. 滑回顶部（pixels <= 4px）或到达顶部继续下拉（Overscroll）时，立即恢复标题栏
    else if (_isPinned &&
        (metrics.pixels <= 4.0 ||
            (notification is OverscrollNotification &&
                notification.overscroll < -4.0))) {
      setState(() => _isPinned = false);
      widget.onScrollCollapseChanged?.call(false);
    }

    return false;
  }

  // 本地乐观状态缓存 + 防抖与版本锁（防止连点导致状态回跳）
  final Map< int, bool > _optimisticDone = {};
  final Map< int, Map< String, dynamic > > _optimisticEdits = {};
  final Set< int > _inFlightEditIds = {};
  final Map< int, Timer > _toggleDebounceTimers = {};
  final Map< int, int > _toggleVersions = {};
  final Set< int > _inFlightToggleIds = {};
  final Set< int > _deletingIds = {};
  final Set< int > _optimisticDeleted = {};
  final Set< int > _autoCleanedIds = {};
  final List< TodoItem > _optimisticAdded = [];
  int _tempIdSeed = -1;

  // 刚点击完成的条目短暂停留原位（480ms），让用户完整看到礼花与划线动画后再沉底排序
  final Set< int > _celebratingIds = {};
  final Map< int, Timer > _celebrateTimers = {};

  String get _partnerName => widget.settings.userRole == "tong" ? "成员B" : "成员A";

  @override
  void dispose() {
    for (final timer in _toggleDebounceTimers.values) {
      timer.cancel();
    }
    _toggleDebounceTimers.clear();
    for (final timer in _celebrateTimers.values) {
      timer.cancel();
    }
    _celebrateTimers.clear();
    _inputCtrl.dispose();
    super.dispose();
  }

  bool _isToggleLocked(int id) {
    return _toggleDebounceTimers.containsKey(id) || _inFlightToggleIds.contains(id);
  }

  List< TodoItem > get _effectiveMyRows {
    final result = < TodoItem >[];
    final existingIds = < int >{};

    for (final raw in widget.myRows) {
      if ((raw["source"] ?? "todo").toString() == "schedule") continue;
      final id = raw["id"] as int;
      existingIds.add(id);

      if (_optimisticDeleted.contains(id)) continue;

      var merged = Map< String, dynamic >.from(raw);

      if (_optimisticEdits.containsKey(id)) {
        final edit = _optimisticEdits[id]!;
        final cloudTitle = raw["title"];
        final cloudDdl = (raw["deadline"] as num?)?.toDouble();
        final targetTitle = edit["title"];
        final targetDdl = (edit["deadline"] as num?)?.toDouble();
        final ddlMatched = (cloudDdl == null && targetDdl == null) ||
            (cloudDdl != null && targetDdl != null && (cloudDdl - targetDdl).abs() < 1.0);

        if (!_inFlightEditIds.contains(id) && cloudTitle == targetTitle && ddlMatched) {
          _optimisticEdits.remove(id);
        } else {
          merged["title"] = targetTitle;
          merged["deadline"] = targetDdl;
        }
      }

      if (_optimisticDone.containsKey(id)) {
        final targetDone = _optimisticDone[id]!;
        if (!_isToggleLocked(id) && (merged["is_done"] == true) == targetDone) {
          _optimisticDone.remove(id);
        } else {
          merged["is_done"] = targetDone;
        }
      }

      result.add(merged);
    }

    _optimisticAdded.removeWhere((item) {
      final realId = item["_realId"] as int?;
      return realId != null && existingIds.contains(realId);
    });

    for (final temp in _optimisticAdded) {
      final id = temp["id"] as int;
      if (_optimisticDeleted.contains(id)) continue;
      final copy = Map< String, dynamic >.from(temp);
      if (_optimisticEdits.containsKey(id)) {
        copy["title"] = _optimisticEdits[id]!["title"];
        copy["deadline"] = _optimisticEdits[id]!["deadline"];
      }
      if (_optimisticDone.containsKey(id)) {
        copy["is_done"] = _optimisticDone[id];
      }
      result.add(copy);
    }

    return result;
  }

  /// 排序规则：未完成（含刚完成正在播放庆祝动画的项）优先 -> 有截止时间优先 -> 截止时间越近越靠前
  int _compareTodoPriority(TodoItem a, TodoItem b) {
    final aId = (a["id"] as int?) ?? 0;
    final bId = (b["id"] as int?) ?? 0;
    final aDone = (a["is_done"] == true) && !_celebratingIds.contains(aId);
    final bDone = (b["is_done"] == true) && !_celebratingIds.contains(bId);
    if (aDone != bDone) {
      return aDone ? 1 : -1;
    }

    final aRawDdl = a["deadline"];
    final bRawDdl = b["deadline"];
    final aDdl = (aRawDdl is num && aRawDdl > 0) ? aRawDdl.toDouble() : null;
    final bDdl = (bRawDdl is num && bRawDdl > 0) ? bRawDdl.toDouble() : null;

    if (aDdl != null && bDdl != null) {
      final cmp = aDdl.compareTo(bDdl);
      if (cmp != 0) return cmp;
    } else if (aDdl != null) {
      return -1;
    } else if (bDdl != null) {
      return 1;
    }

    if (aId.isNegative != bId.isNegative) {
      return aId.isNegative ? 1 : -1;
    }
    if (aId.isNegative && bId.isNegative) {
      return bId.compareTo(aId);
    }
    return aId.compareTo(bId);
  }

  String _formatDeadline(dynamic rawDdl) {
    if (rawDdl == null) return "";
    final ts = (rawDdl as num).toDouble();
    if (ts <= 0) return "";
    final dt = DateTime.fromMillisecondsSinceEpoch((ts * 1000).round());
    final now = DateTime.now();
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    if (dt.year != now.year) {
      return "${dt.year}-$mm-$dd $hh:$min";
    }
    return "$mm-$dd $hh:$min";
  }

  /// 判断待办是否属于“昨日及更早截止且未完成”的次日顺延状态
  bool _isCarriedOverToday(TodoItem row) {
    if (!widget.settings.autoCarryOverTodos) return false;
    if (row["is_done"] == true) return false;
    final rawDdl = row["deadline"];
    if (rawDdl == null) return false;
    final ts = (rawDdl as num).toDouble();
    if (ts <= 0) return false;
    final dt = DateTime.fromMillisecondsSinceEpoch((ts * 1000).round());
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    return dt.isBefore(todayStart);
  }

  bool _isOverdue(TodoItem row) {
    if (row["is_done"] == true) return false;
    // 若开启“未完成待办次日顺延”，前一天及更早的待办视为顺延至今日处理，不标红逾期
    if (_isCarriedOverToday(row)) return false;
    final rawDdl = row["deadline"];
    if (rawDdl == null) return false;
    final ts = (rawDdl as num).toDouble();
    return ts > 0 && DateTime.now().millisecondsSinceEpoch > (ts * 1000).round();
  }

  Future< void > _pickDdl() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _selectedDdl ?? now.add(const Duration(days: 1)),
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 365 * 3)),
    );
    if (d == null || !mounted) return;
    final initialTime = _selectedDdl != null
        ? TimeOfDay(hour: _selectedDdl!.hour, minute: _selectedDdl!.minute)
        : const TimeOfDay(hour: 22, minute: 0);
    final t = await showTimePicker(context: context, initialTime: initialTime);
    if (t == null) return;
    setState(() {
      _selectedDdl = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    });
  }

  Future< void > _showEditDialog(TodoItem row) async {
    final editCtrl = TextEditingController(text: (row["title"] ?? "").toString());
    final rawDdl = row["deadline"];
    DateTime? editingDdl = (rawDdl is num && rawDdl > 0)
        ? DateTime.fromMillisecondsSinceEpoch((rawDdl.toDouble() * 1000).round())
        : null;

    final saved = await showGeneralDialog< bool >(
      context: context,
      barrierDismissible: true,
      barrierLabel: "关闭",
      transitionDuration: const Duration(milliseconds: 240),
      transitionBuilder: (ctx, anim, secondAnim, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween< double >(begin: 0.90, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (ctx, anim, secondAnim) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final ddlLabel = editingDdl == null
              ? "未设置截止时间"
              : "${editingDdl!.year}-${editingDdl!.month.toString().padLeft(2, '0')}-${editingDdl!.day.toString().padLeft(2, '0')} "
              "${editingDdl!.hour.toString().padLeft(2, '0')}:${editingDdl!.minute.toString().padLeft(2, '0')}";

          return AlertDialog(
            title: const Text("修改待办事项"),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: editCtrl,
                    maxLines: 3,
                    minLines: 1,
                    decoration: const InputDecoration(
                      labelText: "待办内容",
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.alarm, size: 17, color: Color(0xFF0284C7)),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                ddlLabel,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: editingDdl != null ? const Color(0xFF0284C7) : Colors.grey,
                                  fontWeight: editingDdl != null ? FontWeight.w600 : FontWeight.normal,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (editingDdl != null)
                              TextButton(
                                onPressed: () => setDialogState(() => editingDdl = null),
                                child: const Text("清除时间", style: TextStyle(color: Colors.redAccent)),
                              ),
                            TextButton(
                              onPressed: () async {
                                final now = DateTime.now();
                                final d = await showDatePicker(
                                  context: ctx,
                                  initialDate: editingDdl ?? now.add(const Duration(days: 1)),
                                  firstDate: now.subtract(const Duration(days: 365)),
                                  lastDate: now.add(const Duration(days: 365 * 3)),
                                );
                                if (d == null || !ctx.mounted) return;
                                final initT = editingDdl != null
                                    ? TimeOfDay(hour: editingDdl!.hour, minute: editingDdl!.minute)
                                    : const TimeOfDay(hour: 22, minute: 0);
                                final t = await showTimePicker(context: ctx, initialTime: initT);
                                if (t == null) return;
                                setDialogState(() {
                                  editingDdl = DateTime(d.year, d.month, d.day, t.hour, t.minute);
                                });
                              },
                              child: Text(editingDdl == null ? "设置时间" : "选择日期时间"),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("取消")),
              FilledButton(
                onPressed: () {
                  if (editCtrl.text.trim().isEmpty) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text("保存"),
              ),
            ],
          );
        },
      ),
    );

    final newTitle = editCtrl.text.trim();
    Future.delayed(const Duration(milliseconds: 350), editCtrl.dispose);

    if (saved != true || newTitle.isEmpty) return;

    final newDlTs = editingDdl != null ? editingDdl!.millisecondsSinceEpoch / 1000.0 : null;
    await _commitEditTodo(row, newTitle, newDlTs);
  }

  Future< void > _commitEditTodo(TodoItem row, String newTitle, double? newDlTs) async {
    final id = row["id"] as int;
    final prevEdit = _optimisticEdits[id];

    setState(() {
      _optimisticEdits[id] = {
        "title": newTitle,
        "deadline": newDlTs,
      };
      if (id.isNegative) {
        row["title"] = newTitle;
        row["deadline"] = newDlTs;
      }
    });

    final targetId = id.isNegative ? (row["_realId"] as int?) : id;
    if (targetId == null) return;

    _inFlightEditIds.add(targetId);
    try {
      await widget.cloud.updateTodo(targetId, title: newTitle, deadline: newDlTs);
      _inFlightEditIds.remove(targetId);
      unawaited(widget.onRefresh());
    } catch (_) {
      _inFlightEditIds.remove(targetId);
      if (!mounted) return;
      setState(() {
        if (prevEdit != null) {
          _optimisticEdits[id] = prevEdit;
        } else {
          _optimisticEdits.remove(id);
        }
      });
      showGoldenToast(context, "修改同步失败", "网络波动，未能保存修改");
    }
  }

  Future< void > _addTodo() async {
    final title = _inputCtrl.text.trim();
    if (title.isEmpty) return;

    unawaited(HapticEngine.instance.lightTap());
    _inputCtrl.clear();
    final dlTs = _selectedDdl != null ? _selectedDdl!.millisecondsSinceEpoch / 1000.0 : null;
    final tempId = _tempIdSeed--;
    final tempRow = < String, dynamic >{
      "id": tempId,
      "owner": widget.settings.userRole,
      "title": title,
      "is_done": false,
      "source": "todo",
      "deadline": dlTs,
    };

    setState(() {
      _selectedDdl = null;
      _optimisticAdded.add(tempRow);
    });

    try {
      final created = await widget.cloud.addTodo(
        widget.settings.userRole,
        tempRow["title"] as String,
        (tempRow["deadline"] as num?)?.toDouble(),
      );
      final realId = created["id"] as int?;
      if (realId != null) {
        tempRow["_realId"] = realId;
        if (_optimisticDeleted.contains(tempId) || _deletingIds.contains(tempId)) {
          unawaited(widget.cloud.deleteTodo(realId));
        } else {
          if (_optimisticEdits.containsKey(tempId)) {
            final edit = _optimisticEdits[tempId]!;
            _optimisticEdits[realId] = edit;
            unawaited(widget.cloud.updateTodo(
              realId,
              title: edit["title"] as String,
              deadline: (edit["deadline"] as num?)?.toDouble(),
            ));
          }
          if (_optimisticDone.containsKey(tempId)) {
            final finalState = _optimisticDone[tempId]!;
            _optimisticDone[realId] = finalState;
            unawaited(_commitToggleToCloud(realId, finalState, _toggleVersions[tempId] ?? 1));
          }
        }
      }
      unawaited(widget.onRefresh());
    } catch (_) {
      if (!mounted) return;
      setState(() => _optimisticAdded.removeWhere((e) => e["id"] == tempId));
      showGoldenToast(context, "同步失败", "网络波动，未能保存「$title」");
    }
  }

  void _toggleTodo(TodoItem row, bool newState) {
    final id = row["id"] as int;
    if (_deletingIds.contains(id)) return;

    final nextVersion = (_toggleVersions[id] ?? 0) + 1;
    _toggleVersions[id] = nextVersion;

    if (newState) {
      unawaited(HapticEngine.instance.completeDoubleTap());
      _celebrateTimers[id]?.cancel();
      _celebratingIds.add(id);
      _celebrateTimers[id] = Timer(const Duration(milliseconds: 480), () {
        _celebrateTimers.remove(id);
        if (mounted) {
          setState(() => _celebratingIds.remove(id));
        }
      });
    } else {
      unawaited(HapticEngine.instance.lightTap());
      _celebrateTimers[id]?.cancel();
      _celebratingIds.remove(id);
    }

    setState(() {
      _optimisticDone[id] = newState;
    });

    if (newState) {
      unawaited(widget.settings.incrementTodoDone());
    }

    _toggleDebounceTimers[id]?.cancel();
    _toggleDebounceTimers[id] = Timer(const Duration(milliseconds: 350), () {
      _toggleDebounceTimers.remove(id);
      final targetId = id.isNegative ? (row["_realId"] as int?) : id;
      if (targetId == null) return;
      unawaited(_commitToggleToCloud(targetId, newState, nextVersion));
    });
  }

  Future< void > _commitToggleToCloud(int targetId, bool finalState, int version) async {
    _inFlightToggleIds.add(targetId);
    try {
      await widget.cloud.toggleTodo(targetId, finalState);
      if (_toggleVersions[targetId] == version || !_toggleVersions.containsKey(targetId)) {
        _inFlightToggleIds.remove(targetId);
        unawaited(widget.onRefresh());
      }
    } catch (_) {
      if (_toggleVersions[targetId] == version || !_toggleVersions.containsKey(targetId)) {
        _inFlightToggleIds.remove(targetId);
        if (!mounted) return;
        setState(() {
          _optimisticDone.remove(targetId);
        });
        showGoldenToast(context, "状态同步失败", "请检查网络连接后重试");
      }
    }
  }

  Future< void > _deleteTodo(TodoItem row) async {
    final id = row["id"] as int;
    if (_deletingIds.contains(id)) return;

    final title = (row["title"] ?? "").toString();

    final confirmed = await showGeneralDialog< bool >(
      context: context,
      barrierDismissible: true,
      barrierLabel: "取消",
      transitionDuration: const Duration(milliseconds: 220),
      transitionBuilder: (ctx, anim, secondAnim, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween< double >(begin: 0.90, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (ctx, anim, secondAnim) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.redAccent),
            SizedBox(width: 8),
            Text("确认删除待办"),
          ],
        ),
        content: Text(
          title.isEmpty ? "确定要删除这条待办事项吗？删除后无法恢复。" : "确定要删除「$title」吗？删除后无法恢复。",
          style: const TextStyle(fontSize: 14),
        ),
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

    if (confirmed != true || !mounted) return;

    HapticFeedback.lightImpact();
    _toggleDebounceTimers[id]?.cancel();
    _toggleDebounceTimers.remove(id);
    _celebrateTimers[id]?.cancel();
    _celebratingIds.remove(id);

    setState(() {
      _deletingIds.add(id);
    });

    Timer(const Duration(milliseconds: 320), () {
      if (!mounted) return;
      setState(() {
        _deletingIds.remove(id);
        _optimisticDeleted.add(id);
      });
    });

    final targetId = id.isNegative ? (row["_realId"] as int?) : id;
    if (targetId == null) return;

    try {
      await widget.cloud.deleteTodo(targetId);
      unawaited(widget.onRefresh());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _deletingIds.remove(id);
        _optimisticDeleted.remove(id);
      });
      showGoldenToast(context, "删除失败", "网络波动，该条待办已恢复");
    }
  }

  void _showAchievementDialog() {
    final unlockedCount = widget.settings.unlockedAchievements.length;
    final milestoneClue = (widget.settings.enableMilestone &&
        widget.settings.milestoneDate != null)
        ? "自 ${widget.settings.formattedMilestoneDate} 起累计${widget.settings.milestoneTitle}天数"
        : "开启重要日子后累计陪伴与自律天数";

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: "关闭",
      transitionDuration: const Duration(milliseconds: 260),
      transitionBuilder: (ctx, anim, secondAnim, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween< double >(begin: 0.88, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (ctx, anim, secondAnim) => AlertDialog(
        title: Text("🏆 专属成就图鉴 ($unlockedCount / 16)"),
        content: SizedBox(
          width: 340,
          height: 360,
          child: ListView(
            children: [
              _achTile("待办执行力", "累计完成待办事项", "act_todos", 5),
              _achTile("心流大师", "累计番茄钟专注分钟数", "act_focus", 4),
              _achTile("朝夕相伴", milestoneClue, "time_days", 5),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("关闭")),
        ],
      ),
    );
  }

  Widget _achTile(String title, String clue, String id, int maxLv) {
    final info = widget.settings.unlockedAchievements[id];
    final lv = (info?["level"] as int?) ?? 0;
    return ListTile(
      leading: Icon(lv > 0 ? Icons.workspace_premium : Icons.lock_outline,
          color: lv > 0 ? const Color(0xFFF59E0B) : Colors.grey),
      title: Text("$title · ${lv > 0 ? '等级$lv/$maxLv' : '未解锁'}"),
      subtitle: Text(clue, style: const TextStyle(fontSize: 12)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        final cleanupDays = widget.settings.completedCleanupDays;
        final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;

        final rawSource = _isPartnerScope
            ? widget.partnerRows.where((r) => (r["source"] ?? "todo").toString() != "schedule").toList()
            : _effectiveMyRows;

        // 关联「已办自动清理」设置：超过 7天/30天 的已完成待办自动隐藏并触发云端清理
        final sourceList = rawSource.where((r) {
          final id = (r["id"] as int?) ?? 0;
          final isDone = r["is_done"] == true;
          if (isDone && cleanupDays > 0 && !_celebratingIds.contains(id)) {
            final updatedAt = (r["updated_at"] as num?)?.toDouble() ?? 0.0;
            if (updatedAt > 0 && (nowSec - updatedAt) > cleanupDays * 86400) {
              if (!_isPartnerScope && !id.isNegative && !_autoCleanedIds.contains(id)) {
                _autoCleanedIds.add(id);
                unawaited(widget.cloud.deleteTodo(id).catchError((_) {}));
              }
              return false;
            }
          }
          return true;
        }).toList();

        final activeForStats = sourceList.where((r) => !_deletingIds.contains(r["id"])).toList();
        final total = activeForStats.length;
        final done = activeForStats.where((r) => r["is_done"] == true).length;
        final progress = total > 0 ? done / total : 0.0;

        final filtered = sourceList.where((r) {
          final id = (r["id"] as int?) ?? 0;
          final isDone = r["is_done"] == true;
          if (_filter == "active") return !isDone || _celebratingIds.contains(id);
          if (_filter == "done") return isDone;
          return true;
        }).toList()
          ..sort(_compareTodoPriority);

        final selectedDdlText = _selectedDdl == null
            ? ""
            : _formatDeadline(_selectedDdl!.millisecondsSinceEpoch / 1000.0);
        final bottomInset = MediaQuery.paddingOf(context).bottom + 92;

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Column(
            children: [
              // 1. 始终粘连在最顶端的待办进度条框，不随下方待办列表滚动
              RepaintBoundary(
                child: StaggeredEntrance(
                  index: 0,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    margin: EdgeInsets.only(bottom: _isPinned ? 6 : 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: _isPinned
                          ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ]
                          : const [],
                    ),
                    child: SpringPressWrapper(
                      onTap: _showAchievementDialog,
                      child: GlassCard(
                        child: Row(
                          children: [
                            VividProgressRing(
                              progress: progress,
                              isTong: _isPartnerScope
                                  ? widget.settings.userRole != "tong"
                                  : widget.settings.userRole == "tong",
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 240),
                                    child: Align(
                                      key: ValueKey< bool >(_isPartnerScope),
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        _isPartnerScope ? "$_partnerName的待办（只读）" : "科研与日常待办",
                                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, fontFamily: "FangSong"),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 220),
                                    child: Align(
                                      key: ValueKey< String >("$done-$total"),
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        total == 0 ? "暂无任务 · 下拉可手动刷新" : "已完成 $done / $total 项",
                                        style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: "切换列表/3D块状卡片",
                              onPressed: () => setState(() => _isGridMode = !_isGridMode),
                              icon: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 260),
                                transitionBuilder: (child, anim) => RotationTransition(
                                  turns: Tween< double >(begin: 0.75, end: 1.0).animate(anim),
                                  child: FadeTransition(opacity: anim, child: child),
                                ),
                                child: Icon(
                                  _isGridMode ? Icons.view_list : Icons.grid_view_rounded,
                                  key: ValueKey< bool >(_isGridMode),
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

              // 2. 下方筛选栏、新建输入框与待办任务列表（向上滚动从进度条框下方滑过）
              Expanded(
                child: NotificationListener< ScrollNotification >(
                  onNotification: _onListScroll,
                  child: RefreshIndicator(
                    onRefresh: widget.onRefresh,
                    child: ListView(
                      padding: EdgeInsets.only(top: 2, bottom: bottomInset),
                      children: [
                        StaggeredEntrance(
                          index: 1,
                          child: Row(
                            children: [
                              ChoiceChip(
                                label: const Text("我的待办"),
                                selected: !_isPartnerScope,
                                onSelected: (_) => setState(() => _isPartnerScope = false),
                              ),
                              const SizedBox(width: 8),
                              ChoiceChip(
                                label: Text("$_partnerName的"),
                                selected: _isPartnerScope,
                                onSelected: (_) => setState(() => _isPartnerScope = true),
                              ),
                              const Spacer(),
                              DropdownButton< String >(
                                value: _filter,
                                underline: const SizedBox(),
                                items: const [
                                  DropdownMenuItem< String >(value: "all", child: Text("全部")),
                                  DropdownMenuItem< String >(value: "active", child: Text("进行中")),
                                  DropdownMenuItem< String >(value: "done", child: Text("已完成")),
                                ],
                                onChanged: (v) => setState(() => _filter = v ?? "all"),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        if (!_isPartnerScope)
                          RepaintBoundary(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: GlassCard(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: _inputCtrl,
                                            textInputAction: TextInputAction.done,
                                            onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                                            decoration: const InputDecoration(
                                              hintText: "在我这儿记一条新待办",
                                              border: InputBorder.none,
                                              isDense: true,
                                            ),
                                            onSubmitted: (_) => _addTodo(),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: _selectedDdl == null ? "设置截止时间" : "修改截止时间",
                                          icon: Icon(
                                            Icons.alarm,
                                            color: _selectedDdl != null ? const Color(0xFF0284C7) : Colors.grey,
                                          ),
                                          onPressed: _pickDdl,
                                        ),
                                        SciFiButton(text: "添加", icon: Icons.add, isPrimary: true, onPressed: _addTodo),
                                      ],
                                    ),
                                    if (_selectedDdl != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF0284C7).withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(
                                              color: const Color(0xFF0284C7).withValues(alpha: 0.45),
                                              width: 1,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(Icons.event_available, size: 15, color: Color(0xFF0284C7)),
                                              const SizedBox(width: 6),
                                              GestureDetector(
                                                onTap: _pickDdl,
                                                child: Text(
                                                  "截止时间：$selectedDdlText（点击修改）",
                                                  style: const TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: Color(0xFF0284C7),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              GestureDetector(
                                                onTap: () => setState(() => _selectedDdl = null),
                                                child: const Icon(Icons.cancel, size: 16, color: Color(0xFF0284C7)),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 300),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, anim) {
                            return FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween< Offset >(
                                  begin: const Offset(0.0, 0.03),
                                  end: Offset.zero,
                                ).animate(anim),
                                child: child,
                              ),
                            );
                          },
                          child: _isGridMode
                              ? GridView.builder(
                            key: ValueKey< String >("grid-$_isPartnerScope-$_filter"),
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: MediaQuery.sizeOf(context).width >= 720 ? 3 : 2,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 10,
                              childAspectRatio: 1.35,
                            ),
                            itemCount: filtered.length,
                            itemBuilder: (ctx, i) {
                              final row = filtered[i];
                              final rowId = (row["id"] as int?) ?? 0;
                              return RepaintBoundary(
                                key: ValueKey< Object >("grid-item-$rowId"),
                                child: StaggeredEntrance(
                                  index: i,
                                  child: _TiltBlockCard(
                                    row: row,
                                    ddlText: _formatDeadline(row["deadline"]),
                                    overdue: _isOverdue(row),
                                    carriedOver: _isCarriedOverToday(row),
                                    readonly: _isPartnerScope,
                                    isDeleting: _deletingIds.contains(rowId),
                                    onToggle: (done) => _toggleTodo(row, done),
                                    onEdit: () => _showEditDialog(row),
                                    onDelete: () => _deleteTodo(row),
                                  ),
                                ),
                              );
                            },
                          )
                              : Column(
                            key: ValueKey< String >("list-$_isPartnerScope-$_filter"),
                            children: [
                              for (int i = 0; i < filtered.length; i++)
                                RepaintBoundary(
                                  key: ValueKey< Object >("list-item-${filtered[i]["id"]}"),
                                  child: _TodoListRow(
                                    row: filtered[i],
                                    index: i,
                                    ddlText: _formatDeadline(filtered[i]["deadline"]),
                                    overdue: _isOverdue(filtered[i]),
                                    carriedOver: _isCarriedOverToday(filtered[i]),
                                    readonly: _isPartnerScope,
                                    isDeleting: _deletingIds.contains(filtered[i]["id"]),
                                    onToggle: (done) => _toggleTodo(filtered[i], done),
                                    onEdit: () => _showEditDialog(filtered[i]),
                                    onDelete: () => _deleteTodo(filtered[i]),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Builder(
                          builder: (ctx) => SizedBox(height: MediaQuery.viewInsetsOf(ctx).bottom),
                        ),
                      ],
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

/// 条式待办卡片：自带弹性对勾、礼花粒子爆发、翠绿流光扫过、左至右动态划线 + 侧滑折叠删除退场
class _TodoListRow extends StatefulWidget {
  final TodoItem row;
  final int index;
  final String ddlText;
  final bool overdue;
  final bool carriedOver;
  final bool readonly;
  final bool isDeleting;
  final void Function(bool) onToggle;
  final VoidCallback onEdit;
  final Future< void > Function() onDelete;

  const _TodoListRow({
    required this.row,
    required this.index,
    required this.ddlText,
    required this.overdue,
    this.carriedOver = false,
    required this.readonly,
    required this.isDeleting,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State< _TodoListRow > createState() => _TodoListRowState();
}

class _TodoListRowState extends State< _TodoListRow > with TickerProviderStateMixin {
  late final AnimationController _completeCtrl;
  late final AnimationController _deleteCtrl;

  @override
  void initState() {
    super.initState();
    final isDone = widget.row["is_done"] == true;
    _completeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
      value: isDone ? 1.0 : 0.0,
    );
    _deleteCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: widget.isDeleting ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant _TodoListRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasDone = oldWidget.row["is_done"] == true;
    final isDone = widget.row["is_done"] == true;
    if (!wasDone && isDone) {
      _completeCtrl.forward(from: 0.0);
    } else if (wasDone && !isDone) {
      _completeCtrl.reverse();
    }

    if (!oldWidget.isDeleting && widget.isDeleting) {
      _deleteCtrl.forward(from: 0.0);
    } else if (oldWidget.isDeleting && !widget.isDeleting) {
      _deleteCtrl.reverse();
    }
  }

  @override
  void dispose() {
    _completeCtrl.dispose();
    _deleteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDone = widget.row["is_done"] == true;

    return StaggeredEntrance(
      index: widget.index,
      child: AnimatedBuilder(
        animation: _deleteCtrl,
        builder: (context, child) {
          final dt = CurvedAnimation(parent: _deleteCtrl, curve: Curves.easeInOutCubic).value;
          final heightFactor = (1.0 - dt).clamp(0.0, 1.0);
          final opacity = (1.0 - dt * 1.25).clamp(0.0, 1.0);
          final scale = 1.0 - dt * 0.08;
          final slideX = dt * 0.16;

          return ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: heightFactor,
              child: Opacity(
                opacity: opacity,
                child: FractionalTranslation(
                  translation: Offset(slideX, 0.0),
                  child: Transform.scale(
                    scale: scale,
                    child: child,
                  ),
                ),
              ),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SpringPressWrapper(
            pressedScale: 0.985,
            onTap: (widget.readonly || widget.isDeleting) ? null : widget.onEdit,
            child: AnimatedBuilder(
              animation: _completeCtrl,
              builder: (context, child) {
                final t = _completeCtrl.value;
                final popScale = t > 0 && t < 1.0
                    ? 1.0 + math.sin(t * math.pi) * 0.018
                    : 1.0;
                return Transform.scale(
                  scale: popScale,
                  child: _CompletionShimmerSweep(
                    progress: t,
                    child: child!,
                  ),
                );
              },
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 280),
                opacity: isDone ? 0.74 : 1.0,
                child: GlassCard(
                  showAccentBar: true,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(
                    children: [
                      _AnimatedCelebrationCheck(
                        isDone: isDone,
                        readonly: widget.readonly || widget.isDeleting,
                        progress: _completeCtrl,
                        onTap: () => widget.onToggle(!isDone),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _AnimatedStrikeText(
                              text: (widget.row["title"] ?? "").toString(),
                              progress: _completeCtrl,
                              isDone: isDone,
                              baseStyle: const TextStyle(fontSize: 14, height: 1.35),
                            ),
                            if (widget.ddlText.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  Icon(
                                    widget.carriedOver ? Icons.forward_rounded : Icons.schedule,
                                    size: 12,
                                    color: isDone
                                        ? Colors.grey
                                        : (widget.overdue
                                        ? Colors.redAccent
                                        : (widget.carriedOver
                                        ? const Color(0xFFF59E0B)
                                        : const Color(0xFF0284C7))),
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      isDone
                                          ? "已完成 · ${widget.ddlText}"
                                          : (widget.overdue
                                          ? "已逾期 · ${widget.ddlText}"
                                          : (widget.carriedOver
                                          ? "已顺延至今日 · 原定 ${widget.ddlText}"
                                          : "截止 · ${widget.ddlText}")),
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: isDone
                                            ? Colors.grey
                                            : (widget.overdue
                                            ? Colors.redAccent
                                            : (widget.carriedOver
                                            ? const Color(0xFFF59E0B)
                                            : const Color(0xFF0284C7))),
                                        fontWeight: (!isDone && (widget.overdue || widget.carriedOver))
                                            ? FontWeight.w600
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (!widget.readonly) ...[
                        IconButton(
                          tooltip: "编辑内容与时间",
                          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.edit_outlined, size: 19, color: Color(0xFF0284C7)),
                          onPressed: widget.isDeleting ? null : widget.onEdit,
                        ),
                        IconButton(
                          tooltip: "删除",
                          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.delete_outline, size: 20, color: Colors.redAccent),
                          onPressed: widget.isDeleting ? null : widget.onDelete,
                        ),
                      ],
                    ],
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

/// 块式 3D 卡片：点击完成触发立体点头与礼花粒子，删除触发旋落缩小淡出退场
class _TiltBlockCard extends StatefulWidget {
  final TodoItem row;
  final String ddlText;
  final bool overdue;
  final bool carriedOver;
  final bool readonly;
  final bool isDeleting;
  final void Function(bool) onToggle;
  final VoidCallback onEdit;
  final Future< void > Function() onDelete;

  const _TiltBlockCard({
    required this.row,
    required this.ddlText,
    required this.overdue,
    this.carriedOver = false,
    required this.readonly,
    required this.isDeleting,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State< _TiltBlockCard > createState() => _TiltBlockCardState();
}

class _TiltBlockCardState extends State< _TiltBlockCard > with TickerProviderStateMixin {
  double _rx = 0;
  double _ry = 0;
  bool _pressed = false;
  late final AnimationController _completeCtrl;
  late final AnimationController _deleteCtrl;

  @override
  void initState() {
    super.initState();
    final isDone = widget.row["is_done"] == true;
    _completeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 540),
      value: isDone ? 1.0 : 0.0,
    );
    _deleteCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: widget.isDeleting ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant _TiltBlockCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasDone = oldWidget.row["is_done"] == true;
    final isDone = widget.row["is_done"] == true;
    if (!wasDone && isDone) {
      _completeCtrl.forward(from: 0.0);
    } else if (wasDone && !isDone) {
      _completeCtrl.reverse();
    }

    if (!oldWidget.isDeleting && widget.isDeleting) {
      _deleteCtrl.forward(from: 0.0);
    } else if (oldWidget.isDeleting && !widget.isDeleting) {
      _deleteCtrl.reverse();
    }
  }

  @override
  void dispose() {
    _completeCtrl.dispose();
    _deleteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDone = widget.row["is_done"] == true;
    return AnimatedBuilder(
      animation: _deleteCtrl,
      builder: (context, child) {
        final dt = CurvedAnimation(parent: _deleteCtrl, curve: Curves.easeInBack).value;
        final opacity = (1.0 - dt * 1.15).clamp(0.0, 1.0);
        final scale = (1.0 - dt * 0.28).clamp(0.0, 1.0);
        final tiltZ = dt * 0.08;

        return Opacity(
          opacity: opacity,
          child: Transform.rotate(
            angle: tiltZ,
            child: Transform.scale(
              scale: scale,
              child: child,
            ),
          ),
        );
      },
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onPanUpdate: (d) {
          setState(() {
            _ry = (_ry + d.delta.dx * 0.008).clamp(-0.22, 0.22);
            _rx = (_rx - d.delta.dy * 0.008).clamp(-0.22, 0.22);
          });
        },
        onPanEnd: (_) => setState(() {
          _rx = 0;
          _ry = 0;
        }),
        onTap: () {
          if (widget.isDeleting) return;
          if (widget.readonly) {
            showGoldenToast(context, "只读模式", "正在查看对方的待办，无法直接修改哦~");
          } else {
            widget.onToggle(!isDone);
          }
        },
        onLongPress: () {
          if (!widget.readonly && !widget.isDeleting) {
            widget.onEdit();
          }
        },
        child: AnimatedScale(
          scale: _pressed ? 0.95 : 1.0,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: AnimatedBuilder(
            animation: _completeCtrl,
            builder: (context, child) {
              final t = _completeCtrl.value;
              final celebrateNod = (t > 0 && t < 1.0) ? math.sin(t * math.pi * 2) * 0.08 * (1.0 - t) : 0.0;
              final celebratePop = (t > 0 && t < 1.0) ? 1.0 + math.sin(t * math.pi) * 0.035 : 1.0;

              return Transform.scale(
                scale: celebratePop,
                child: TweenAnimationBuilder< Offset >(
                  tween: Tween(begin: Offset.zero, end: Offset(_rx + celebrateNod, _ry)),
                  duration: const Duration(milliseconds: 160),
                  builder: (context, offset, innerChild) {
                    final m = Matrix4.identity()
                      ..setEntry(3, 2, 0.0015)
                      ..rotateX(offset.dx)
                      ..rotateY(offset.dy);
                    return Transform(alignment: Alignment.center, transform: m, child: innerChild);
                  },
                  child: _CompletionShimmerSweep(
                    progress: t,
                    borderRadius: 16,
                    child: child!,
                  ),
                ),
              );
            },
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 280),
              opacity: isDone ? 0.76 : 1.0,
              child: GlassCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Stack(
                          alignment: Alignment.center,
                          clipBehavior: Clip.none,
                          children: [
                            AnimatedBuilder(
                              animation: _completeCtrl,
                              builder: (context, _) {
                                if (_completeCtrl.value <= 0.0 || _completeCtrl.value >= 1.0) {
                                  return const SizedBox.shrink();
                                }
                                return CustomPaint(
                                  size: const Size(44, 24),
                                  painter: _SparkleBurstPainter(progress: _completeCtrl.value),
                                );
                              },
                            ),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 260),
                              curve: Curves.easeOutCubic,
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: (isDone ? const Color(0xFF10B981) : const Color(0xFF0284C7)).withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 240),
                                    transitionBuilder: (child, anim) => ScaleTransition(scale: anim, child: child),
                                    child: Icon(
                                      isDone ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                                      key: ValueKey< bool >(isDone),
                                      size: 12,
                                      color: isDone ? const Color(0xFF10B981) : const Color(0xFF0284C7),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    isDone ? "已完成" : "进行中",
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold, fontFamily: "FangSong",
                                      color: isDone ? const Color(0xFF10B981) : const Color(0xFF0284C7),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        if (!widget.readonly) ...[
                          GestureDetector(
                            onTap: widget.isDeleting ? null : widget.onEdit,
                            child: const Icon(Icons.edit_outlined, size: 16, color: Color(0xFF0284C7)),
                          ),
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: widget.isDeleting ? null : widget.onDelete,
                            child: const Icon(Icons.delete_outline, size: 17, color: Colors.grey),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: _AnimatedStrikeText(
                        text: (widget.row["title"] ?? "").toString(),
                        progress: _completeCtrl,
                        isDone: isDone,
                        maxLines: 3,
                        baseStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.35),
                      ),
                    ),
                    if (widget.ddlText.isNotEmpty)
                      Text(
                        widget.carriedOver ? "已顺延 · ${widget.ddlText}" : widget.ddlText,
                        style: TextStyle(
                          fontSize: 11,
                          color: isDone
                              ? Colors.grey
                              : (widget.overdue
                              ? Colors.redAccent
                              : (widget.carriedOver
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFF0284C7))),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 自定义弹性勾选按钮：自带路径描边对勾 + 光圈波纹 + 6 颗彩色星芒粒子爆发
class _AnimatedCelebrationCheck extends StatelessWidget {
  final bool isDone;
  final bool readonly;
  final Animation< double > progress;
  final VoidCallback onTap;

  const _AnimatedCelebrationCheck({
    required this.isDone,
    required this.readonly,
    required this.progress,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: readonly ? null : onTap,
      child: SizedBox(
        width: 36,
        height: 36,
        child: AnimatedBuilder(
          animation: progress,
          builder: (context, _) {
            final t = progress.value;
            final bounceScale = t == 0.0
                ? 1.0
                : (t < 0.45
                ? 1.0 + (t / 0.45) * 0.24
                : 1.24 - ((t - 0.45) / 0.55) * 0.24);

            return Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                if (t > 0.0 && t < 1.0)
                  CustomPaint(
                    size: const Size(44, 44),
                    painter: _SparkleBurstPainter(progress: t),
                  ),
                Transform.scale(
                  scale: bounceScale,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      gradient: t > 0.05
                          ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color.lerp(Colors.transparent, const Color(0xFF10B981), t.clamp(0.0, 1.0))!,
                          Color.lerp(Colors.transparent, const Color(0xFF059669), t.clamp(0.0, 1.0))!,
                        ],
                      )
                          : null,
                      border: Border.all(
                        color: t > 0.05
                            ? const Color(0xFF10B981)
                            : (readonly ? Colors.grey.shade400 : const Color(0xFF0284C7).withValues(alpha: 0.65)),
                        width: 1.8,
                      ),
                    ),
                    child: t > 0.05
                        ? CustomPaint(
                      painter: _CheckMarkPathPainter(
                        progress: ((t - 0.05) / 0.55).clamp(0.0, 1.0),
                      ),
                    )
                        : null,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 勾选框内的对勾路径绘制器
class _CheckMarkPathPainter extends CustomPainter {
  final double progress;
  _CheckMarkPathPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = 2.3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final p1 = Offset(size.width * 0.24, size.height * 0.52);
    final p2 = Offset(size.width * 0.43, size.height * 0.71);
    final p3 = Offset(size.width * 0.77, size.height * 0.31);

    final path = Path()..moveTo(p1.dx, p1.dy);
    if (progress < 0.4) {
      final segT = progress / 0.4;
      path.lineTo(
        p1.dx + (p2.dx - p1.dx) * segT,
        p1.dy + (p2.dy - p1.dy) * segT,
      );
    } else {
      path.lineTo(p2.dx, p2.dy);
      final segT = (progress - 0.4) / 0.6;
      path.lineTo(
        p2.dx + (p3.dx - p2.dx) * segT,
        p2.dy + (p3.dy - p2.dy) * segT,
      );
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _CheckMarkPathPainter old) => old.progress != progress;
}

/// 礼花光波与星芒粒子爆发绘制器
class _SparkleBurstPainter extends CustomPainter {
  final double progress;
  _SparkleBurstPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final fade = (1.0 - progress).clamp(0.0, 1.0);

    final ringRadius = 10.0 + progress * 14.0;
    canvas.drawCircle(
      center,
      ringRadius,
      Paint()
        ..color = const Color(0xFF10B981).withValues(alpha: fade * 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0 * fade,
    );

    const colors = [
      Color(0xFF10B981),
      Color(0xFF38BDF8),
      Color(0xFFF59E0B),
      Color(0xFF34D399),
      Color(0xFF0284C7),
      Color(0xFFFBBF24),
    ];
    for (int i = 0; i < 6; i++) {
      final angle = (i * 60.0 - 30.0) * math.pi / 180.0;
      final dist = 11.0 + progress * 13.0;
      final pos = Offset(
        center.dx + math.cos(angle) * dist,
        center.dy + math.sin(angle) * dist,
      );
      canvas.drawCircle(
        pos,
        2.3 * fade,
        Paint()..color = colors[i % colors.length].withValues(alpha: fade * 0.9),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SparkleBurstPainter old) => old.progress != progress;
}

/// 完成瞬间的表面翠绿流光扫过特效
class _CompletionShimmerSweep extends StatelessWidget {
  final double progress;
  final double borderRadius;
  final Widget child;

  const _CompletionShimmerSweep({
    required this.progress,
    this.borderRadius = 14,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (progress <= 0.0 || progress >= 1.0) {
      return child;
    }
    final sweepPos = -0.6 + progress * 2.2;
    final alpha = math.sin(progress * math.pi) * 0.24;

    return Stack(
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(borderRadius),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment(sweepPos - 0.5, -0.3),
                    end: Alignment(sweepPos + 0.5, 0.3),
                    colors: [
                      Colors.transparent,
                      const Color(0xFF10B981).withValues(alpha: alpha),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 动态划线文字：完成时删除线从左到右平滑划过文字
class _AnimatedStrikeText extends StatelessWidget {
  final String text;
  final Animation< double > progress;
  final bool isDone;
  final int? maxLines;
  final TextStyle baseStyle;

  const _AnimatedStrikeText({
    required this.text,
    required this.progress,
    required this.isDone,
    this.maxLines,
    required this.baseStyle,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = Theme.of(context).textTheme.bodyMedium?.color ?? Colors.black87;
    return AnimatedBuilder(
      animation: progress,
      builder: (context, _) {
        final t = progress.value;
        final textColor = Color.lerp(activeColor, Colors.grey, t)!;

        return Stack(
          alignment: Alignment.centerLeft,
          children: [
            Text(
              text,
              maxLines: maxLines,
              overflow: maxLines != null ? TextOverflow.ellipsis : null,
              style: baseStyle.copyWith(color: textColor),
            ),
            if (t > 0.02)
              Positioned.fill(
                child: IgnorePointer(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: t.clamp(0.0, 1.0),
                    child: Center(
                      child: Container(
                        height: 1.5,
                        decoration: BoxDecoration(
                          color: Colors.grey.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(1),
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
}
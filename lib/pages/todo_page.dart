import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_settings.dart';
import '../services/auth_space_service.dart';
import '../services/cloud_todo_service.dart';
import '../services/haptic_engine.dart';
import '../widgets/aegis_bubble_dropdown.dart';
import '../widgets/christmas_decor.dart';
import '../widgets/glass_card.dart';
import '../widgets/vivid_progress_ring.dart';
import '../widgets/golden_toast.dart';
import '../widgets/fluent_motion.dart';
import '../services/desktop_widget_service.dart';
import '../widgets/aegis_date_time_picker.dart';
import '../widgets/fireworks_overlay.dart';

typedef TodoItem = Map<String, dynamic>;

class TodoPage extends StatefulWidget {
  final AppSettings settings;
  final CloudTodoService cloud;
  final List<TodoItem> myRows;
  final List<TodoItem> partnerRows;
  final Future<void> Function() onRefresh;
  final ValueChanged<bool>? onScrollCollapseChanged;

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
  State<TodoPage> createState() => _TodoPageState();
}

class _TodoPageState extends State<TodoPage>
    with SingleTickerProviderStateMixin {
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _listScrollCtrl = ScrollController();
  final GlobalKey _reorderSliverKey = GlobalKey();
  bool _isPartnerScope = false;
  bool _isGridMode = false;
  String _filter = "all";
  DateTime? _selectedDdl;
  bool _isPinned = false;

  // 条式 ↔ 3D 块式切换动画控制
  late final AnimationController _modeCtrl;
  late final Animation<double> _modeCurve;
  bool _isSwitchingMode = false;

  // 仅在首次打开页面时播放列表交错入场动画，避免后续拖拽重排时整页闪烁
  bool _enableEntranceAnim = true;
  Timer? _entranceGuardTimer;

  // 自定义拖拽排序顺序缓存（持久化到本地，防止定时云端轮询覆盖用户手动排序）
  List<int> _customOrderIds = [];
  String? _loadedOrderUid;

  // 跨分组错误拖放时的肉眼可见平移动画状态
  List<int>? _tempPreviewOrderIds;
  final Map<int, double> _returnSlideOffsets = {};
  final Map<int, int> _returnSlideTokens = {};
  int? _returningLeaderId;
  int _returnBatchSeed = 0;
  Timer? _snapBackTimer;
  Timer? _clearReturnStateTimer;

  @override
  void initState() {
    super.initState();
    _modeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 140),
      value: 1.0,
    );
    _modeCurve = CurvedAnimation(
      parent: _modeCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    unawaited(_ensureCustomOrderLoaded());
    _entranceGuardTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted && _enableEntranceAnim) {
        setState(() => _enableEntranceAnim = false);
      }
    });
  }

  Future<void> _toggleViewMode() async {
    if (_isSwitchingMode) return;
    _isSwitchingMode = true;
    unawaited(HapticEngine.instance.mechanicalTick());

    if (_listScrollCtrl.hasClients && _listScrollCtrl.offset > 0) {
      unawaited(
        _listScrollCtrl.animateTo(
          0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        ),
      );
    }

    // 阶段 1：当前视图快速淡出微缩
    await _modeCtrl.reverse(from: 1.0);
    if (!mounted) {
      _isSwitchingMode = false;
      return;
    }

    // 阶段 2：无感切换 Sliver 布局
    widget.onScrollCollapseChanged?.call(false);
    setState(() {
      _isPinned = false;
      _enableEntranceAnim = false;
      _isGridMode = !_isGridMode;
    });

    // 阶段 3：新视图丝滑淡入并轻微上浮落位
    await _modeCtrl.forward(from: 0.0);
    _isSwitchingMode = false;
  }

  String get _customOrderStorageKey =>
      "aegis_todo_custom_order_${AuthSpaceService.instance.userId ?? 'guest'}";

  Future<void> _ensureCustomOrderLoaded() async {
    final currentUid = AuthSpaceService.instance.userId ?? "guest";
    if (_loadedOrderUid == currentUid) return;
    _loadedOrderUid = currentUid;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_customOrderStorageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = (jsonDecode(raw) as List<dynamic>)
            .map((e) => (e as num).toInt())
            .toList();
        if (mounted) {
          setState(() => _customOrderIds = decoded);
        }
      } else if (mounted) {
        setState(() => _customOrderIds = []);
      }
    } catch (_) {}
  }

  Future<void> _saveCustomOrder() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_customOrderStorageKey, jsonEncode(_customOrderIds));
    } catch (_) {}
  }

  int _customOrderIndex(TodoItem item) {
    if (_customOrderIds.isEmpty) return -1;
    final id = item["id"] as int?;
    if (id != null) {
      final idx = _customOrderIds.indexOf(id);
      if (idx != -1) return idx;
    }
    final realId = item["_realId"] as int?;
    if (realId != null) {
      return _customOrderIds.indexOf(realId);
    }
    return -1;
  }

  double _measureAverageRowPitch(int itemCount) {
    if (itemCount <= 0) return 70.0;
    final ro = _reorderSliverKey.currentContext?.findRenderObject();
    if (ro is RenderSliverList && ro.geometry != null) {
      final totalExtent = ro.geometry!.scrollExtent;
      if (totalExtent > 20.0) {
        return totalExtent / itemCount;
      }
    }
    return 70.0;
  }

  void _onReorderTodos(
      List<TodoItem> currentFiltered, int oldIndex, int newIndex) {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= currentFiltered.length ||
        newIndex < 0 ||
        newIndex >= currentFiltered.length) {
      return;
    }

    final movedItem = currentFiltered[oldIndex];
    final movedId = (movedItem["_realId"] as int?) ?? (movedItem["id"] as int?);
    final movedDone = (movedItem["is_done"] == true) &&
        !_celebratingIds.contains(movedItem["id"]);

    // 找出同状态分组的有效索引范围（进行中在上，已完成在下）
    final sameGroupIndices = <int>[];
    for (int i = 0; i < currentFiltered.length; i++) {
      final itemDone = (currentFiltered[i]["is_done"] == true) &&
          !_celebratingIds.contains(currentFiltered[i]["id"]);
      if (itemDone == movedDone) {
        sameGroupIndices.add(i);
      }
    }
    if (sameGroupIndices.isEmpty) return;

    // 检测是否把“未完成”拖进“已完成”区域，或把“已完成”拖到“未完成”上方
    final isCrossGroup =
        newIndex < sameGroupIndices.first || newIndex > sameGroupIndices.last;

    if (isCrossGroup) {
      unawaited(HapticEngine.instance.lightTap());
      showGoldenToast(
        context,
        "不能跨状态混排",
        movedDone ? "已完成的待办不能排到未完成上方哦" : "未完成的待办不能排到已完成下方哦",
      );

      if (movedId == null) return;

      final rowPitch = _measureAverageRowPitch(currentFiltered.length);

      // 阶段 1：先让 3D 代理卡片在松手槽位平稳落地（260ms），避免代理消失瞬间出现空位断层
      final previewList = List<TodoItem>.from(currentFiltered);
      final dragged = previewList.removeAt(oldIndex);
      previewList.insert(newIndex, dragged);

      final previewIds = <int>[];
      for (final row in previewList) {
        final id = (row["_realId"] as int?) ?? (row["id"] as int?);
        if (id != null && !previewIds.contains(id)) {
          previewIds.add(id);
        }
      }

      _snapBackTimer?.cancel();
      _clearReturnStateTimer?.cancel();
      setState(() {
        _enableEntranceAnim = false;
        _returningLeaderId = movedId;
        _tempPreviewOrderIds = previewIds;
      });

      // 阶段 2：代理卡片落地后，同时在 initState 与 didUpdateWidget 注入起始位移，启动 700ms 肉眼可见平移动画
      _snapBackTimer = Timer(const Duration(milliseconds: 260), () {
        if (!mounted) return;

        _returnBatchSeed++;
        final batchToken = _returnBatchSeed;
        final nextOffsets = <int, double>{};
        final nextTokens = <int, int>{};

        nextOffsets[movedId] = (newIndex - oldIndex) * rowPitch;
        nextTokens[movedId] = batchToken;

        if (oldIndex < newIndex) {
          for (int k = oldIndex; k < newIndex; k++) {
            final row = previewList[k];
            final rId = (row["_realId"] as int?) ?? (row["id"] as int?);
            if (rId != null) {
              nextOffsets[rId] = -rowPitch;
              nextTokens[rId] = batchToken;
            }
          }
        } else {
          for (int k = newIndex + 1; k <= oldIndex; k++) {
            final row = previewList[k];
            final rId = (row["_realId"] as int?) ?? (row["id"] as int?);
            if (rId != null) {
              nextOffsets[rId] = rowPitch;
              nextTokens[rId] = batchToken;
            }
          }
        }

        setState(() {
          _tempPreviewOrderIds = null;
          _returnSlideOffsets
            ..clear()
            ..addAll(nextOffsets);
          _returnSlideTokens.addAll(nextTokens);
        });

        // 动画播放完毕后清理高亮与偏移缓存
        _clearReturnStateTimer = Timer(const Duration(milliseconds: 760), () {
          if (!mounted) return;
          setState(() {
            _returningLeaderId = null;
            _returnSlideOffsets.clear();
          });
        });
      });
      return;
    }

    // 正常同状态分组内的重排
    final reordered = List<TodoItem>.from(currentFiltered);
    final dragged = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, dragged);

    final reorderedIds = <int>[];
    for (final row in reordered) {
      final id = (row["_realId"] as int?) ?? (row["id"] as int?);
      if (id != null && !reorderedIds.contains(id)) {
        reorderedIds.add(id);
      }
    }

    // 合并保留当前筛选视图外（如仅看“进行中”时被隐藏的“已完成”项）的既有顺序
    final mergedOrder = <int>[];
    final reorderedSet = reorderedIds.toSet();
    for (final id in _customOrderIds) {
      if (!reorderedSet.contains(id)) {
        mergedOrder.add(id);
      }
    }
    mergedOrder.insertAll(0, reorderedIds);

    HapticFeedback.lightImpact();
    setState(() {
      _enableEntranceAnim = false;
      _tempPreviewOrderIds = null;
      _returningLeaderId = null;
      _returnSlideOffsets.clear();
      _customOrderIds = mergedOrder;
    });
    unawaited(_saveCustomOrder());
  }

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
  final Map<int, bool> _optimisticDone = {};
  final Map<int, Map<String, dynamic>> _optimisticEdits = {};
  final Set<int> _inFlightEditIds = {};
  final Map<int, Timer> _toggleDebounceTimers = {};
  final Map<int, int> _toggleVersions = {};
  final Set<int> _inFlightToggleIds = {};
  final Set<int> _deletingIds = {};
  final Set<int> _optimisticDeleted = {};
  final Set<int> _restoringIds = {};
  final Set<int> _autoCleanedIds = {};
  final List<TodoItem> _optimisticAdded = [];
  // 待撤销的删除任务（延迟 4.5 秒提交云端，期间点「撤销」可瞬间零延迟恢复）
  OverlayEntry? _undoOverlayEntry;
  Timer? _pendingDeleteTimer;
  int? _pendingDeleteId;
  int? _pendingDeleteTargetId;
  int? _pendingDeleteOrderIndex;
  // 保持临时条目与云端真实 ID 的组件 Key 一致，消除保存后二次入场闪烁
  final Map<int, String> _realIdToStableKey = {};
  int _tempIdSeed = -1;

  // 刚点击完成的条目短暂停留原位（480ms），让用户完整看到礼花与划线动画后再沉底排序
  final Set<int> _celebratingIds = {};
  final Map<int, Timer> _celebrateTimers = {};

  String get _partnerName =>
      AuthSpaceService.instance.partnerNickname ?? "搭档";

  @override
  void dispose() {
    _flushPendingDelete();
    _modeCtrl.dispose();
    _entranceGuardTimer?.cancel();
    _snapBackTimer?.cancel();
    _clearReturnStateTimer?.cancel();
    for (final timer in _toggleDebounceTimers.values) {
      timer.cancel();
    }
    _toggleDebounceTimers.clear();
    for (final timer in _celebrateTimers.values) {
      timer.cancel();
    }
    _celebrateTimers.clear();
    _listScrollCtrl.dispose();
    _inputCtrl.dispose();
    super.dispose();
  }

  void _syncDesktopWidget() {
    final effectiveMine = _effectiveMyRows
        .where((r) => !_deletingIds.contains(r["id"]))
        .toList();
    unawaited(DesktopWidgetService.syncState(
      myRows: effectiveMine,
      partnerRows: widget.partnerRows,
      settings: widget.settings,
    ));
  }

  bool _isToggleLocked(int id) {
    return _toggleDebounceTimers.containsKey(id) ||
        _inFlightToggleIds.contains(id);
  }

  List<TodoItem> get _effectiveMyRows {
    final result = <TodoItem>[];
    final existingIds = <int>{};

    for (final raw in widget.myRows) {
      if ((raw["source"] ?? "todo").toString() == "schedule") continue;
      final rawTitle = (raw["title"] ?? "").toString();
      if (rawTitle.startsWith("__AEGIS_")) continue;
      final id = raw["id"] as int;
      existingIds.add(id);

      if (_optimisticDeleted.contains(id)) continue;

      var merged = Map<String, dynamic>.from(raw);
      if (_realIdToStableKey.containsKey(id)) {
        merged["_stableKey"] = _realIdToStableKey[id];
      }

      if (_optimisticEdits.containsKey(id)) {
        final edit = _optimisticEdits[id]!;
        final cloudTitle = raw["title"];
        final cloudDdl = (raw["deadline"] as num?)?.toDouble();
        final targetTitle = edit["title"];
        final targetDdl = (edit["deadline"] as num?)?.toDouble();
        final ddlMatched = (cloudDdl == null && targetDdl == null) ||
            (cloudDdl != null &&
                targetDdl != null &&
                (cloudDdl - targetDdl).abs() < 1.0);

        if (!_inFlightEditIds.contains(id) &&
            cloudTitle == targetTitle &&
            ddlMatched) {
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
      final copy = Map<String, dynamic>.from(temp);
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

  /// 排序规则：未完成优先 -> 用户手动拖拽顺序优先 -> 默认截止时间与创建时间顺序
  int _compareTodoPriority(TodoItem a, TodoItem b) {
    // 若正处于跨状态松手瞬间的短暂落位缓冲（前 260ms），按缓冲序排列以承接 3D 代理卡片
    if (!_isPartnerScope && _tempPreviewOrderIds != null) {
      final aResolved = (a["_realId"] as int?) ?? (a["id"] as int?) ?? 0;
      final bResolved = (b["_realId"] as int?) ?? (b["id"] as int?) ?? 0;
      final aIdx = _tempPreviewOrderIds!.indexOf(aResolved);
      final bIdx = _tempPreviewOrderIds!.indexOf(bResolved);
      if (aIdx != -1 && bIdx != -1) {
        return aIdx.compareTo(bIdx);
      }
    }

    final aId = (a["id"] as int?) ?? 0;
    final bId = (b["id"] as int?) ?? 0;
    final aDone = (a["is_done"] == true) && !_celebratingIds.contains(aId);
    final bDone = (b["is_done"] == true) && !_celebratingIds.contains(bId);
    if (aDone != bDone) {
      return aDone ? 1 : -1;
    }

    // 仅在查看“我的待办”时应用本地自定义拖拽顺序
    if (!_isPartnerScope && _customOrderIds.isNotEmpty) {
      final aRank = _customOrderIndex(a);
      final bRank = _customOrderIndex(b);
      if (aRank != -1 && bRank != -1) {
        return aRank.compareTo(bRank);
      }
      // 尚未参与过排序的新建待办默认置顶展示，方便立即看到
      if (aRank != -1 || bRank != -1) {
        return aRank == -1 ? -1 : 1;
      }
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
    if (_isCarriedOverToday(row)) return false;
    final rawDdl = row["deadline"];
    if (rawDdl == null) return false;
    final ts = (rawDdl as num).toDouble();
    return ts > 0 &&
        DateTime.now().millisecondsSinceEpoch > (ts * 1000).round();
  }

  Future<void> _pickDdl() async {
    final res = await showAegisDateTimePicker(
      context,
      title: "选择截止时间",
      initialDateTime: _selectedDdl,
      allowClear: _selectedDdl != null,
    );
    if (res == null || !mounted) return;
    setState(() {
      _selectedDdl = res.cleared ? null : res.value;
    });
  }

  Future<void> _showEditDialog(TodoItem row) async {
    final editCtrl =
    TextEditingController(text: (row["title"] ?? "").toString());
    final rawDdl = row["deadline"];
    DateTime? editingDdl = (rawDdl is num && rawDdl > 0)
        ? DateTime.fromMillisecondsSinceEpoch((rawDdl.toDouble() * 1000).round())
        : null;

    final saved = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: "关闭",
      transitionDuration: const Duration(milliseconds: 240),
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
                    padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.alarm,
                                size: 17, color: Color(0xFF0284C7)),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                ddlLabel,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: editingDdl != null
                                      ? const Color(0xFF0284C7)
                                      : Colors.grey,
                                  fontWeight: editingDdl != null
                                      ? FontWeight.w600
                                      : FontWeight.normal,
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
                                onPressed: () =>
                                    setDialogState(() => editingDdl = null),
                                child: const Text("清除时间",
                                    style: TextStyle(color: Colors.redAccent)),
                              ),
                            TextButton(
                              onPressed: () async {
                                final res = await showAegisDateTimePicker(
                                  ctx,
                                  title: "修改截止时间",
                                  initialDateTime: editingDdl,
                                  allowClear: editingDdl != null,
                                );
                                if (res == null || !ctx.mounted) return;
                                setDialogState(() {
                                  editingDdl = res.cleared ? null : res.value;
                                });
                              },
                              child:
                              Text(editingDdl == null ? "设置时间" : "选择日期时间"),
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
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text("取消")),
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

    final newDlTs = editingDdl != null
        ? editingDdl!.millisecondsSinceEpoch / 1000.0
        : null;
    await _commitEditTodo(row, newTitle, newDlTs);
  }

  Future<void> _commitEditTodo(
      TodoItem row, String newTitle, double? newDlTs) async {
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
    _syncDesktopWidget();

    final targetId = id.isNegative ? (row["_realId"] as int?) : id;
    if (targetId == null) return;

    _inFlightEditIds.add(targetId);
    try {
      await widget.cloud
          .updateTodo(targetId, title: newTitle, deadline: newDlTs);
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
      _syncDesktopWidget();
      showGoldenToast(context, "修改同步失败", "网络波动，未能保存修改");
    }
  }

  Future<void> _addTodo() async {
    final title = _inputCtrl.text.trim();
    if (title.isEmpty) return;

    unawaited(HapticEngine.instance.lightTap());
    _inputCtrl.clear();
    final dlTs = _selectedDdl != null
        ? _selectedDdl!.millisecondsSinceEpoch / 1000.0
        : null;
    final tempId = _tempIdSeed--;
    final stableKey = "temp_$tempId";
    final tempRow = <String, dynamic>{
      "id": tempId,
      "_stableKey": stableKey,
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
    _syncDesktopWidget();

    try {
      final created = await widget.cloud.addTodo(
        widget.settings.userRole,
        tempRow["title"] as String,
        (tempRow["deadline"] as num?)?.toDouble(),
      );
      final realId = created["id"] as int?;
      if (realId != null) {
        tempRow["_realId"] = realId;
        _realIdToStableKey[realId] = stableKey;

        // 若用户在接口返回前已拖拽了该临时条目，将临时 ID 替换为云端真实 ID
        final tempRankIdx = _customOrderIds.indexOf(tempId);
        if (tempRankIdx != -1) {
          _customOrderIds[tempRankIdx] = realId;
          unawaited(_saveCustomOrder());
        }

        if (_optimisticDeleted.contains(tempId) ||
            _deletingIds.contains(tempId)) {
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
            unawaited(_commitToggleToCloud(
                realId, finalState, _toggleVersions[tempId] ?? 1));
          }
        }
      }
      unawaited(widget.onRefresh());
    } catch (_) {
      if (!mounted) return;
      setState(() => _optimisticAdded.removeWhere((e) => e["id"] == tempId));
      _syncDesktopWidget();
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
      if (ChristmasSeason.isActive && mounted) {
        FireworksOverlay.show(context);
      }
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
    _syncDesktopWidget();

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

  Future<void> _commitToggleToCloud(
      int targetId, bool finalState, int version) async {
    _inFlightToggleIds.add(targetId);
    try {
      await widget.cloud.toggleTodo(targetId, finalState);
      if (_toggleVersions[targetId] == version ||
          !_toggleVersions.containsKey(targetId)) {
        _inFlightToggleIds.remove(targetId);
        unawaited(widget.onRefresh());
      }
    } catch (_) {
      if (_toggleVersions[targetId] == version ||
          !_toggleVersions.containsKey(targetId)) {
        _inFlightToggleIds.remove(targetId);
        if (!mounted) return;
        setState(() {
          _optimisticDone.remove(targetId);
        });
        _syncDesktopWidget();
        showGoldenToast(context, "状态同步失败", "请检查网络连接后重试");
      }
    }
  }

  void _dismissUndoBar() {
    _undoOverlayEntry?.remove();
    _undoOverlayEntry = null;
  }

  void _flushPendingDelete() {
    _pendingDeleteTimer?.cancel();
    _pendingDeleteTimer = null;
    final targetId = _pendingDeleteTargetId;
    final localId = _pendingDeleteId;
    _pendingDeleteId = null;
    _pendingDeleteTargetId = null;
    _pendingDeleteOrderIndex = null;
    _dismissUndoBar();
    if (targetId == null) return;
    unawaited(
      widget.cloud.deleteTodo(targetId).then((_) {
        if (mounted) unawaited(widget.onRefresh());
      }).catchError((_) {
        if (!mounted || localId == null) return;
        setState(() {
          _deletingIds.remove(localId);
          _optimisticDeleted.remove(localId);
        });
        _syncDesktopWidget();
        showGoldenToast(context, "删除失败", "网络波动，该条待办已恢复");
      }),
    );
  }

  void _undoPendingDelete() {
    final localId = _pendingDeleteId;
    final orderIndex = _pendingDeleteOrderIndex;
    if (localId == null) return;
    _pendingDeleteTimer?.cancel();
    _pendingDeleteTimer = null;
    _pendingDeleteId = null;
    _pendingDeleteTargetId = null;
    _pendingDeleteOrderIndex = null;
    HapticFeedback.selectionClick();
    if (!mounted) return;
    setState(() {
      _deletingIds.remove(localId);
      _optimisticDeleted.remove(localId);
      _restoringIds.add(localId);
      if (orderIndex != null && !_customOrderIds.contains(localId)) {
        final safeIdx = orderIndex.clamp(0, _customOrderIds.length);
        _customOrderIds.insert(safeIdx, localId);
      }
    });
    Timer(const Duration(milliseconds: 460), () {
      if (!mounted) return;
      if (_restoringIds.remove(localId)) {
        setState(() {});
      }
    });
    _syncDesktopWidget();
    unawaited(_saveCustomOrder());
  }

  void _showUndoDeleteBar(String title) {
    _dismissUndoBar();
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final displayText =
        title.trim().isEmpty ? "已删除该待办" : "已删除「${title.trim()}」";
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _TodoUndoDeleteBar(
        message: displayText,
        duration: const Duration(milliseconds: 4500),
        onUndo: _undoPendingDelete,
        onDismissed: () {
          if (_undoOverlayEntry == entry) {
            entry.remove();
            _undoOverlayEntry = null;
          }
        },
      ),
    );
    _undoOverlayEntry = entry;
    overlay.insert(entry);
  }

  Future<void> _deleteTodo(TodoItem row) async {
    final id = row["id"] as int;
    if (_deletingIds.contains(id)) return;

    final title = (row["title"] ?? "").toString();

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
            Text("确认删除待办"),
          ],
        ),
        content: Text(
          title.isEmpty
              ? "确定要删除这条待办事项吗？"
              : "确定要删除「$title」吗？",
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

    // 若上一条待办仍在等待撤销窗口，先立即提交上一条删除
    if (_pendingDeleteId != null) {
      _flushPendingDelete();
    }

    HapticFeedback.lightImpact();
    _toggleDebounceTimers[id]?.cancel();
    _toggleDebounceTimers.remove(id);
    _celebrateTimers[id]?.cancel();
    _celebratingIds.remove(id);

    final prevOrderIdx = _customOrderIds.indexOf(id);
    setState(() {
      _deletingIds.add(id);
      _customOrderIds.remove(id);
    });
    _syncDesktopWidget();
    unawaited(_saveCustomOrder());

    Timer(const Duration(milliseconds: 320), () {
      if (!mounted || !_deletingIds.contains(id)) return;
      setState(() {
        _deletingIds.remove(id);
        _optimisticDeleted.add(id);
      });
    });

    final targetId = id.isNegative ? (row["_realId"] as int?) : id;
    _pendingDeleteId = id;
    _pendingDeleteTargetId = targetId;
    _pendingDeleteOrderIndex = prevOrderIdx >= 0 ? prevOrderIdx : null;

    _showUndoDeleteBar(title);
    _pendingDeleteTimer = Timer(
      const Duration(milliseconds: 4500),
      _flushPendingDelete,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.settings, AuthSpaceService.instance]),
      builder: (context, _) {
        unawaited(_ensureCustomOrderLoaded());

        final hasPartner = AuthSpaceService.instance.hasPartner;
        final effectivePartnerScope = hasPartner && _isPartnerScope;
        if (!hasPartner && _isPartnerScope) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _isPartnerScope = false);
          });
        }

        final cleanupDays = widget.settings.completedCleanupDays;
        final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;

        final rawSource = effectivePartnerScope
            ? widget.partnerRows
            .where((r) =>
                (r["source"] ?? "todo").toString() != "schedule" &&
                !(r["title"] ?? "").toString().startsWith("__AEGIS_"))
            .toList()
            : _effectiveMyRows;

        final sourceList = rawSource.where((r) {
          final id = (r["id"] as int?) ?? 0;
          final isDone = r["is_done"] == true;
          if (isDone && cleanupDays > 0 && !_celebratingIds.contains(id)) {
            final updatedAt = (r["updated_at"] as num?)?.toDouble() ?? 0.0;
            if (updatedAt > 0 && (nowSec - updatedAt) > cleanupDays * 86400) {
              if (!effectivePartnerScope &&
                  !id.isNegative &&
                  !_autoCleanedIds.contains(id)) {
                _autoCleanedIds.add(id);
                unawaited(widget.cloud.deleteTodo(id).catchError((_) {}));
              }
              return false;
            }
          }
          return true;
        }).toList();

        final activeForStats =
        sourceList.where((r) => !_deletingIds.contains(r["id"])).toList();
        final total = activeForStats.length;
        final done = activeForStats.where((r) => r["is_done"] == true).length;
        final progress = total > 0 ? done / total : 0.0;

        final filtered = sourceList.where((r) {
          final id = (r["id"] as int?) ?? 0;
          final isDone = r["is_done"] == true;
          if (_filter == "active") {
            return !isDone || _celebratingIds.contains(id);
          }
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
                    child: GlassCard(
                      child: Row(
                        children: [
                          VividProgressRing(
                            progress: progress,
                            isTong: effectivePartnerScope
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
                                    key: ValueKey<bool>(effectivePartnerScope),
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      effectivePartnerScope
                                          ? "$_partnerName的待办（只读）"
                                          : "日常待办",
                                      style: const TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 3),
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 220),
                                  child: Align(
                                    key: ValueKey<String>("$done-$total"),
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      total == 0
                                          ? "暂无任务 · 下拉可手动刷新"
                                          : "已完成 $done / $total 项",
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          color: Colors.grey.shade600),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: "切换列表/3D块状卡片",
                            onPressed: _toggleViewMode,
                            icon: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 260),
                              transitionBuilder: (child, anim) =>
                                  RotationTransition(
                                    turns: Tween<double>(begin: 0.75, end: 1.0)
                                        .animate(anim),
                                    child: FadeTransition(
                                        opacity: anim, child: child),
                                  ),
                              child: Icon(
                                _isGridMode
                                    ? Icons.view_list
                                    : Icons.grid_view_rounded,
                                key: ValueKey<bool>(_isGridMode),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // 2. 下方筛选栏、新建输入框与原生 Sliver 拖拽排序列表
              Expanded(
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onListScroll,
                  child: RefreshIndicator(
                    onRefresh: widget.onRefresh,
                    child: CustomScrollView(
                      controller: _listScrollCtrl,
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Column(
                              children: [
                                StaggeredEntrance(
                                  index: 1,
                                  child: Row(
                                    children: [
                                      ChoiceChip(
                                        label: const Text("我的待办"),
                                        selected: !effectivePartnerScope,
                                        onSelected: (_) => setState(
                                                () => _isPartnerScope = false),
                                      ),
                                      if (hasPartner) ...[
                                        const SizedBox(width: 8),
                                        ChoiceChip(
                                          label: Text("$_partnerName的"),
                                          selected: effectivePartnerScope,
                                          onSelected: (_) => setState(
                                                  () => _isPartnerScope = true),
                                        ),
                                      ],
                                      const Spacer(),
                                      AegisBubbleDropdown<String>(
                                        value: _filter,
                                        menuWidth: 126,
                                        items: const [
                                          DropdownMenuItem<String>(
                                              value: "all", child: Text("全部")),
                                          DropdownMenuItem<String>(
                                              value: "active",
                                              child: Text("进行中")),
                                          DropdownMenuItem<String>(
                                              value: "done",
                                              child: Text("已完成")),
                                        ],
                                        onChanged: (v) => setState(
                                                () => _filter = v ?? "all"),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 10),
                                if (!effectivePartnerScope)
                                  RepaintBoundary(
                                    child: Padding(
                                      padding:
                                      const EdgeInsets.only(bottom: 12),
                                      child: GlassCard(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 8),
                                        child: Column(
                                          crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: TextField(
                                                    controller: _inputCtrl,
                                                    textInputAction:
                                                    TextInputAction.done,
                                                    onTapOutside: (_) =>
                                                        FocusManager.instance
                                                            .primaryFocus
                                                            ?.unfocus(),
                                                    decoration:
                                                    const InputDecoration(
                                                      hintText: "在我这儿记一条新待办",
                                                      border: InputBorder.none,
                                                      isDense: true,
                                                    ),
                                                    onSubmitted: (_) =>
                                                        _addTodo(),
                                                  ),
                                                ),
                                                IconButton(
                                                  tooltip: _selectedDdl == null
                                                      ? "设置截止时间"
                                                      : "修改截止时间",
                                                  icon: Icon(
                                                    Icons.alarm,
                                                    color: _selectedDdl != null
                                                        ? const Color(
                                                        0xFF0284C7)
                                                        : Colors.grey,
                                                  ),
                                                  onPressed: _pickDdl,
                                                ),
                                                SciFiButton(
                                                    text: "添加",
                                                    icon: Icons.add,
                                                    isPrimary: true,
                                                    onPressed: _addTodo),
                                              ],
                                            ),
                                            if (_selectedDdl != null)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 6),
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 10,
                                                      vertical: 5),
                                                  decoration: BoxDecoration(
                                                    color:
                                                    const Color(0xFF0284C7)
                                                        .withValues(
                                                        alpha: 0.14),
                                                    borderRadius:
                                                    BorderRadius.circular(
                                                        8),
                                                    border: Border.all(
                                                      color: const Color(
                                                          0xFF0284C7)
                                                          .withValues(
                                                          alpha: 0.45),
                                                      width: 1,
                                                    ),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize:
                                                    MainAxisSize.min,
                                                    children: [
                                                      const Icon(
                                                          Icons.event_available,
                                                          size: 15,
                                                          color: Color(
                                                              0xFF0284C7)),
                                                      const SizedBox(width: 6),
                                                      GestureDetector(
                                                        onTap: _pickDdl,
                                                        child: Text(
                                                          "截止时间：$selectedDdlText（点击修改）",
                                                          style:
                                                          const TextStyle(
                                                            fontSize: 12.5,
                                                            fontWeight:
                                                            FontWeight.w600,
                                                            color: Color(
                                                                0xFF0284C7),
                                                          ),
                                                        ),
                                                      ),
                                                      const SizedBox(width: 8),
                                                      GestureDetector(
                                                        onTap: () => setState(
                                                                () => _selectedDdl =
                                                            null),
                                                        child: const Icon(
                                                            Icons.cancel,
                                                            size: 16,
                                                            color: Color(
                                                                0xFF0284C7)),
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
                              ],
                            ),
                          ),
                        ),
                        if (_isGridMode)
                          SliverFadeTransition(
                            opacity: _modeCurve,
                            sliver: SliverGrid(
                              gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount:
                                MediaQuery.sizeOf(context).width >= 720
                                    ? 3
                                    : 2,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 10,
                                childAspectRatio: 1.35,
                              ),
                              delegate: SliverChildBuilderDelegate(
                                    (ctx, i) {
                                  final row = filtered[i];
                                  final rowId = (row["id"] as int?) ?? 0;
                                  final stableKey = row["_stableKey"] ?? rowId;
                                  return RepaintBoundary(
                                    key: ValueKey<Object>("grid-item-$stableKey"),
                                    child: AnimatedBuilder(
                                      animation: _modeCurve,
                                      builder: (context, child) {
                                        final t = _modeCurve.value;
                                        return Transform.translate(
                                          offset: Offset(0, (1 - t) * 14),
                                          child: Transform.scale(
                                            scale: 0.94 + 0.06 * t,
                                            child: child,
                                          ),
                                        );
                                      },
                                      child: _UndoRestoreEntrance(
                                        active: _restoringIds.contains(rowId),
                                        isList: false,
                                        child: _TiltBlockCard(
                                          row: row,
                                          ddlText:
                                              _formatDeadline(row["deadline"]),
                                          overdue: _isOverdue(row),
                                          carriedOver:
                                              _isCarriedOverToday(row),
                                          readonly: effectivePartnerScope,
                                          isDeleting:
                                              _deletingIds.contains(rowId),
                                          onToggle: (done) =>
                                              _toggleTodo(row, done),
                                          onEdit: () => _showEditDialog(row),
                                          onDelete: () => _deleteTodo(row),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                                childCount: filtered.length,
                              ),
                            ),
                          )
                        else
                          SliverFadeTransition(
                            opacity: _modeCurve,
                            sliver: SliverReorderableList(
                              key: _reorderSliverKey,
                              onReorderStart: (_) {
                                HapticFeedback.mediumImpact();
                                _snapBackTimer?.cancel();
                                _clearReturnStateTimer?.cancel();
                                if (_enableEntranceAnim ||
                                    _tempPreviewOrderIds != null ||
                                    _returnSlideOffsets.isNotEmpty) {
                                  setState(() {
                                    _enableEntranceAnim = false;
                                    _tempPreviewOrderIds = null;
                                    _returningLeaderId = null;
                                    _returnSlideOffsets.clear();
                                  });
                                }
                              },
                              onReorder: (oldIndex, newIndex) =>
                                  _onReorderTodos(filtered, oldIndex, newIndex),
                              proxyDecorator: (child, index, animation) {
                                return _3DDragProxyCard(
                                  animation: animation,
                                  child: child,
                                );
                              },
                              itemCount: filtered.length,
                              itemBuilder: (ctx, i) {
                                final row = filtered[i];
                                final resolvedId = (row["_realId"] as int?) ??
                                    (row["id"] as int?) ??
                                    0;
                                final stableKey =
                                    row["_stableKey"] ?? row["id"];

                                return RepaintBoundary(
                                  key: ValueKey<Object>("list-item-$stableKey"),
                                  child: AnimatedBuilder(
                                    animation: _modeCurve,
                                    builder: (context, child) {
                                      final t = _modeCurve.value;
                                      return Transform.translate(
                                        offset: Offset(0, (1 - t) * 12),
                                        child: Transform.scale(
                                          scale: 0.97 + 0.03 * t,
                                          child: child,
                                        ),
                                      );
                                    },
                                    child: _UndoRestoreEntrance(
                                      active:
                                          _restoringIds.contains(row["id"]),
                                      isList: true,
                                      child: _TodoListRow(
                                        row: row,
                                        index: i,
                                        animateEntrance: _enableEntranceAnim,
                                        returnOffsetDy:
                                            _returnSlideOffsets[resolvedId] ??
                                                0.0,
                                        returnToken:
                                            _returnSlideTokens[resolvedId] ?? 0,
                                        isReturningLeader:
                                            _returningLeaderId == resolvedId,
                                        ddlText:
                                            _formatDeadline(row["deadline"]),
                                        overdue: _isOverdue(row),
                                        carriedOver: _isCarriedOverToday(row),
                                        readonly: effectivePartnerScope,
                                        isDeleting:
                                            _deletingIds.contains(row["id"]),
                                        onToggle: (done) =>
                                            _toggleTodo(row, done),
                                        onEdit: () => _showEditDialog(row),
                                        onDelete: () => _deleteTodo(row),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: bottomInset +
                                MediaQuery.viewInsetsOf(context).bottom,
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
      },
    );
  }
}

/// 条式待办卡片：自带左侧长按拖拽竖条、跨状态归位肉眼可见平移动画、弹性对勾、礼花粒子爆发、翠绿流光扫过、动态划线 + 折叠删除退场
class _TodoListRow extends StatefulWidget {
  final TodoItem row;
  final int index;
  final bool animateEntrance;
  final double returnOffsetDy;
  final int returnToken;
  final bool isReturningLeader;
  final String ddlText;
  final bool overdue;
  final bool carriedOver;
  final bool readonly;
  final bool isDeleting;
  final void Function(bool) onToggle;
  final VoidCallback onEdit;
  final Future<void> Function() onDelete;

  const _TodoListRow({
    required this.row,
    required this.index,
    this.animateEntrance = false,
    this.returnOffsetDy = 0.0,
    this.returnToken = 0,
    this.isReturningLeader = false,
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
  State<_TodoListRow> createState() => _TodoListRowState();
}

class _TodoListRowState extends State<_TodoListRow>
    with TickerProviderStateMixin {
  late final AnimationController _completeCtrl;
  late final AnimationController _deleteCtrl;
  late final AnimationController _returnCtrl;
  double _startReturnDy = 0.0;
  bool _isLeaderSlide = false;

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
    _returnCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
      value: 1.0,
    );

    // 若组件在列表重排还原时重新创建，立即从偏移位置起步播放平滑归位动画
    if (widget.returnOffsetDy.abs() > 0.5) {
      _startReturnDy = widget.returnOffsetDy;
      _isLeaderSlide = widget.isReturningLeader;
      _returnCtrl.forward(from: 0.0);
    }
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

    if (widget.returnToken != oldWidget.returnToken &&
        widget.returnOffsetDy.abs() > 0.5) {
      _startReturnDy = widget.returnOffsetDy;
      _isLeaderSlide = widget.isReturningLeader;
      _returnCtrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _completeCtrl.dispose();
    _deleteCtrl.dispose();
    _returnCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDone = widget.row["is_done"] == true;
    final canDrag = !widget.readonly && !widget.isDeleting;

    final content = AnimatedBuilder(
      animation: Listenable.merge([_deleteCtrl, _returnCtrl]),
      builder: (context, child) {
        final dt =
            CurvedAnimation(parent: _deleteCtrl, curve: Curves.easeInOutCubic)
                .value;
        final heightFactor = (1.0 - dt).clamp(0.0, 1.0);
        final opacity = (1.0 - dt * 1.25).clamp(0.0, 1.0);
        final scale = 1.0 - dt * 0.08;
        final slideX = dt * 0.16;

        final retT =
            CurvedAnimation(parent: _returnCtrl, curve: Curves.easeInOutCubic)
                .value;
        final remaining = 1.0 - retT;
        final currentReturnDy = _startReturnDy * remaining;
        final isSlidingBack = _isLeaderSlide && remaining > 0.002;
        final leaderScale = isSlidingBack ? (1.0 + 0.025 * remaining) : 1.0;

        return Transform.translate(
          offset: Offset(0.0, currentReturnDy),
          child: Transform.scale(
            scale: leaderScale,
            child: ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: heightFactor,
                child: Opacity(
                  opacity: opacity,
                  child: FractionalTranslation(
                    translation: Offset(slideX, 0.0),
                    child: Transform.scale(
                      scale: scale,
                      child: Stack(
                        children: [
                          child!,
                          if (isSlidingBack)
                            Positioned(
                              left: 0,
                              right: 0,
                              top: 0,
                              bottom: 10,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: const Color(0xFF0284C7).withValues(
                                          alpha: 0.78 * remaining),
                                      width: 1.6,
                                    ),
                                    color: const Color(0xFF38BDF8).withValues(
                                        alpha: 0.12 * remaining),
                                  ),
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
                showAccentBar: widget.readonly,
                padding:
                EdgeInsets.fromLTRB(widget.readonly ? 10 : 4, 8, 10, 8),
                child: Row(
                  children: [
                    // 最左侧竖向拖拽握把（长按拎起调整待办顺序）
                    if (!widget.readonly)
                      ReorderableDelayedDragStartListener(
                        index: widget.index,
                        enabled: canDrag,
                        child: Container(
                          width: 24,
                          height: 42,
                          alignment: Alignment.center,
                          color: Colors.transparent,
                          child: Container(
                            width: 4,
                            height: 24,
                            decoration: BoxDecoration(
                              color: isDone
                                  ? Colors.grey.withValues(alpha: 0.45)
                                  : const Color(0xFF0284C7)
                                  .withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      ),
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
                            baseStyle:
                            const TextStyle(fontSize: 14, height: 1.35),
                          ),
                          if (widget.ddlText.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Icon(
                                  widget.carriedOver
                                      ? Icons.forward_rounded
                                      : Icons.schedule,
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
                                      fontWeight: (!isDone &&
                                          (widget.overdue ||
                                              widget.carriedOver))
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
                        constraints:
                        const BoxConstraints(minWidth: 36, minHeight: 36),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.edit_outlined,
                            size: 19, color: Color(0xFF0284C7)),
                        onPressed: widget.isDeleting ? null : widget.onEdit,
                      ),
                      IconButton(
                        tooltip: "删除",
                        constraints:
                        const BoxConstraints(minWidth: 36, minHeight: 36),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.delete_outline,
                            size: 20, color: Colors.redAccent),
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
    );

    if (widget.animateEntrance) {
      return StaggeredEntrance(
        index: widget.index,
        child: content,
      );
    }
    return content;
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
  final Future<void> Function() onDelete;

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
  State<_TiltBlockCard> createState() => _TiltBlockCardState();
}

class _TiltBlockCardState extends State<_TiltBlockCard>
    with TickerProviderStateMixin {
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
        final dt =
            CurvedAnimation(parent: _deleteCtrl, curve: Curves.easeInBack).value;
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
              final celebrateNod = (t > 0 && t < 1.0)
                  ? math.sin(t * math.pi * 2) * 0.08 * (1.0 - t)
                  : 0.0;
              final celebratePop = (t > 0 && t < 1.0)
                  ? 1.0 + math.sin(t * math.pi) * 0.035
                  : 1.0;

              return Transform.scale(
                scale: celebratePop,
                child: TweenAnimationBuilder<Offset>(
                  tween: Tween(
                      begin: Offset.zero, end: Offset(_rx + celebrateNod, _ry)),
                  duration: const Duration(milliseconds: 160),
                  builder: (context, offset, innerChild) {
                    final m = Matrix4.identity()
                      ..setEntry(3, 2, 0.0015)
                      ..rotateX(offset.dx)
                      ..rotateY(offset.dy);
                    return Transform(
                        alignment: Alignment.center,
                        transform: m,
                        child: innerChild);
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
                                if (_completeCtrl.value <= 0.0 ||
                                    _completeCtrl.value >= 1.0) {
                                  return const SizedBox.shrink();
                                }
                                return CustomPaint(
                                  size: const Size(44, 24),
                                  painter: _SparkleBurstPainter(
                                      progress: _completeCtrl.value),
                                );
                              },
                            ),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 260),
                              curve: Curves.easeOutCubic,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: (isDone
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFF0284C7))
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 240),
                                    transitionBuilder: (child, anim) =>
                                        ScaleTransition(
                                            scale: anim, child: child),
                                    child: Icon(
                                      isDone
                                          ? Icons.check_circle_rounded
                                          : Icons.radio_button_unchecked,
                                      key: ValueKey<bool>(isDone),
                                      size: 12,
                                      color: isDone
                                          ? const Color(0xFF10B981)
                                          : const Color(0xFF0284C7),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    isDone ? "已完成" : "进行中",
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      color: isDone
                                          ? const Color(0xFF10B981)
                                          : const Color(0xFF0284C7),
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
                            child: const Icon(Icons.edit_outlined,
                                size: 16, color: Color(0xFF0284C7)),
                          ),
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: widget.isDeleting ? null : widget.onDelete,
                            child: const Icon(Icons.delete_outline,
                                size: 17, color: Colors.grey),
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
                        baseStyle: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            height: 1.35),
                      ),
                    ),
                    if (widget.ddlText.isNotEmpty)
                      Text(
                        widget.carriedOver
                            ? "已顺延 · ${widget.ddlText}"
                            : widget.ddlText,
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
  final Animation<double> progress;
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
                          Color.lerp(
                              Colors.transparent,
                              const Color(0xFF10B981),
                              t.clamp(0.0, 1.0))!,
                          Color.lerp(
                              Colors.transparent,
                              const Color(0xFF059669),
                              t.clamp(0.0, 1.0))!,
                        ],
                      )
                          : null,
                      border: Border.all(
                        color: t > 0.05
                            ? const Color(0xFF10B981)
                            : (readonly
                            ? Colors.grey.shade400
                            : const Color(0xFF0284C7)
                            .withValues(alpha: 0.65)),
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
  bool shouldRepaint(covariant _CheckMarkPathPainter old) =>
      old.progress != progress;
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
  bool shouldRepaint(covariant _SparkleBurstPainter old) =>
      old.progress != progress;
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
  final Animation<double> progress;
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
    final activeColor =
        Theme.of(context).textTheme.bodyMedium?.color ?? Colors.black87;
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

/// 3D 立体拖拽代理卡片：海浪微晃与光影完全解耦，光影严格跟随顺滑的拖动移动趋势
class _3DDragProxyCard extends StatefulWidget {
  final Animation<double> animation;
  final Widget child;

  const _3DDragProxyCard({
    required this.animation,
    required this.child,
  });

  @override
  State<_3DDragProxyCard> createState() => _3DDragProxyCardState();
}

class _3DDragProxyCardState extends State<_3DDragProxyCard>
    with SingleTickerProviderStateMixin {
  double _wavePhase = 0.0;
  double _waveEnergy = 1.0;

  // 卡片本体弹簧惯性角
  double _currentPitchX = 0.0;
  double _currentRollY = 0.0;
  double _velPitchX = 0.0;
  double _velRollY = 0.0;
  double _targetPitchX = 0.0;
  double _targetRollY = 0.0;

  // 独立的光影移动趋势状态（不受海浪波纹干扰，保持单向平滑惯性）
  double _rawMoveTrendX = 0.0;
  double _rawMoveTrendY = 0.0;
  double _smoothLightX = 0.0;
  double _smoothLightY = 0.0;

  DateTime _lastTickTime = DateTime.now();
  late final AnimationController _physicsTicker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.pointerRouter.addGlobalRoute(_handleGlobalPointer);

    _physicsTicker = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )
      ..addListener(_stepPhysics)
      ..repeat();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.pointerRouter.removeGlobalRoute(_handleGlobalPointer);
    _physicsTicker.dispose();
    super.dispose();
  }

  void _handleGlobalPointer(PointerEvent event) {
    if (event is PointerMoveEvent) {
      final speed = event.delta.distance;
      _waveEnergy = (_waveEnergy + speed * 0.010).clamp(1.0, 1.38);

      // 卡片物理惯性目标角
      _targetRollY =
          (_targetRollY - event.delta.dx * 0.016).clamp(-0.26, 0.26);
      _targetPitchX =
          (_targetPitchX + event.delta.dy * 0.011).clamp(-0.20, 0.20);

      // 累积纯移动趋势（过滤手指微小抖动，保留清晰的方向趋势）
      _rawMoveTrendX =
          (_rawMoveTrendX + event.delta.dx * 0.022).clamp(-1.0, 1.0);
      _rawMoveTrendY =
          (_rawMoveTrendY + event.delta.dy * 0.022).clamp(-1.0, 1.0);
    }
  }

  void _stepPhysics() {
    final now = DateTime.now();
    final dt = (now.difference(_lastTickTime).inMicroseconds / 1000000.0)
        .clamp(0.001, 0.05);
    _lastTickTime = now;

    // 1. 卡片被动海浪微晃（仅作用于几何姿态，不传入光影计算）
    _wavePhase += dt * 3.6;
    if (_wavePhase > math.pi * 200) {
      _wavePhase -= math.pi * 200;
    }
    _waveEnergy = 1.0 + (_waveEnergy - 1.0) * 0.93;

    // 2. 卡片几何弹簧物理
    const double stiffness = 0.18;
    const double damping = 0.80;
    _velPitchX =
        (_velPitchX + (_targetPitchX - _currentPitchX) * stiffness) * damping;
    _velRollY =
        (_velRollY + (_targetRollY - _currentRollY) * stiffness) * damping;
    _currentPitchX += _velPitchX;
    _currentRollY += _velRollY;
    _targetPitchX *= 0.86;
    _targetRollY *= 0.86;

    // 3. 光影趋势低通滤波（顺滑追随移动趋势，停下后匀速温和回中）
    _smoothLightX += (_rawMoveTrendX - _smoothLightX) * 0.14;
    _smoothLightY += (_rawMoveTrendY - _smoothLightY) * 0.14;
    _rawMoveTrendX *= 0.92;
    _rawMoveTrendY *= 0.92;

    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const primaryBlue = Color(0xFF0284C7);
    const skyGlow = Color(0xFF38BDF8);

    return AnimatedBuilder(
      animation: widget.animation,
      builder: (context, child) {
        final safeT = widget.animation.value.clamp(0.0, 1.0);
        final t = Curves.easeOutCubic.transform(safeT);

        // 卡片 3D 姿态
        final waveSin = math.sin(_wavePhase) * _waveEnergy;
        final lagSin = math.sin(_wavePhase - math.pi / 3) * _waveEnergy;

        final scale = 1.0 + 0.042 * t;
        final totalRx =
            math.cos(_wavePhase * 0.85) * 0.016 * safeT + _currentPitchX * safeT;
        final totalRy = waveSin * 0.068 * safeT + _currentRollY * safeT;
        final totalRz =
            lagSin * 0.016 * safeT + _currentRollY * 0.055 * safeT;

        final matrix = Matrix4.identity()
          ..setEntry(3, 2, 0.0020)
          ..rotateX(totalRx)
          ..rotateY(totalRy)
          ..rotateZ(totalRz);

        // 纯净光影参数：仅由 _smoothLightX / _smoothLightY 驱动，完全不受波浪干扰
        final trendMag = math
            .sqrt(_smoothLightX * _smoothLightX + _smoothLightY * _smoothLightY)
            .clamp(0.0, 1.0);
        final beamCenterX = (_smoothLightX * 0.95).clamp(-1.1, 1.1);
        final beamCenterY = (_smoothLightY * 0.95).clamp(-1.1, 1.1);

        // 投影向移动反方向平滑拖尾
        final shadowOffsetX = -_smoothLightX * 14.0 * safeT;
        final shadowOffsetY = (11.0 - _smoothLightY * 10.0) * safeT;

        return Transform.scale(
          scale: scale,
          child: Transform(
            alignment: Alignment.center,
            transform: matrix,
            child: Stack(
              children: [
                // 1. 稳定拖尾双层投影（仅随移动趋势平滑偏移）
                Positioned(
                  left: 4,
                  right: 4,
                  top: 4,
                  bottom: 14,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: (isDark ? skyGlow : primaryBlue).withValues(
                              alpha: ((isDark ? 0.22 : 0.20) +
                                  trendMag * 0.12) *
                                  safeT,
                            ),
                            blurRadius: (22 + trendMag * 6) * safeT,
                            spreadRadius: 1.5 * safeT,
                            offset: Offset(shadowOffsetX, shadowOffsetY),
                          ),
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: (isDark ? 0.48 : 0.15) * safeT,
                            ),
                            blurRadius: 10 * safeT,
                            offset: Offset(
                              shadowOffsetX * 0.45,
                              (5.0 - _smoothLightY * 4.0) * safeT,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // 2. 原待办卡片主体
                Material(
                  color: Colors.transparent,
                  child: child,
                ),

                // 3. 单向顺滑玻璃扫光层（无边缘色块跳变，光带严格沿移动趋势游走）
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  bottom: 10,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: (isDark ? skyGlow : Colors.white).withValues(
                            alpha: ((isDark ? 0.45 : 0.65) + trendMag * 0.20) *
                                safeT,
                          ),
                          width: 1.2,
                        ),
                        gradient: LinearGradient(
                          begin: Alignment(
                            (beamCenterX - 0.85).clamp(-1.8, 1.8),
                            (beamCenterY - 0.85).clamp(-1.8, 1.8),
                          ),
                          end: Alignment(
                            (beamCenterX + 0.85).clamp(-1.8, 1.8),
                            (beamCenterY + 0.85).clamp(-1.8, 1.8),
                          ),
                          stops: const [0.0, 0.48, 1.0],
                          colors: [
                            Colors.transparent,
                            Colors.white.withValues(
                              alpha: ((isDark ? 0.12 : 0.28) +
                                  trendMag * (isDark ? 0.14 : 0.24)) *
                                  safeT,
                            ),
                            Colors.transparent,
                          ],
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
      child: widget.child,
    );
  }
}

/// 撤销删除后恢复待办时的丝滑展开动效（列表用高度撑开+渐显+微缩放，网格用弹性放大+渐显）
class _UndoRestoreEntrance extends StatelessWidget {
  final bool active;
  final bool isList;
  final Widget child;

  const _UndoRestoreEntrance({
    required this.active,
    required this.isList,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!active) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      builder: (context, t, inner) {
        final fade = (t * 1.25).clamp(0.0, 1.0);
        final scale = 0.94 + 0.06 * t;
        final scaled = Opacity(
          opacity: fade,
          child: Transform.scale(scale: scale, child: inner),
        );
        if (!isList) return scaled;
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: t.clamp(0.0, 1.0),
            child: scaled,
          ),
        );
      },
      child: child,
    );
  }
}

/// 底部毛玻璃「已删除 · 撤销」悬浮提示条（延迟提交云端前可零延迟恢复）
class _TodoUndoDeleteBar extends StatefulWidget {
  final String message;
  final Duration duration;
  final VoidCallback onUndo;
  final VoidCallback onDismissed;

  const _TodoUndoDeleteBar({
    required this.message,
    required this.duration,
    required this.onUndo,
    required this.onDismissed,
  });

  @override
  State<_TodoUndoDeleteBar> createState() => _TodoUndoDeleteBarState();
}

class _TodoUndoDeleteBarState extends State<_TodoUndoDeleteBar>
    with TickerProviderStateMixin {
  late final AnimationController _enterCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 200),
  );
  late final AnimationController _progressCtrl = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _enterCtrl.forward();
    _progressCtrl.forward().whenComplete(() {
      if (mounted && !_closing) _close();
    });
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    await _enterCtrl.reverse();
    if (mounted) widget.onDismissed();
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
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    final surface = isDark
        ? const Color(0xFF141E30).withValues(alpha: 0.90)
        : Colors.white.withValues(alpha: 0.94);
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);

    final curved = CurvedAnimation(
      parent: _enterCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    return Positioned(
      left: 16,
      right: 16,
      bottom: bottomInset + 92,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.7),
                end: Offset.zero,
              ).animate(curved),
              child: Material(
                color: Colors.transparent,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.34 : 0.10,
                        ),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                      child: Container(
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.12)
                                : Colors.black.withValues(alpha: 0.06),
                            width: 0.85,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 10, 10, 9),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.delete_outline_rounded,
                                    size: 18,
                                    color: textColor.withValues(alpha: 0.65),
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Text(
                                      widget.message,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                        color: textColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      foregroundColor: accent,
                                      backgroundColor: accent.withValues(
                                        alpha: isDark ? 0.15 : 0.10,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 6,
                                      ),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    onPressed: () {
                                      if (_closing) return;
                                      widget.onUndo();
                                      _close();
                                    },
                                    child: const Text(
                                      "撤销",
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            AnimatedBuilder(
                              animation: _progressCtrl,
                              builder: (_, __) => Align(
                                alignment: Alignment.centerLeft,
                                child: FractionallySizedBox(
                                  widthFactor: (1.0 - _progressCtrl.value)
                                      .clamp(0.0, 1.0),
                                  child: Container(
                                    height: 1.8,
                                    color: accent.withValues(
                                      alpha: isDark ? 0.55 : 0.45,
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
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/app_settings.dart';
import 'core/constants.dart';
import 'core/gitee_updater.dart';
import 'services/background_keep_alive.dart';
import 'services/cloud_todo_service.dart';
import 'services/haptic_engine.dart';
import 'services/notification_service.dart';
import 'widgets/golden_toast.dart';
import 'widgets/tips_banner.dart';
import 'widgets/fluent_motion.dart';
import 'widgets/liquid_glass_nav_bar.dart';
import 'widgets/partner_nudge_button.dart';
import 'widgets/romantic_heart_overlay.dart';
import 'widgets/voice_quick_input.dart';
import 'pages/todo_page.dart';
import 'pages/schedule_page.dart';
import 'pages/pomodoro_page.dart';
import 'pages/setting_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = AppSettings();
  await settings.init();
  await NotificationService.instance.init();
  await BackgroundKeepAlive.initAndStart();
  AppConstants.fetchCloudConfig();
  runApp(AegisMobileApp(settings: settings));
}

class AegisMobileApp extends StatelessWidget {
  final AppSettings settings;
  const AegisMobileApp({super.key, required this.settings});

  /// 全局字体映射：仅将粗体字重（w600 及以上）统一切换为仿宋体，常规体保持默认黑体
  ThemeData _applyBoldFangSong(ThemeData base) {
    TextStyle? mapStyle(TextStyle? style) {
      if (style == null) return null;
      final w = style.fontWeight;
      final isBold = w != null && w.index >= FontWeight.w600.index;
      return isBold ? style.copyWith(fontFamily: "FangSong") : style;
    }

    final tt = base.textTheme;
    return base.copyWith(
      textTheme: tt.copyWith(
        displayLarge: mapStyle(tt.displayLarge),
        displayMedium: mapStyle(tt.displayMedium),
        displaySmall: mapStyle(tt.displaySmall),
        headlineLarge: mapStyle(tt.headlineLarge),
        headlineMedium: mapStyle(tt.headlineMedium),
        headlineSmall: mapStyle(tt.headlineSmall),
        titleLarge: mapStyle(tt.titleLarge),
        titleMedium: mapStyle(tt.titleMedium),
        titleSmall: mapStyle(tt.titleSmall),
        bodyLarge: mapStyle(tt.bodyLarge),
        bodyMedium: mapStyle(tt.bodyMedium),
        bodySmall: mapStyle(tt.bodySmall),
        labelLarge: mapStyle(tt.labelLarge),
        labelMedium: mapStyle(tt.labelMedium),
        labelSmall: mapStyle(tt.labelSmall),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        ThemeMode mode = ThemeMode.system;
        if (settings.themeMode == "light") mode = ThemeMode.light;
        if (settings.themeMode == "dark") mode = ThemeMode.dark;

        final lightBase = ThemeData(
          brightness: Brightness.light,
          colorSchemeSeed: const Color(0xFF0284C7),
          scaffoldBackgroundColor: const Color(0xFFEFF6FF),
          useMaterial3: true,
        );

        final darkBase = ThemeData(
          brightness: Brightness.dark,
          colorSchemeSeed: const Color(0xFF38BDF8),
          scaffoldBackgroundColor: const Color(0xFF0F172A),
          useMaterial3: true,
        );

        return MaterialApp(
          title: "Aegis",
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: _applyBoldFangSong(lightBase),
          darkTheme: _applyBoldFangSong(darkBase),
          home: AnimatedSwitcher(
            duration: const Duration(milliseconds: 360),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: settings.isRoleLocked
                ? MainHomeScreen(key: const ValueKey<String>("main_home"), settings: settings)
                : FirstRunBindScreen(key: const ValueKey<String>("first_bind"), settings: settings),
          ),
        );
      },
    );
  }
}

class FirstRunBindScreen extends StatelessWidget {
  final AppSettings settings;
  const FirstRunBindScreen({super.key, required this.settings});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: StaggeredEntrance(
            index: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text("欢迎使用 Aegis", style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, fontFamily: "FangSong")),
                const SizedBox(height: 10),
                const Text("请选择当前设备的使用者身份（绑定后自动与另一半云端同步）", textAlign: TextAlign.center),
                const SizedBox(height: 30),
                SpringPressWrapper(
                  child: SizedBox(
                    width: 240,
                    height: 48,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.shield),
                      label: const Text("我是 成员A"),
                      onPressed: () => settings.bindRole("tong"),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SpringPressWrapper(
                  child: SizedBox(
                    width: 240,
                    height: 48,
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.favorite, color: Colors.pinkAccent),
                      label: const Text("我是 成员B"),
                      onPressed: () => settings.bindRole("ning"),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MainHomeScreen extends StatefulWidget {
  final AppSettings settings;
  const MainHomeScreen({super.key, required this.settings});

  @override
  State<MainHomeScreen> createState() => _MainHomeScreenState();
}

typedef TodoRow = Map<String, dynamic>;

class _MainHomeScreenState extends State<MainHomeScreen> with WidgetsBindingObserver {
  final CloudTodoService _cloud = CloudTodoService();
  int _navIndex = 0;
  bool _collapseHeader = false;
  DateTime _lastHeaderToggleAt = DateTime.fromMillisecondsSinceEpoch(0);

  // 可拖动语音悬浮球坐标（默认右下角）与独立提示气泡状态
  Offset? _voiceFabOffset;
  bool _isDraggingVoiceFab = false;
  String _voiceStatusTip = "";
  bool _voiceIsRecording = false;
  bool _voiceCancelOnRelease = false;

  Future<void> _loadVoiceFabOffset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final dx = prefs.getDouble("aegis_voice_fab_dx");
      final dy = prefs.getDouble("aegis_voice_fab_dy");
      if (dx != null && dy != null && mounted) {
        setState(() => _voiceFabOffset = Offset(dx, dy));
      }
    } catch (_) {}
  }

  Future<void> _saveVoiceFabOffset(Offset offset) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble("aegis_voice_fab_dx", offset.dx);
      await prefs.setDouble("aegis_voice_fab_dy", offset.dy);
    } catch (_) {}
  }

  Timer? _syncTimer;

  bool _isNudgeRow(Map<String, dynamic> r) {
    final src = (r["source"] ?? "").toString();
    final title = (r["title"] ?? "").toString();
    return src == "nudge" ||
        title == "__AEGIS_NUDGE__" ||
        title == "__AEGIS_LOVE_NUDGE__" ||
        title == "__AEGIS_SNAP_REQ__" ||
        title == "__AEGIS_SNAP_RES__" ||
        title == "heartbeat";
  }

  Widget _buildAnimatedTopBar() {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      height: _collapseHeader ? 0 : 56,
      clipBehavior: Clip.hardEdge,
      decoration: const BoxDecoration(),
      child: AnimatedSlide(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        offset: _collapseHeader ? const Offset(0, -1) : Offset.zero,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: _collapseHeader ? 0.0 : 1.0,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              height: 56,
              child: Row(
                children: [
                  const Text("Aegis", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, fontFamily: "sans-serif")),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedSize(
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.centerLeft,
                        child: TipsBanner(settings: widget.settings),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PartnerNudgeButton(
                    myRole: widget.settings.userRole,
                    onSendNudge: () => _cloud.sendNudge(widget.settings.userRole),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVoiceFab({
    void Function(Offset delta)? onDragUpdate,
    VoidCallback? onDragEnd,
  }) {
    return VoiceMicFab(
      userRole: widget.settings.userRole,
      onDragUpdate: onDragUpdate,
      onDragEnd: onDragEnd,
      onStatusChanged: (tip, isRec, cancel) {
        if (mounted) {
          setState(() {
            _voiceStatusTip = tip;
            _voiceIsRecording = isRec;
            _voiceCancelOnRelease = cancel;
          });
        }
      },
      onLoveEasterEggTriggered: () =>
          _cloud.sendNudge(widget.settings.userRole, isLove: true),
      onParsedCommand: (cmd) async {
        final dateStr =
            "${cmd.date.year.toString().padLeft(4, '0')}-${cmd.date.month.toString().padLeft(2, '0')}-${cmd.date.day.toString().padLeft(2, '0')}";
        try {
          if (cmd.isSchedule) {
            final defRemind = widget.settings.scheduleDefaultRemindMins;
            final noteTag = defRemind > 0 ? "[REMIND:$defRemind]" : "";
            await _cloud.addSchedule(
              owner: widget.settings.userRole,
              title: cmd.cleanTitle,
              dateStr: dateStr,
              timeRange: cmd.timeRange,
              category: "academic",
              note: noteTag,
            );
            if (mounted) {
              showGoldenToast(
                context,
                "已语音添加日程",
                "${cmd.cleanTitle} · $dateStr ${cmd.timeRange}",
              );
            }
          } else {
            final hasDeadline =
                cmd.deadlineText != null && cmd.deadlineText!.isNotEmpty;

            double? ddlHours;
            if (hasDeadline) {
              ddlHours = _extractDeadlineHours(cmd);
            }

            await _cloud.addTodo(
              widget.settings.userRole,
              cmd.cleanTitle,
              ddlHours,
            );

            if (mounted) {
              showGoldenToast(
                context,
                hasDeadline ? "已语音添加带DDL待办" : "已语音添加待办",
                hasDeadline
                    ? "${cmd.cleanTitle} (${cmd.deadlineText})"
                    : cmd.cleanTitle,
              );
            }
          }
          await _pullCloudData();
        } catch (_) {
          if (mounted) {
            showGoldenToast(context, "语音添加失败", "网络波动，未能保存到云端");
          }
        }
      },
    );
  }

  /// 将 ParsedVoiceCommand 的 DDL 日期与时刻换算为距离现在的剩余小时数（double）
  double _extractDeadlineHours(ParsedVoiceCommand cmd) {
    final now = DateTime.now();
    int hour = 23;
    int minute = 59;

    final dlText = cmd.deadlineText ?? "";
    final timeMatch = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(dlText);
    if (timeMatch != null) {
      hour = (int.tryParse(timeMatch.group(1) ?? '') ?? 23).clamp(0, 23);
      minute = (int.tryParse(timeMatch.group(2) ?? '') ?? 59).clamp(0, 59);
    } else if (cmd.timeRange != "全天") {
      final rangeMatch = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(cmd.timeRange);
      if (rangeMatch != null) {
        hour = (int.tryParse(rangeMatch.group(1) ?? '') ?? 23).clamp(0, 23);
        minute = (int.tryParse(rangeMatch.group(2) ?? '') ?? 59).clamp(0, 59);
      }
    }

    int year = cmd.date.year;
    int month = cmd.date.month;
    int day = cmd.date.day;

    final mdMatch = RegExp(r'(\d{1,2})月(\d{1,2})[日号]?').firstMatch(dlText);
    if (mdMatch != null) {
      month = (int.tryParse(mdMatch.group(1) ?? '') ?? month).clamp(1, 12);
      day = (int.tryParse(mdMatch.group(2) ?? '') ?? day).clamp(1, 31);
      if (DateTime(year, month, day, hour, minute).isBefore(now)) {
        year += 1;
      }
    }

    final target = DateTime(year, month, day, hour, minute);
    final diffMinutes = target.difference(now).inMinutes;
    if (diffMinutes <= 0) return 1.0;
    return double.parse((diffMinutes / 60.0).toStringAsFixed(1));
  }

  List<TodoRow> _myRows = [];
  List<TodoRow> _partnerRows = [];

  final Map<int, bool> _lastPartnerDoneMap = {};
  final Map<int, String> _lastPartnerScheduleSigMap = {};
  double _lastPartnerNudgeTs = 0.0;
  bool _partnerInit = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadLocalCache();
    _pullCloudData();
    unawaited(_loadVoiceFabOffset());
    _syncTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) => _pullCloudData());
    Future.delayed(const Duration(seconds: 2), _silentCheckUpdate);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_pullCloudData());
    }
  }

  Future<void> _loadLocalCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawJson = prefs.getString("aegis_cached_todos_v1");
      if (rawJson == null || rawJson.isEmpty) return;

      final decoded = jsonDecode(rawJson) as List<dynamic>;
      final all = decoded
          .map((e) => TodoRow.from(e as Map))
          .where((r) => !_isNudgeRow(r))
          .toList();
      final myRole = widget.settings.userRole;
      final partnerRole = myRole == "tong" ? "ning" : "tong";

      if (mounted && _myRows.isEmpty && _partnerRows.isEmpty) {
        final cachedMine = all.where((r) => r["owner"] == myRole).toList();
        setState(() {
          _myRows = cachedMine;
          _partnerRows = all.where((r) => r["owner"] == partnerRole).toList();
        });
        unawaited(NotificationService.instance.syncTodoReminders(
          cachedMine,
          widget.settings.remindBeforeMinutes,
        ));
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncTimer?.cancel();
    super.dispose();
  }

  Future<void> _silentCheckUpdate() async {
    try {
      final info = await GiteeUpdater().checkForUpdate();
      if (info != null && mounted) {
        showGoldenToast(context, "发现新版本 ${info.version}", "前往「设置 → 检查更新」即可一键升级");
      }
    } catch (_) {}
  }

  Future<void> _pullCloudData() async {
    try {
      final allRaw = await _cloud.fetchAll();
      final myRole = widget.settings.userRole;
      final partnerRole = myRole == "tong" ? "ning" : "tong";
      final partnerName = myRole == "tong" ? "成员B" : "成员A";
      final isDndNow = widget.settings.isInDndPeriod;

      // 1. 提取对方的心跳轻敲 / 隔空爱心雨信号行并触发动效与通知
      double latestPartnerNudgeTs = 0.0;
      String latestPartnerNudgeTitle = "";
      for (final r in allRaw) {
        if (r["owner"] == partnerRole && _isNudgeRow(r)) {
          final title = (r["title"] ?? "").toString();
          if (title == "__AEGIS_SNAP_REQ__" || title == "__AEGIS_SNAP_RES__") {
            continue;
          }
          final ts = (r["updated_at"] as num?)?.toDouble() ?? 0.0;
          if (ts > latestPartnerNudgeTs) {
            latestPartnerNudgeTs = ts;
            latestPartnerNudgeTitle = title;
          }
        }
      }

      if (!_partnerInit) {
        _lastPartnerNudgeTs = latestPartnerNudgeTs;
      } else if (latestPartnerNudgeTs > _lastPartnerNudgeTs + 0.1) {
        _lastPartnerNudgeTs = latestPartnerNudgeTs;
        final isLoveSignal = latestPartnerNudgeTitle == "__AEGIS_LOVE_NUDGE__";

        if (!isDndNow) {
          unawaited(HapticEngine.instance.heartbeatNudge());
          unawaited(NotificationService.instance.notifyPartnerNudge(partnerName));
        }

        if (mounted) {
          if (isLoveSignal) {
            final myDisplayName = myRole == "tong" ? "成员A" : "成员B";
            RomanticHeartOverlay.show(
              context,
              customMessage: "$partnerName对你说：$myDisplayName，我也超级爱你❤️",
            );
          } else {
            showGoldenToast(
              context,
              "收到$partnerName的心跳轻敲",
              "对方刚刚在想你啦",
            );
          }
        }
      }

      // 2. 过滤掉信号行，保持待办与日程纯净
      final all = allRaw.where((r) => !_isNudgeRow(r)).toList();
      final mine = all.where((r) => r["owner"] == myRole).toList();
      final partner = all.where((r) => r["owner"] == partnerRole).toList();
      final partnerTodos = partner.where((r) => (r["source"] ?? "todo").toString() != "schedule").toList();

      // 2A. 伴侣完成待办通知（关联 notifyPartnerTodoDone 与夜间免打扰）
      final currentPartnerDoneMap = <int, bool>{};
      for (final item in partnerTodos) {
        final id = item["id"] as int?;
        if (id != null) {
          currentPartnerDoneMap[id] = item["is_done"] == true;
        }
      }

      if (_partnerInit && widget.settings.notifyPartnerTodoDone) {
        final newlyCompletedTitles = <String>[];
        for (final item in partnerTodos) {
          final id = item["id"] as int?;
          final isNowDone = item["is_done"] == true;
          if (id != null && isNowDone && _lastPartnerDoneMap[id] != true) {
            newlyCompletedTitles.add((item["title"] ?? "未命名待办").toString());
          }
        }

        if (newlyCompletedTitles.isNotEmpty) {
          final isAllDone = partnerTodos.isNotEmpty && partnerTodos.every((r) => r["is_done"] == true);
          if (mounted) {
            showGoldenToast(
              context,
              isAllDone ? "$partnerName已清空全部待办" : "$partnerName完成了一条待办",
              newlyCompletedTitles.map((t) => "「$t」").join("、"),
            );
          }
          if (!isDndNow) {
            unawaited(NotificationService.instance.notifyPartnerTodoCompleted(
              partnerName: partnerName,
              completedTitles: newlyCompletedTitles,
              isAllDone: isAllDone,
            ));
          }
        }
      }
      _lastPartnerDoneMap
        ..clear()
        ..addAll(currentPartnerDoneMap);

      // 2B. 伴侣变更日程通知（关联 notifyPartnerScheduleChange 与夜间免打扰）
      final partnerSchedules = partner.where((r) => (r["source"] ?? "todo").toString() == "schedule").toList();
      final currentScheduleSigMap = <int, String>{};
      for (final item in partnerSchedules) {
        final id = item["id"] as int?;
        if (id != null) {
          currentScheduleSigMap[id] = "${item["title"]}|${item["date_str"]}|${item["time_range"]}|${item["note"]}";
        }
      }

      if (_partnerInit && widget.settings.notifyPartnerScheduleChange) {
        final changedScheduleTitles = <String>[];
        for (final item in partnerSchedules) {
          final id = item["id"] as int?;
          if (id == null) continue;
          final sig = currentScheduleSigMap[id] ?? "";
          if (_lastPartnerScheduleSigMap[id] != sig) {
            changedScheduleTitles.add((item["title"] ?? "新日程").toString());
          }
        }

        if (changedScheduleTitles.isNotEmpty && mounted) {
          showGoldenToast(
            context,
            "$partnerName更新了日程安排",
            changedScheduleTitles.map((t) => "「$t」").join("、"),
          );
        }
      }
      _lastPartnerScheduleSigMap
        ..clear()
        ..addAll(currentScheduleSigMap);

      _partnerInit = true;

      if (mounted) {
        setState(() {
          _myRows = mine;
          _partnerRows = partner;
        });
      }

      // 夜间免打扰时段内暂停同步本地闹钟提醒
      if (!isDndNow) {
        unawaited(NotificationService.instance.syncTodoReminders(
          mine,
          widget.settings.remindBeforeMinutes,
        ));
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString("aegis_cached_todos_v1", jsonEncode(all));
    } catch (_) {}
  }

  void _handleScrollCollapseChanged(bool collapsed) {
    if (_collapseHeader == collapsed || !mounted) return;

    final now = DateTime.now();
    // 仅在“折叠”方向防抖，恢复展开（collapsed == false）时立即执行，确保滑回顶部绝不卡死
    if (collapsed && now.difference(_lastHeaderToggleAt).inMilliseconds < 320) {
      return;
    }

    _lastHeaderToggleAt = now;
    setState(() => _collapseHeader = collapsed);
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isWide = screenWidth >= 600;

    final pages = [
      TodoPage(
        settings: widget.settings,
        cloud: _cloud,
        myRows: _myRows,
        partnerRows: _partnerRows,
        onRefresh: _pullCloudData,
        onScrollCollapseChanged: _handleScrollCollapseChanged,
      ),
      SchedulePage(
        settings: widget.settings,
        cloud: _cloud,
        myRows: _myRows,
        partnerRows: _partnerRows,
        onRefresh: _pullCloudData,
        onScrollCollapseChanged: _handleScrollCollapseChanged,
      ),
      PomodoroPage(settings: widget.settings),
      SettingPage(
        settings: widget.settings,
        onSyncNow: _pullCloudData,
      ),
    ];

    final navBar = LiquidGlassNavBar(
      currentIndex: _navIndex,
      onTap: (i) => setState(() {
        if (_navIndex != i) {
          _collapseHeader = false;
        }
        _navIndex = i;
      }),
      items: const [
        LiquidNavItem(
          icon: Icons.check_box_outlined,
          activeIcon: Icons.check_box_rounded,
          label: "待办",
        ),
        LiquidNavItem(
          icon: Icons.calendar_month_outlined,
          activeIcon: Icons.calendar_month_rounded,
          label: "月历",
        ),
        LiquidNavItem(
          icon: Icons.timer_outlined,
          activeIcon: Icons.timer_rounded,
          label: "番茄钟",
        ),
        LiquidNavItem(
          icon: Icons.settings_outlined,
          activeIcon: Icons.settings_rounded,
          label: "设置",
        ),
      ],
    );

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                _buildAnimatedTopBar(),
                Expanded(
                  child: FluentPageSwitcher(
                    currentIndex: _navIndex,
                    pages: pages,
                  ),
                ),
              ],
            ),
          ),
          // 底部液体玻璃导航栏
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: isWide
                ? Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: navBar,
              ),
            )
                : navBar,
          ),
          // 可自由拖动、默认右下角、松手自动吸附左右边缘的语音悬浮球 + 独立状态气泡
          Builder(
            builder: (context) {
              const double fabSize = 52.0;
              const double edgeMargin = 16.0;
              final size = MediaQuery.sizeOf(context);
              final padding = MediaQuery.paddingOf(context);

              final topSafe = padding.top + 60.0;
              final bottomSafe = padding.bottom + 84.0;

              final maxX = (size.width - fabSize - edgeMargin)
                  .clamp(edgeMargin, double.infinity);
              final maxY = (size.height - fabSize - bottomSafe)
                  .clamp(topSafe, double.infinity);

              final currentOffset = _voiceFabOffset ?? Offset(maxX, maxY);
              final clampedX = currentOffset.dx.clamp(edgeMargin, maxX);
              final clampedY = currentOffset.dy.clamp(topSafe, maxY);
              final isOnLeftSide = clampedX < size.width * 0.45;
              final showBubbleBelow = clampedY < topSafe + 64.0;

              return Stack(
                children: [
                  if (_voiceStatusTip.isNotEmpty)
                    Positioned(
                      left: isOnLeftSide ? edgeMargin : null,
                      right: isOnLeftSide ? null : edgeMargin,
                      top: showBubbleBelow ? (clampedY + fabSize + 10.0) : null,
                      bottom: showBubbleBelow
                          ? null
                          : (size.height - clampedY + 10.0),
                      child: VoiceStatusBubble(
                        text: _voiceStatusTip,
                        isRecording: _voiceIsRecording,
                        cancelOnRelease: _voiceCancelOnRelease,
                      ),
                    ),
                  AnimatedPositioned(
                    duration: _isDraggingVoiceFab
                        ? Duration.zero
                        : const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    left: clampedX,
                    top: clampedY,
                    width: fabSize,
                    height: fabSize,
                    child: _buildVoiceFab(
                      onDragUpdate: (delta) {
                        setState(() {
                          _isDraggingVoiceFab = true;
                          _voiceFabOffset = Offset(
                            (clampedX + delta.dx).clamp(edgeMargin, maxX),
                            (clampedY + delta.dy).clamp(topSafe, maxY),
                          );
                        });
                      },
                      onDragEnd: () {
                        final snapX = clampedX < (size.width - fabSize) / 2
                            ? edgeMargin
                            : maxX;
                        final snapped = Offset(snapX, clampedY);
                        setState(() {
                          _isDraggingVoiceFab = false;
                          _voiceFabOffset = snapped;
                        });
                        unawaited(_saveVoiceFabOffset(snapped));
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/app_settings.dart';
import 'core/constants.dart';
import 'core/gitee_updater.dart';
import 'services/auth_space_service.dart';
import 'services/background_keep_alive.dart';
import 'services/cloud_todo_service.dart';
import 'services/haptic_engine.dart';
import 'services/inbox_service.dart';
import 'services/notification_service.dart';
import 'widgets/christmas_decor.dart';
import 'widgets/golden_toast.dart';
import 'widgets/inbox_sheet.dart';
import 'widgets/tips_banner.dart';
import 'widgets/fluent_motion.dart';
import 'widgets/liquid_glass_nav_bar.dart';
import 'widgets/partner_nudge_button.dart';
import 'widgets/romantic_heart_overlay.dart';
import 'widgets/voice_quick_input.dart';
import 'pages/auth_pairing_page.dart';
import 'pages/todo_page.dart';
import 'pages/schedule_page.dart';
import 'pages/pomodoro_page.dart';
import 'pages/profile_page.dart';
import 'core/space_relation_theme.dart';
import 'core/session_keeper.dart';
import 'services/desktop_widget_service.dart';
import 'services/realtime_sync_service.dart';
import 'widgets/status_picker_sheet.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = AppSettings();
  await settings.init();
  await AuthSpaceService.instance.init();
  SessionKeeper.instance.init();
  await DesktopWidgetService.init();
  await InboxService.instance.init();
  await NotificationService.instance.init();
  await BackgroundKeepAlive.initAndStart();
  AppConstants.fetchCloudConfig();
  runApp(AegisMobileApp(settings: settings));
}

class AegisMobileApp extends StatefulWidget {
  final AppSettings settings;
  const AegisMobileApp({super.key, required this.settings});

  @override
  State<AegisMobileApp> createState() => _AegisMobileAppState();
}

class _AegisMobileAppState extends State<AegisMobileApp> {
  final AuthSpaceService _auth = AuthSpaceService.instance;
  bool _enteredHome = false;
  bool _fromSettings = false;
  int _homeInitialIndex = 0;

  @override
  void initState() {
    super.initState();
    _enteredHome = _auth.isLoggedIn;
    if (_auth.isLoggedIn) {
      unawaited(_initSessionAndProfile());
    }
  }

  Future<void> _initSessionAndProfile() async {
    await SessionKeeper.instance.ensureValidSession();
    await _auth.syncProfileAndSpace();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.settings, _auth]),
      builder: (context, _) {
        ThemeMode mode = ThemeMode.system;
        if (widget.settings.themeMode == "light") mode = ThemeMode.light;
        if (widget.settings.themeMode == "dark") mode = ThemeMode.dark;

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

        if (!_auth.isLoggedIn) {
          _enteredHome = false;
          _fromSettings = false;
          _homeInitialIndex = 0;
        }
        final showHome = _auth.isLoggedIn && _enteredHome;

        return MaterialApp(
          title: "Aegis",
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: lightBase,
          darkTheme: darkBase,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [
            Locale('zh', 'CN'),
            Locale('en', 'US'),
          ],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: AnimatedSwitcher(
            duration: const Duration(milliseconds: 360),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: showHome
                ? MainHomeScreen(
              key: const ValueKey<String>("main_home"),
              settings: widget.settings,
              initialNavIndex: _homeInitialIndex,
              onOpenSpacePairing: () => setState(() {
                _fromSettings = true;
                _homeInitialIndex = 3;
                _enteredHome = false;
              }),
            )
                : AuthPairingPage(
              key: const ValueKey<String>("auth_pairing"),
              isFromSettings: _fromSettings,
              onEnterApp: () => setState(() {
                _enteredHome = true;
                _fromSettings = false;
              }),
            ),
          ),
        );
      },
    );
  }
}

class MainHomeScreen extends StatefulWidget {
  final AppSettings settings;
  final int initialNavIndex;
  final VoidCallback? onOpenSpacePairing;

  const MainHomeScreen({
    super.key,
    required this.settings,
    this.initialNavIndex = 0,
    this.onOpenSpacePairing,
  });

  @override
  State<MainHomeScreen> createState() => _MainHomeScreenState();
}

typedef TodoRow = Map<String, dynamic>;

class _MainHomeScreenState extends State<MainHomeScreen>
    with WidgetsBindingObserver {
  final CloudTodoService _cloud = CloudTodoService();
  final AuthSpaceService _auth = AuthSpaceService.instance;
  int _navIndex = 0;
  int _profileSyncTick = 0;
  bool _collapseHeader = false;
  DateTime _lastHeaderToggleAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastHeartbeatSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  // 增量同步内存基线（按 id 索引所有有效业务行）
  final Map<int, TodoRow> _allItemsById = {};
  double _maxServerUpdatedAt = 0.0;
  bool _hasCompletedFullSync = false;
  Future<void>? _activePullFuture;
  StreamSubscription<Uri?>? _widgetClickSub;

  Offset? _voiceFabOffset;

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

  bool _isHeartbeatRow(Map<String, dynamic> r) {
    final src = (r["source"] ?? "").toString();
    final title = (r["title"] ?? "").toString();
    return src == "heartbeat" ||
        title == "__AEGIS_HEARTBEAT__" ||
        title == "heartbeat";
  }

  bool _isSignalRow(Map<String, dynamic> r) {
    final src = (r["source"] ?? "").toString();
    final title = (r["title"] ?? "").toString();
    return _isHeartbeatRow(r) ||
        src == "nudge" ||
        src == "deleted" ||
        title == "__AEGIS_TIP_SYNC__" ||
        title == "__AEGIS_STATUS_SYNC__" ||
        title == "__AEGIS_NUDGE__" ||
        title == "__AEGIS_LOVE_NUDGE__" ||
        title == "__AEGIS_SNAP_REQ__" ||
        title == "__AEGIS_SNAP_RES__";
  }

  /// 心跳间隔收紧至 30 秒，让在线状态同步更及时
  void _reportPresenceHeartbeat({bool force = false}) {
    if (!_auth.isLoggedIn) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastHeartbeatSentAt).inSeconds < 30) {
      return;
    }
    _lastHeartbeatSentAt = now;
    unawaited(_cloud.sendHeartbeat().catchError((_) {}));
  }

  /// 处理来自桌面小组件的跳转路由（＋ 速记 / ⏱ 专注）
  void _handleWidgetUri(Uri? uri) {
    if (uri == null || uri.host != "widget" || !mounted) return;
    if (uri.path == "/pomodoro") {
      setState(() {
        _collapseHeader = false;
        _navIndex = 2;
      });
    } else if (uri.path == "/quick_add") {
      setState(() {
        _collapseHeader = false;
        _navIndex = 0;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showQuickAddSheet();
        }
      });
    }
  }

  /// 桌面点击「＋ 速记」后弹出的极简待办速记面板
  Future<void> _showQuickAddSheet() async {
    final controller = TextEditingController();
    double? selectedDdlHours;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(ctx).bottom,
              ),
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B) : Colors.white,
                  borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.bolt_rounded,
                            color: Color(0xFF0284C7), size: 20),
                        const SizedBox(width: 6),
                        const Text(
                          "桌面速记待办",
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        if (AppConstants.enableVoiceMemo)
                          Text(
                            "也可长按右下角麦克风语音录入",
                            style: TextStyle(
                              fontSize: 11.5,
                              color: isDark ? Colors.white54 : Colors.black45,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: controller,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        hintText: "输入要记录的待办事项...",
                        filled: true,
                        fillColor: isDark
                            ? const Color(0xFF0F172A)
                            : const Color(0xFFF1F5F9),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onSubmitted: (_) async {
                        final text = controller.text.trim();
                        if (text.isEmpty) return;
                        Navigator.pop(ctx);
                        await _submitQuickTodo(text, selectedDdlHours);
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        for (final opt in const [
                          ("无DDL", null),
                          ("2小时内", 2.0),
                          ("今晚截止", 8.0),
                          ("明天", 24.0),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(opt.$1,
                                  style: const TextStyle(fontSize: 12)),
                              selected: selectedDdlHours == opt.$2,
                              onSelected: (_) => setModalState(
                                      () => selectedDdlHours = opt.$2),
                            ),
                          ),
                        const Spacer(),
                        FilledButton(
                          onPressed: () async {
                            final text = controller.text.trim();
                            if (text.isEmpty) return;
                            Navigator.pop(ctx);
                            await _submitQuickTodo(text, selectedDdlHours);
                          },
                          child: const Text("添加"),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _submitQuickTodo(String title, double? ddlHours) async {
    try {
      final valid = await SessionKeeper.instance.ensureValidSession();
      if (!valid) {
        if (mounted) {
          showGoldenToast(context, "登录状态已过期", "请重新登录后再试");
        }
        return;
      }
      await _cloud.addTodo("tong", title, ddlHours);
      if (mounted) {
        showGoldenToast(context, "已速记待办", title);
      }
      await _pullCloudData();
    } catch (_) {
      if (mounted) {
        showGoldenToast(context, "添加失败", "网络波动，未能保存到云端");
      }
    }
  }

  Widget _buildAnimatedTopBar() {
    return ListenableBuilder(
      listenable: Listenable.merge([_auth, InboxService.instance]),
      builder: (context, _) {
        final hasUnread = InboxService.instance.hasUnread;
        final showNudge = AppConstants.enableVoiceMemo && _auth.hasPartner;
        // 为左右两侧预留对称安全间距，防止长文案压到 Logo 或按钮
        final double centerSidePad = showNudge ? 88.0 : 80.0;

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
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // 1. 居中层：TipsBanner 始终锚定整个顶栏正中
                      Padding(
                        padding:
                        EdgeInsets.symmetric(horizontal: centerSidePad),
                        child: AnimatedSize(
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.center,
                          child: TipsBanner(settings: widget.settings),
                        ),
                      ),

                      // 2. 左侧层：Aegis + 圣诞帽（整个帽子可点击）
                      Align(
                        alignment: Alignment.centerLeft,
                        child: ChristmasHatLogo(
                          enabled: ChristmasSeason.isActive,
                          hatSize: 30,
                          offset: const Offset(-14, -14),
                          child: const Text(
                            "Aegis",
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              fontFamily: "sans-serif",
                            ),
                          ),
                        ),
                      ),

                      // 3. 右侧层：收件箱 + 轻敲按钮
                      Align(
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: "消息收件箱",
                              constraints: const BoxConstraints(
                                  minWidth: 34, minHeight: 34),
                              padding: EdgeInsets.zero,
                              onPressed: () => showInboxSheet(context),
                              icon: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  const Icon(Icons.notifications_none_rounded,
                                      size: 22),
                                  if (hasUnread)
                                    const Positioned(
                                      right: -1,
                                      top: -1,
                                      child: PulsingDot(size: 8),
                                    ),
                                ],
                              ),
                            ),
                            if (showNudge) ...[
                              const SizedBox(width: 4),
                              PartnerNudgeButton(
                                myRole: "tong",
                                onSendNudge: () async {
                                  final valid = await SessionKeeper.instance
                                      .ensureValidSession();
                                  if (!valid) {
                                    if (mounted) {
                                      showGoldenToast(
                                        context,
                                        "登录状态已过期",
                                        "请重新登录后再发送轻敲",
                                      );
                                    }
                                    throw StateError("session_expired");
                                  }
                                  await _cloud.sendNudge("tong");
                                },
                              ),
                            ],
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
      },
    );
  }

  Widget _buildVoiceFab({
    void Function(Offset delta)? onDragUpdate,
    VoidCallback? onDragEnd,
  }) {
    return VoiceMicFab(
      userRole: "tong",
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
      onLoveEasterEggTriggered: _auth.isLoveEasterEggAllowed
          ? () async {
        final valid = await SessionKeeper.instance.ensureValidSession();
        if (!valid) return;
        await _cloud.sendNudge("tong", isLove: true);
      }
          : null,
      onParsedCommand: (cmd) async {
        final dateStr =
            "${cmd.date.year.toString().padLeft(4, '0')}-${cmd.date.month.toString().padLeft(2, '0')}-${cmd.date.day.toString().padLeft(2, '0')}";
        try {
          final valid = await SessionKeeper.instance.ensureValidSession();
          if (!valid) {
            if (mounted) {
              showGoldenToast(context, "登录状态已过期", "请重新登录后再试");
            }
            return;
          }

          if (cmd.isSchedule) {
            final defRemind = widget.settings.scheduleDefaultRemindMins;
            final noteTag = defRemind > 0 ? "[REMIND:$defRemind]" : "";
            await _cloud.addSchedule(
              owner: "tong",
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
              "tong",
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
  double _lastPartnerHeartbeatTs = 0.0;
  bool _partnerInit = false;
  bool _pendingRealtimePull = false;
  String? _boundSpaceKey; // 用于识别是否刚绑定/切换了新搭档
  double _spaceBoundTs = 0.0; // 当前空间绑定的时间基准，仅过滤绑定前的旧一次性事件信号

  String get _todoCacheKey =>
      "aegis_cached_todos_${_auth.userId ?? 'guest'}_${_auth.spaceId ?? 'none'}";

  String get _spaceBoundTsKey =>
      "aegis_space_bound_ts_${_auth.userId ?? 'guest'}_${_auth.spaceId ?? 'none'}";

  void _startRealtimeSync() {
    RealtimeSyncService.instance.start(
      onRemoteChange: () async {
        if (_activePullFuture != null) {
          _pendingRealtimePull = true;
          await _activePullFuture;
          if (_pendingRealtimePull && mounted) {
            _pendingRealtimePull = false;
            await _pullCloudData(forceFull: !_hasCompletedFullSync);
          }
          return;
        }
        await _pullCloudData(forceFull: !_hasCompletedFullSync);
      },
    );
  }

  void _startSyncTimer() {
    _syncTimer?.cancel();
    // 接入 Realtime 秒级推送后，定时轮询降为 15 秒一次作为断线兜底，更省电
    _syncTimer = Timer.periodic(
      const Duration(seconds: 15),
          (_) => _pullCloudData(),
    );
  }

  @override
  void initState() {
    _navIndex = widget.initialNavIndex;
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.settings.onSyncCustomTips = (tips) => _cloud.syncCustomTips(tips);
    widget.settings.onSyncMyStatus = (status) async {
      debugPrint(
        "[StatusSync] callback triggered: code=${status?.code}, loggedIn=${_auth.isLoggedIn}, spaceId=${_auth.spaceId}, userId=${_auth.userId}",
      );
      try {
        final valid = await SessionKeeper.instance.ensureValidSession();
        if (!valid) {
          debugPrint("[StatusSync] session expired, skip upload");
          if (mounted) {
            showGoldenToast(context, "状态同步失败", "登录状态已过期，请重新登录");
          }
          return;
        }
        await _cloud.syncMyStatus(status);
        debugPrint("[StatusSync] uploaded ok: ${status?.toJson()}");
      } catch (e) {
        debugPrint("[StatusSync] upload failed: $e");
        if (mounted) {
          showGoldenToast(context, "状态同步失败", "$e");
        }
      }
    };

    _loadLocalCache();
    unawaited(_resumeAndSync());
    unawaited(_loadVoiceFabOffset());
    _startSyncTimer();
    Future.delayed(const Duration(seconds: 2), _silentCheckUpdate);

    // 监听来自桌面小组件的跳转动作（冷启动 + 热唤醒）
    HomeWidget.initiallyLaunchedFromHomeWidget().then(_handleWidgetUri);
    _widgetClickSub = HomeWidget.widgetClicked.listen(_handleWidgetUri);
  }

  /// 切回前台时先确保 Session 有效，再启动实时监听、发送心跳与全量拉取
  Future<void> _resumeAndSync() async {
    final valid = await SessionKeeper.instance.ensureValidSession();
    if (!valid || !mounted) return;
    _startRealtimeSync();
    _reportPresenceHeartbeat(force: true);
    await _pullCloudData(forceFull: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_resumeAndSync());
      _startSyncTimer();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _syncTimer?.cancel();
    }
  }

  Future<void> _loadLocalCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedBoundTs = prefs.getDouble(_spaceBoundTsKey);
      if (savedBoundTs != null && savedBoundTs > 0) {
        _spaceBoundTs = savedBoundTs;
      }
      final rawJson = prefs.getString(_todoCacheKey);
      if (rawJson == null || rawJson.isEmpty) return;

      final decoded = jsonDecode(rawJson) as List<dynamic>;
      final all = decoded
          .map((e) => TodoRow.from(e as Map))
          .where((r) => !_isSignalRow(r))
          .toList();

      if (mounted && _myRows.isEmpty && _partnerRows.isEmpty) {
        for (final r in all) {
          final id = r["id"] as int?;
          if (id != null) {
            _allItemsById[id] = r;
          }
        }
        final cachedMine = all.where((r) => r["owner"] == "tong").toList();
        final cachedPartner = all.where((r) => r["owner"] == "ning").toList();
        setState(() {
          _myRows = cachedMine;
          _partnerRows = cachedPartner;
        });
        unawaited(DesktopWidgetService.syncState(
          myRows: cachedMine,
          partnerRows: cachedPartner,
          settings: widget.settings,
        ));
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widgetClickSub?.cancel();
    widget.settings.onSyncCustomTips = null;
    widget.settings.onSyncMyStatus = null;
    _syncTimer?.cancel();
    RealtimeSyncService.instance.stop();
    super.dispose();
  }

  Future<void> _silentCheckUpdate() async {
    try {
      final info = await GiteeUpdater().checkForUpdate();
      if (info != null && mounted) {
        unawaited(InboxService.instance.addMessage(
          type: InboxType.system,
          title: "发现新版本 ${info.version}",
          body: "前往「我的 → 设置 → 检查更新」即可查看更新内容并升级。",
        ));
      }
    } catch (_) {}
  }

  Future<void> _pullCloudData({bool forceFull = false}) {
    if (_activePullFuture != null && !forceFull) {
      return _activePullFuture!;
    }
    final future =
    _executePullCloudData(forceFull: forceFull).whenComplete(() {
      _activePullFuture = null;
    });
    _activePullFuture = future;
    return future;
  }

  Future<void> _executePullCloudData({bool forceFull = false}) async {
    if (!_auth.isLoggedIn) return;
    final valid = await SessionKeeper.instance.ensureValidSession();
    if (!valid) return;
    RealtimeSyncService.instance.updateAuthToken(_auth.accessToken);

    try {
      _profileSyncTick++;
      final shouldSyncProfile = forceFull || _profileSyncTick % 2 == 1;
      final prevRaw = _auth.rawPartnerNickname;

      // 先同步档案，再检测空间/搭档是否发生变化，确保使用最新绑定状态决定是否全量拉取
      if (shouldSyncProfile) {
        await _auth.syncProfileAndSpace();
      }

      // 提前检测空间/搭档是否发生变化（解绑或重绑定）
      final currentSpaceKey = _auth.hasPartner
          ? "${_auth.spaceId ?? ''}|${_auth.rawPartnerNickname ?? ''}"
          : null;
      final spaceChanged = currentSpaceKey != _boundSpaceKey;
      final prefs = await SharedPreferences.getInstance();

      if (spaceChanged) {
        _boundSpaceKey = currentSpaceKey;
        _partnerInit = false;
        _hasCompletedFullSync = false;
        _maxServerUpdatedAt = 0.0;
        _allItemsById.clear();
        _lastPartnerDoneMap.clear();
        _lastPartnerScheduleSigMap.clear();
        _lastPartnerNudgeTs = 0.0;
        _lastPartnerHeartbeatTs = 0.0;
        _lastHeartbeatSentAt = DateTime.fromMillisecondsSinceEpoch(0);

        // 记录当前空间的绑定时间基准（用于过滤绑定前的历史一次性事件信号）
        if (_auth.hasPartner) {
          final savedTs = prefs.getDouble(_spaceBoundTsKey);
          if (savedTs != null && savedTs > 0) {
            _spaceBoundTs = savedTs;
          } else {
            _spaceBoundTs = DateTime.now().millisecondsSinceEpoch / 1000.0;
            await prefs.setDouble(_spaceBoundTsKey, _spaceBoundTs);
          }
        } else {
          _spaceBoundTs = 0.0;
        }

        // 解绑或切换搭档时立即清空上一位的状态与贴士，并归零同步时间戳
        widget.settings.replacePartnerStatus(null, 0.0);
        widget.settings.replacePartnerTips(const [], 0.0);

        // 立刻向新空间补发一次心跳，并重连 Realtime 订阅
        _reportPresenceHeartbeat(force: true);
        if (_auth.hasPartner) {
          _startRealtimeSync();
        }
      } else {
        _reportPresenceHeartbeat();
      }

      // 若本次空间刚切换，强制走全量拉取，绝不用旧空间的游标
      final useFullSync = forceFull ||
          spaceChanged ||
          !_hasCompletedFullSync ||
          _maxServerUpdatedAt <= 0;

      final fetchedRows = useFullSync
          ? await _cloud.fetchAll()
          : await _cloud.fetchDelta(
        (_maxServerUpdatedAt - 15.0).clamp(0, double.infinity),
      );

      if (shouldSyncProfile && !spaceChanged) {
        final currRaw = _auth.rawPartnerNickname;
        if (prevRaw != null &&
            currRaw != null &&
            prevRaw != currRaw &&
            _auth.hasPartner) {
          final remarkNote = (_auth.partnerRemark ?? "").isNotEmpty
              ? "（当前仍显示你的专属备注「${_auth.partnerRemark}」）"
              : "，可点击下方按钮为对方设置专属备注";
          unawaited(InboxService.instance.addMessage(
            type: InboxType.rename,
            title: "对方修改了个人昵称",
            body: "「$prevRaw」已将个人昵称更改为「$currRaw」$remarkNote",
          ));
        }
      }

      for (final r in fetchedRows) {
        final ts = (r["updated_at"] as num?)?.toDouble() ?? 0.0;
        if (ts > _maxServerUpdatedAt) {
          _maxServerUpdatedAt = ts;
        }
      }

      final partnerName = _auth.partnerNickname ?? "搭档";
      final myDisplayName = _auth.nickname ?? "你";
      final isDndNow = widget.settings.isInDndPeriod;

      // 1. 提取对方的轻敲 / 专属爱心雨 / 新自定义贴士 / 个人状态 / 心跳信号行
      double latestPartnerNudgeTs = 0.0;
      String latestPartnerNudgeTitle = "";
      List<String>? latestPartnerTipList;
      double latestPartnerTipTs = 0.0;
      double latestHbTs = 0.0;

      for (final r in fetchedRows) {
        if (r["owner"] == "ning" && _isSignalRow(r)) {
          final ts = (r["updated_at"] as num?)?.toDouble() ?? 0.0;
          if (_isHeartbeatRow(r)) {
            if (ts > latestHbTs) {
              latestHbTs = ts;
            }
            continue;
          }
          final title = (r["title"] ?? "").toString();

          // 持续状态：自定义贴士（不受 _spaceBoundTs 拦截）
          if (title == "__AEGIS_TIP_SYNC__") {
            if (ts >= latestPartnerTipTs) {
              latestPartnerTipTs = ts;
              final rawNote = (r["note"] ?? "").toString().trim();
              if (rawNote.startsWith("[")) {
                try {
                  final list = jsonDecode(rawNote) as List<dynamic>;
                  latestPartnerTipList = list
                      .map((e) => e.toString().trim())
                      .where((e) => e.isNotEmpty)
                      .toList();
                } catch (_) {
                  latestPartnerTipList = [];
                }
              } else {
                latestPartnerTipList = rawNote.isEmpty ? [] : [rawNote];
              }
            }
            continue;
          }

          // 持续状态：搭档个人状态（不受 _spaceBoundTs 拦截）
          if (title == "__AEGIS_STATUS_SYNC__") {
            final rawNote = (r["note"] ?? "").toString().trim();
            debugPrint(
              "[StatusSync] received from partner: ts=$ts note=$rawNote",
            );
            UserStatus? remoteStatus;
            if (rawNote.isNotEmpty) {
              try {
                remoteStatus = UserStatus.fromJson(jsonDecode(rawNote));
              } catch (e) {
                debugPrint("[StatusSync] parse error: $e");
              }
            }
            widget.settings.replacePartnerStatus(remoteStatus, ts);
            continue;
          }

          if (title == "__AEGIS_SNAP_REQ__" || title == "__AEGIS_SNAP_RES__") {
            continue;
          }

          // 仅对一次性事件信号（轻敲 / 爱心雨）跳过早于绑定时间的历史行
          if (_spaceBoundTs > 0 && ts < _spaceBoundTs) {
            continue;
          }

          if (ts > latestPartnerNudgeTs) {
            latestPartnerNudgeTs = ts;
            latestPartnerNudgeTitle = title;
          }
        }
      }

      if (useFullSync) {
        _lastPartnerHeartbeatTs = latestHbTs;
      } else if (latestHbTs > _lastPartnerHeartbeatTs) {
        _lastPartnerHeartbeatTs = latestHbTs;
      }

      // 1A. 搭档更新了自定义贴士：全量覆盖本地 partnerTips（包含清空为 []）
      // 首次基线同步（_partnerInit == false）只记录时间戳，不弹通知也不进收件箱
      if (latestPartnerTipList != null) {
        final hasNewTip = widget.settings.replacePartnerTips(
          latestPartnerTipList,
          latestPartnerTipTs,
        );
        if (_partnerInit && hasNewTip && latestPartnerTipList.isNotEmpty) {
          if (_collapseHeader && mounted) {
            setState(() => _collapseHeader = false);
          }
          final resolvedTip =
          AppSettings.resolveTipText(latestPartnerTipList.last);
          final tipToastTitle = "$partnerName写了新贴士";
          unawaited(InboxService.instance.addMessage(
            type: InboxType.tip,
            title: tipToastTitle,
            body: resolvedTip,
          ));
          if (mounted) {
            showGoldenToast(
              context,
              tipToastTitle,
              resolvedTip,
              direction: ToastDirection.received,
            );
          }
        }
      }

      if (!_partnerInit) {
        if (latestPartnerNudgeTs > _lastPartnerNudgeTs) {
          _lastPartnerNudgeTs = latestPartnerNudgeTs;
        }
      } else if (latestPartnerNudgeTs > _lastPartnerNudgeTs + 0.1) {
        _lastPartnerNudgeTs = latestPartnerNudgeTs;
        final relTheme = SpaceRelationTheme.fromType(_auth.relationType);
        final isLoveSignal = _auth.isLoveEasterEggAllowed &&
            latestPartnerNudgeTitle == "__AEGIS_LOVE_NUDGE__";
        final toastTitle = isLoveSignal
            ? "收到$partnerName的爱心雨"
            : relTheme.formatReceiveTitle(partnerName);
        final toastBody = isLoveSignal
            ? "$partnerName对你说：$myDisplayName，我也超级爱你❤️"
            : relTheme.formatReceiveBody(partnerName);

        if (!isDndNow) {
          if (widget.settings.nudgeHapticEnabled) {
            unawaited(HapticEngine.instance.heartbeatNudge());
          }
          unawaited(NotificationService.instance.notifyPartnerNudge(partnerName));
        }

        unawaited(InboxService.instance.addMessage(
          type: isLoveSignal ? InboxType.love : InboxType.nudge,
          title: toastTitle,
          body: toastBody,
          isSent: false,
        ));

        if (mounted) {
          showGoldenToast(
            context,
            toastTitle,
            toastBody,
            direction: ToastDirection.received,
          );
          if (isLoveSignal) {
            RomanticHeartOverlay.show(
              context,
              customMessage: toastBody,
            );
          }
        }
      }

      // 2. 合并业务数据（全量模式重建本地表，增量模式按 id 更新或移除软删除行）
      if (useFullSync) {
        _allItemsById.clear();
        for (final r in fetchedRows) {
          if (_isSignalRow(r)) continue;
          final id = r["id"] as int?;
          if (id != null) {
            _allItemsById[id] = r;
          }
        }
        _hasCompletedFullSync = true;
      } else {
        for (final r in fetchedRows) {
          final id = r["id"] as int?;
          if (id == null) continue;
          final src = (r["source"] ?? "").toString();
          if (src == "deleted") {
            _allItemsById.remove(id);
          } else if (!_isSignalRow(r)) {
            _allItemsById[id] = r;
          }
        }
      }

      final all = _allItemsById.values.toList()
        ..sort((a, b) =>
            ((a["id"] as int?) ?? 0).compareTo((b["id"] as int?) ?? 0));
      final mine = all.where((r) => r["owner"] == "tong").toList();
      final partner = all.where((r) => r["owner"] == "ning").toList();
      final partnerTodos = partner
          .where((r) => (r["source"] ?? "todo").toString() != "schedule")
          .toList();

      // 2A. 搭档完成待办 -> 收入收件箱并弹出「收到」横幅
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
          final isAllDone = partnerTodos.isNotEmpty &&
              partnerTodos.every((r) => r["is_done"] == true);
          final todoToastTitle =
          isAllDone ? "$partnerName已清空全部待办" : "$partnerName完成了一条待办";
          final todoToastBody =
          newlyCompletedTitles.map((t) => "「$t」").join("、");

          unawaited(InboxService.instance.addMessage(
            type: InboxType.todo,
            title: todoToastTitle,
            body: todoToastBody,
          ));
          if (mounted) {
            showGoldenToast(
              context,
              todoToastTitle,
              todoToastBody,
              direction: ToastDirection.received,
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

      // 2B. 搭档变更日程 -> 收入收件箱并弹出「收到」横幅
      final partnerSchedules = partner
          .where((r) => (r["source"] ?? "todo").toString() == "schedule")
          .toList();
      final currentScheduleSigMap = <int, String>{};
      for (final item in partnerSchedules) {
        final id = item["id"] as int?;
        if (id != null) {
          currentScheduleSigMap[id] =
          "${item["title"]}|${item["date_str"]}|${item["time_range"]}|${item["note"]}";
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

        if (changedScheduleTitles.isNotEmpty) {
          final schedToastTitle = "$partnerName更新了日程安排";
          final schedToastBody =
          changedScheduleTitles.map((t) => "「$t」").join("、");

          unawaited(InboxService.instance.addMessage(
            type: InboxType.schedule,
            title: schedToastTitle,
            body: schedToastBody,
          ));
          if (mounted) {
            showGoldenToast(
              context,
              schedToastTitle,
              schedToastBody,
              direction: ToastDirection.received,
            );
          }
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

      final nowUnixSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
      final isPartnerOnline = _auth.hasPartner &&
          _lastPartnerHeartbeatTs > 0 &&
          (nowUnixSec - _lastPartnerHeartbeatTs) <= 150.0;

      unawaited(DesktopWidgetService.syncState(
        myRows: mine,
        partnerRows: partner,
        settings: widget.settings,
        partnerTip: widget.settings.partnerTips.isNotEmpty
            ? widget.settings.partnerTips.last
            : "",
        isPartnerOnline: isPartnerOnline,
      ));

      if (!isDndNow) {
        unawaited(NotificationService.instance.syncTodoReminders(
          mine,
          widget.settings.remindBeforeMinutes,
        ));
      }
      await prefs.setString(_todoCacheKey, jsonEncode(all));
    } catch (_) {}
  }

  void _handleScrollCollapseChanged(bool collapsed) {
    if (_collapseHeader == collapsed || !mounted) return;

    final now = DateTime.now();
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
        onRefresh: () => _pullCloudData(forceFull: !_hasCompletedFullSync),
        onScrollCollapseChanged: _handleScrollCollapseChanged,
      ),
      SchedulePage(
        settings: widget.settings,
        cloud: _cloud,
        myRows: _myRows,
        partnerRows: _partnerRows,
        onRefresh: () => _pullCloudData(forceFull: !_hasCompletedFullSync),
        onScrollCollapseChanged: _handleScrollCollapseChanged,
      ),
      PomodoroPage(settings: widget.settings),
      ProfilePage(
        settings: widget.settings,
        onSyncNow: () => _pullCloudData(forceFull: true),
        onOpenSpacePairing: widget.onOpenSpacePairing,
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
          icon: Icons.person_outline_rounded,
          activeIcon: Icons.person_rounded,
          label: "我的",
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
                if (ChristmasSeason.isActive)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    height: _collapseHeader ? 0 : 22,
                    clipBehavior: Clip.hardEdge,
                    decoration: const BoxDecoration(),
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 200),
                      opacity: _collapseHeader ? 0.0 : 1.0,
                      child: const ChristmasStringLights(
                        height: 22,
                        bulbCount: 11,
                      ),
                    ),
                  ),
                Expanded(
                  child: FluentPageSwitcher(
                    currentIndex: _navIndex,
                    pages: pages,
                  ),
                ),
              ],
            ),
          ),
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
          Positioned.fill(
            child: ListenableBuilder(
              listenable: Listenable.merge([_auth, widget.settings]),
              builder: (context, _) => _DraggableEdgeFab(
                settings: widget.settings,
                initialOffset: _voiceFabOffset,
                fabSize: AppConstants.enableVoiceMemo ? 52.0 : 64.0,
                visible: AppConstants.enableVoiceMemo ||
                    (_auth.hasPartner && widget.settings.showNudgeFab),
                onPositionSaved: (offset) {
                  _voiceFabOffset = offset;
                  unawaited(_saveVoiceFabOffset(offset));
                },
                overlayBuilder: (context, clampedX, clampedY, fabSize, maxX,
                    size, topSafe) {
                  if (!AppConstants.enableVoiceMemo ||
                      _voiceStatusTip.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  final isOnLeftSide = clampedX < size.width * 0.45;
                  final showBubbleBelow = clampedY < topSafe + 64.0;
                  return Positioned(
                    left: isOnLeftSide ? 16.0 : null,
                    right: isOnLeftSide ? null : 16.0,
                    top: showBubbleBelow ? (clampedY + fabSize + 10.0) : null,
                    bottom: showBubbleBelow
                        ? null
                        : (size.height - clampedY + 10.0),
                    child: VoiceStatusBubble(
                      text: _voiceStatusTip,
                      isRecording: _voiceIsRecording,
                      cancelOnRelease: _voiceCancelOnRelease,
                    ),
                  );
                },
                childBuilder: (onDragUpdate, onDragEnd) {
                  if (AppConstants.enableVoiceMemo) {
                    return _buildVoiceFab(
                      onDragUpdate: onDragUpdate,
                      onDragEnd: onDragEnd,
                    );
                  }
                  return Center(
                    child: Transform.scale(
                      scale: 1.35,
                      child: PartnerNudgeButton(
                        myRole: "tong",
                        onSendNudge: () async {
                          final valid = await SessionKeeper.instance
                              .ensureValidSession();
                          if (!valid) {
                            if (mounted) {
                              showGoldenToast(
                                context,
                                "登录状态已过期",
                                "请重新登录后再发送轻敲",
                              );
                            }
                            throw StateError("session_expired");
                          }
                          await _cloud.sendNudge("tong");
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (ChristmasSeason.isActive)
            const Positioned.fill(
              child: ChristmasSnowOverlay(flakeCount: 38),
            ),
        ],
      ),
    );
  }
}

class _DraggableEdgeFab extends StatefulWidget {
  final AppSettings settings;
  final Offset? initialOffset;
  final double fabSize;
  final bool visible;
  final ValueChanged<Offset> onPositionSaved;
  final Widget Function(
      BuildContext context,
      double clampedX,
      double clampedY,
      double fabSize,
      double maxX,
      Size size,
      double topSafe,
      )? overlayBuilder;
  final Widget Function(
      void Function(Offset delta) onDragUpdate,
      VoidCallback onDragEnd,
      ) childBuilder;

  const _DraggableEdgeFab({
    required this.settings,
    required this.initialOffset,
    required this.fabSize,
    required this.visible,
    required this.onPositionSaved,
    required this.childBuilder,
    this.overlayBuilder,
  });

  @override
  State<_DraggableEdgeFab> createState() => _DraggableEdgeFabState();
}

class _DraggableEdgeFabState extends State<_DraggableEdgeFab> {
  static const double _edgeMargin = 16.0;
  ValueNotifier<Offset?>? _offsetNotifier;
  bool _isDragging = false;
  Offset? _dragStartGlobal;
  Offset? _offsetAtDragStart;

  ValueNotifier<Offset?> get _safeOffsetNotifier =>
      _offsetNotifier ??= ValueNotifier<Offset?>(widget.initialOffset);

  @override
  void initState() {
    super.initState();
    _offsetNotifier = ValueNotifier<Offset?>(widget.initialOffset);
  }

  @override
  void didUpdateWidget(covariant _DraggableEdgeFab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDragging &&
        widget.initialOffset != oldWidget.initialOffset &&
        widget.initialOffset != null) {
      _safeOffsetNotifier.value = widget.initialOffset;
    }
  }

  @override
  void dispose() {
    _offsetNotifier?.dispose();
    _offsetNotifier = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible) return const SizedBox.shrink();

    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final fabSize = widget.fabSize;

    final topSafe = padding.top + 60.0;
    final bottomSafe = padding.bottom + 84.0;
    final maxX = (size.width - fabSize - _edgeMargin)
        .clamp(_edgeMargin, double.infinity);
    final maxY =
    (size.height - fabSize - bottomSafe).clamp(topSafe, double.infinity);

    Offset clampOffset(Offset raw) => Offset(
      raw.dx.clamp(_edgeMargin, maxX),
      raw.dy.clamp(topSafe, maxY),
    );

    void beginDrag(Offset globalPos, Offset currentClamped) {
      _dragStartGlobal = globalPos;
      _offsetAtDragStart = currentClamped;
      if (!_isDragging) {
        setState(() => _isDragging = true);
      }
    }

    void updateByGlobal(Offset globalPos, Offset fallbackClamped) {
      final startGlobal = _dragStartGlobal ?? globalPos;
      final startOffset = _offsetAtDragStart ?? fallbackClamped;
      if (!_isDragging) {
        setState(() => _isDragging = true);
      }
      _safeOffsetNotifier.value =
          clampOffset(startOffset + (globalPos - startGlobal));
    }

    void updateByDelta(Offset delta, Offset fallbackClamped) {
      final base = _safeOffsetNotifier.value ?? fallbackClamped;
      if (!_isDragging) {
        setState(() => _isDragging = true);
      }
      _safeOffsetNotifier.value = clampOffset(base + delta);
    }

    void finishDrag(Offset fallbackClamped) {
      final base = clampOffset(_safeOffsetNotifier.value ?? fallbackClamped);
      final snapX = base.dx < (size.width - fabSize) / 2 ? _edgeMargin : maxX;
      final snapped = Offset(snapX, base.dy);
      _dragStartGlobal = null;
      _offsetAtDragStart = null;
      _safeOffsetNotifier.value = snapped;
      if (_isDragging) {
        setState(() => _isDragging = false);
      }
      widget.onPositionSaved(snapped);
    }

    return ValueListenableBuilder<Offset?>(
      valueListenable: _safeOffsetNotifier,
      builder: (context, rawOffset, _) {
        final current = rawOffset ?? Offset(maxX, maxY);
        final clamped = clampOffset(current);
        final clampedX = clamped.dx;
        final clampedY = clamped.dy;
        final expandRight = clampedX < (size.width - fabSize) / 2;

        return Stack(
          fit: StackFit.expand,
          children: [
            if (widget.overlayBuilder != null)
              widget.overlayBuilder!(
                context,
                clampedX,
                clampedY,
                fabSize,
                maxX,
                size,
                topSafe,
              ),
            if (!AppConstants.enableVoiceMemo)
              AnimatedPositioned(
                duration: _isDragging
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                left: expandRight ? clampedX : null,
                right: expandRight ? null : (size.width - clampedX - fabSize),
                top: clampedY,
                height: fabSize,
                child: ListenableBuilder(
                  listenable: widget.settings,
                  builder: (context, _) {
                    final st = widget.settings.partnerStatus;
                    final show = widget.settings.showPartnerStatusPill &&
                        st != null &&
                        !_isDragging;
                    final isDark =
                        Theme.of(context).brightness == Brightness.dark;

                    final pillBg = isDark
                        ? const Color(0xFF3B1D2A).withValues(alpha: 0.94)
                        : const Color(0xFFFFF0F3);
                    final pillBorder = isDark
                        ? const Color(0xFFF472B6).withValues(alpha: 0.48)
                        : const Color(0xFFF9A8B8);

                    final fabWidget = SizedBox(
                      key: const ValueKey("nudge_fab_slot"),
                      width: fabSize,
                      height: fabSize,
                      child: RepaintBoundary(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanStart: (d) =>
                              beginDrag(d.globalPosition, clamped),
                          onPanUpdate: (d) =>
                              updateByGlobal(d.globalPosition, clamped),
                          onPanEnd: (_) => finishDrag(clamped),
                          onPanCancel: () => finishDrag(clamped),
                          child: IgnorePointer(
                            ignoring: _isDragging,
                            child: widget.childBuilder(
                                  (delta) => updateByDelta(delta, clamped),
                                  () => finishDrag(clamped),
                            ),
                          ),
                        ),
                      ),
                    );

                    final statusPart = ClipRect(
                      key: const ValueKey("nudge_status_slot"),
                      child: AnimatedSize(
                        duration: const Duration(milliseconds: 300),
                        reverseDuration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        alignment: expandRight
                            ? Alignment.centerLeft
                            : Alignment.centerRight,
                        child: show
                            ? GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => showPartnerStatusDetailSheet(
                            context,
                            st,
                            partnerName: AuthSpaceService
                                .instance.partnerNickname ??
                                "搭档",
                          ),
                          child: ConstrainedBox(
                            constraints:
                            const BoxConstraints(maxWidth: 132),
                            child: Padding(
                              padding: EdgeInsets.only(
                                left: expandRight ? 2 : 16,
                                right: expandRight ? 16 : 2,
                              ),
                              child: AnimatedOpacity(
                                duration:
                                const Duration(milliseconds: 180),
                                opacity: show ? 1.0 : 0.0,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        "${st.emoji} ${st.label}",
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: isDark
                                              ? const Color(0xFFFFE4EC)
                                              : const Color(0xFF881337),
                                        ),
                                      ),
                                    ),
                                    if (st.text.trim().isNotEmpty) ...[
                                      const SizedBox(width: 5),
                                      Container(
                                        width: 5.5,
                                        height: 5.5,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: isDark
                                              ? const Color(0xFFF472B6)
                                              : const Color(0xFFE11D48),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        )
                            : const SizedBox(height: 0, width: 0),
                      ),
                    );

                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      height: fabSize,
                      decoration: BoxDecoration(
                        color: show ? pillBg : pillBg.withValues(alpha: 0.0),
                        borderRadius: BorderRadius.circular(fabSize / 2),
                      ),
                      foregroundDecoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(fabSize / 2),
                        border: Border.all(
                          color: show
                              ? pillBorder
                              : pillBorder.withValues(alpha: 0.0),
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: expandRight
                            ? [fabWidget, statusPart]
                            : [statusPart, fabWidget],
                      ),
                    );
                  },
                ),
              )
            else
              AnimatedPositioned(
                duration: _isDragging
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                left: clampedX,
                top: clampedY,
                width: fabSize,
                height: fabSize,
                child: RepaintBoundary(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (d) => beginDrag(d.globalPosition, clamped),
                    onPanUpdate: (d) =>
                        updateByGlobal(d.globalPosition, clamped),
                    onPanEnd: (_) => finishDrag(clamped),
                    onPanCancel: () => finishDrag(clamped),
                    child: IgnorePointer(
                      ignoring: _isDragging,
                      child: widget.childBuilder(
                            (delta) => updateByDelta(delta, clamped),
                            () => finishDrag(clamped),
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
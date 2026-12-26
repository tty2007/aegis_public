import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppSettings extends ChangeNotifier {
  late SharedPreferences _prefs;

  // 身份与外观
  String userRole = "tong";
  bool isRoleLocked = false;
  String themeMode = "auto";
  bool autoCheckUpdate = true;

  // 首页看板与纪念日/语录设置（纯用户自定义）
  bool showTipsBanner = true;
  bool enableMilestone = false;
  String milestoneTitle = "重要日子";
  DateTime? milestoneDate;
  String badgeTitle = "同行伙伴";
  List<String> enabledTipCategories = [];
  List<String> customTips = [];

  static const String _kPartnerTipsKey = "aegis_partner_tips";
  static const String _kPartnerTipsSyncTsKey = "aegis_partner_tips_sync_ts";

  static const String _kMyStatusKey = "aegis_my_status";
  static const String _kPartnerStatusKey = "aegis_partner_status";
  static const String _kPartnerStatusSyncTsKey = "aegis_partner_status_sync_ts";

  static const String _kShowNudgeFabKey = "aegis_show_nudge_fab";
  static const String _kShowPartnerStatusPillKey =
      "aegis_show_partner_status_pill";
  static const String _kNudgeHapticKey = "aegis_nudge_haptic_enabled";
  static const String _kWeatherEffectEnabledKey =
      "aegis_weather_effect_enabled";
  static const String _kWeatherPreviewModeKey = "aegis_weather_preview_mode";
  static const String _kWeatherIntensityKey = "aegis_weather_intensity";
  static const String _kPrivacyAcceptedKey =
      "aegis_privacy_policy_accepted_v1";

  bool _showNudgeFab = true;
  bool _showPartnerStatusPill = true;
  bool _nudgeHapticEnabled = true;
  bool _privacyPolicyAccepted = false;

  // 环境天气动效设置
  bool _weatherEffectEnabled = false;
  String _weatherPreviewMode = "auto"; // auto | clear | night | cloudy | fog | rain | thunder | snow | wind
  String _weatherIntensity = "soft"; // soft | normal

  bool get showNudgeFab => _showNudgeFab;
  bool get showPartnerStatusPill => _showPartnerStatusPill;
  bool get nudgeHapticEnabled => _nudgeHapticEnabled;
  bool get privacyPolicyAccepted => _privacyPolicyAccepted;
  bool get weatherEffectEnabled => _weatherEffectEnabled;
  String get weatherPreviewMode => _weatherPreviewMode;
  String get weatherIntensity => _weatherIntensity;

  UserStatus? _myStatus;
  UserStatus? _partnerStatus;
  double lastPartnerStatusSyncTs = 0.0;
  Future<void> Function(UserStatus? status)? onSyncMyStatus;

  UserStatus? get myStatus =>
      (_myStatus != null && !_myStatus!.isExpired) ? _myStatus : null;

  UserStatus? get partnerStatus =>
      (_partnerStatus != null && !_partnerStatus!.isExpired)
          ? _partnerStatus
          : null;

  /// 对方写的自定义贴士（只读缓存，绝不混入 customTips）
  List<String> partnerTips = [];
  double lastPartnerTipsSyncTs = 0.0;

  // 搭档新贴士临时透传状态（未开启看板时持续展示，需用户点击后才消失）
  String? unreadPartnerTip;

  Future<void> Function(List<String> tips)? onSyncCustomTips;

  // 番茄钟基础与进阶设置
  int pomodoroFocusMins = 25;
  int pomodoroRestMins = 5;
  int totalFocusMinutes = 0;
  int todayFocusCount = 0;
  String todayFocusDate = "";
  String keepScreenOnMode = "fullscreen"; // "fullscreen" | "running" | "system"
  bool flipToFocus = true;
  bool autoStartRest = false;
  bool autoStartNextFocus = false;
  bool pomodoroSound = true;
  bool pomodoroVibrate = true;
  bool fullscreenAutoDark = false;
  bool pomodoroSyncStatus = true;

  // 同步与通知设置
  bool notifyPartnerTodoDone = true;
  bool notifyPartnerScheduleChange = true;
  bool dndEnabled = true;
  int dndStartHour = 23;
  int dndStartMinute = 0;
  int dndEndHour = 7;
  int dndEndMinute = 30;

  // 待办与日程设置
  int totalTodosDone = 0;
  int _remindBeforeMinutes = 15;
  int get remindBeforeMinutes => _remindBeforeMinutes;
  bool autoCarryOverTodos = true;
  int completedCleanupDays = 0; // 0: 不清理 | 7 | 30
  int scheduleDefaultRemindMins = 15; // 0 | 10 | 15 | 30
  int weekStartDay = 1; // 1: 周一 | 7: 周日

  Map<String, dynamic> unlockedAchievements = {};

  TimeOfDay get dndStart => TimeOfDay(hour: dndStartHour, minute: dndStartMinute);
  TimeOfDay get dndEnd => TimeOfDay(hour: dndEndHour, minute: dndEndMinute);

  /// 将文本中的 [YYYY-MM-DD至今天数] 实时换算为累计天数
  static String resolveTipText(String raw) {
    if (!raw.contains("至今天数]")) return raw;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return raw.replaceAllMapped(
      RegExp(r'\[(\d{4}-\d{2}-\d{2})至今天数\]'),
          (match) {
        final dateStr = match.group(1);
        final parsed = dateStr != null ? DateTime.tryParse(dateStr) : null;
        if (parsed == null) return match.group(0) ?? "";
        final start = DateTime(parsed.year, parsed.month, parsed.day);
        final diff = today.difference(start).inDays + 1;
        return "${diff < 1 ? 1 : diff}";
      },
    );
  }

  /// 计算纪念日/重要日子累计天数（未开启或未选日期时返回 0）
  int get milestoneDays {
    if (!enableMilestone || milestoneDate == null) return 0;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = DateTime(
      milestoneDate!.year,
      milestoneDate!.month,
      milestoneDate!.day,
    );
    final diff = today.difference(start).inDays + 1;
    return diff < 1 ? 1 : diff;
  }

  /// 格式化纪念日日期（如 2026.01.01）
  String get formattedMilestoneDate {
    if (milestoneDate == null) return "未设置";
    final y = milestoneDate!.year.toString().padLeft(4, '0');
    final m = milestoneDate!.month.toString().padLeft(2, '0');
    final d = milestoneDate!.day.toString().padLeft(2, '0');
    return "$y.$m.$d";
  }

  /// 判断当前时刻是否处于夜间免打扰时段（支持跨午夜，如 23:00 - 07:30）
  bool get isInDndPeriod {
    if (!dndEnabled) return false;
    final now = TimeOfDay.now();
    final nowMins = now.hour * 60 + now.minute;
    final startMins = dndStartHour * 60 + dndStartMinute;
    final endMins = dndEndHour * 60 + dndEndMinute;
    if (startMins == endMins) return false;
    if (startMins < endMins) {
      return nowMins >= startMins && nowMins < endMins;
    } else {
      return nowMins >= startMins || nowMins < endMins;
    }
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();

    final rawMyStatus = _prefs.getString(_kMyStatusKey);
    if (rawMyStatus != null && rawMyStatus.isNotEmpty) {
      try {
        final decoded = UserStatus.fromJson(jsonDecode(rawMyStatus));
        _myStatus = (decoded != null && !decoded.isExpired) ? decoded : null;
      } catch (_) {}
    }
    final rawPartnerStatus = _prefs.getString(_kPartnerStatusKey);
    if (rawPartnerStatus != null && rawPartnerStatus.isNotEmpty) {
      try {
        final decoded = UserStatus.fromJson(jsonDecode(rawPartnerStatus));
        _partnerStatus =
        (decoded != null && !decoded.isExpired) ? decoded : null;
      } catch (_) {}
    }
    lastPartnerStatusSyncTs = _prefs.getDouble(_kPartnerStatusSyncTsKey) ?? 0.0;

    _showNudgeFab = _prefs.getBool(_kShowNudgeFabKey) ?? true;
    _showPartnerStatusPill =
        _prefs.getBool(_kShowPartnerStatusPillKey) ?? true;
    _nudgeHapticEnabled = _prefs.getBool(_kNudgeHapticKey) ?? true;
    _privacyPolicyAccepted = _prefs.getBool(_kPrivacyAcceptedKey) ?? false;
    _weatherEffectEnabled = _prefs.getBool(_kWeatherEffectEnabledKey) ?? false;
    final rawPreviewMode = _prefs.getString(_kWeatherPreviewModeKey) ?? "auto";
    if (rawPreviewMode == "rain") {
      _weatherPreviewMode = "moderate_rain";
      unawaited(_prefs.setString(_kWeatherPreviewModeKey, _weatherPreviewMode));
    } else if (rawPreviewMode == "snow") {
      _weatherPreviewMode = "moderate_snow";
      unawaited(_prefs.setString(_kWeatherPreviewModeKey, _weatherPreviewMode));
    } else {
      _weatherPreviewMode = rawPreviewMode;
    }
    _weatherIntensity = _prefs.getString(_kWeatherIntensityKey) ?? "soft";

    userRole = _prefs.getString("user_role") ?? "tong";
    isRoleLocked = _prefs.getBool("is_role_locked") ?? false;
    themeMode = _prefs.getString("theme_mode") ?? "auto";
    autoCheckUpdate = _prefs.getBool("auto_check_update") ?? true;

    // 读取看板与纪念日/语录配置
    partnerTips = _prefs.getStringList(_kPartnerTipsKey) ?? [];
    lastPartnerTipsSyncTs = _prefs.getDouble(_kPartnerTipsSyncTsKey) ?? 0.0;

    showTipsBanner = _prefs.getBool("aegis_show_tips_banner") ?? true;

    enableMilestone = _prefs.getBool("aegis_enable_milestone") ?? false;
    milestoneTitle = _prefs.getString("aegis_milestone_title") ?? "重要日子";
    badgeTitle = _prefs.getString("aegis_badge_title") ?? "同行伙伴";
    final savedDateStr = _prefs.getString("aegis_milestone_date");
    if (savedDateStr != null && savedDateStr.isNotEmpty) {
      milestoneDate = DateTime.tryParse(savedDateStr);
    }
    enabledTipCategories = [];
    customTips = _prefs.getStringList("aegis_custom_tips") ?? [];

    pomodoroFocusMins = _prefs.getInt("pomodoro_focus_mins") ?? 25;
    pomodoroRestMins = _prefs.getInt("pomodoro_rest_mins") ?? 5;
    totalFocusMinutes = _prefs.getInt("total_focus_minutes") ?? 0;
    todayFocusCount = _prefs.getInt("today_focus_count") ?? 0;
    todayFocusDate = _prefs.getString("today_focus_date") ?? "";
    keepScreenOnMode = _prefs.getString("aegis_keep_screen_on") ?? "fullscreen";
    flipToFocus = _prefs.getBool("aegis_flip_to_focus") ?? true;
    autoStartRest = _prefs.getBool("aegis_auto_start_rest") ?? false;
    autoStartNextFocus = _prefs.getBool("aegis_auto_start_next_focus") ?? false;
    pomodoroSound = _prefs.getBool("aegis_pomodoro_sound") ?? true;
    pomodoroVibrate = _prefs.getBool("aegis_pomodoro_vibrate") ?? true;
    fullscreenAutoDark = _prefs.getBool("aegis_fullscreen_auto_dark") ?? false;
    pomodoroSyncStatus = _prefs.getBool("aegis_pomodoro_sync_status") ?? true;

    notifyPartnerTodoDone = _prefs.getBool("aegis_notify_partner_todo") ?? true;
    notifyPartnerScheduleChange =
        _prefs.getBool("aegis_notify_partner_schedule") ?? true;
    dndEnabled = _prefs.getBool("aegis_dnd_enabled") ?? true;
    dndStartHour = _prefs.getInt("aegis_dnd_start_h") ?? 23;
    dndStartMinute = _prefs.getInt("aegis_dnd_start_m") ?? 0;
    dndEndHour = _prefs.getInt("aegis_dnd_end_h") ?? 7;
    dndEndMinute = _prefs.getInt("aegis_dnd_end_m") ?? 30;

    totalTodosDone = _prefs.getInt("total_todos_done") ?? 0;
    _remindBeforeMinutes = _prefs.getInt("remind_before_minutes") ?? 15;
    autoCarryOverTodos = _prefs.getBool("aegis_auto_carry_over_todos") ?? true;
    completedCleanupDays = _prefs.getInt("aegis_completed_cleanup_days") ?? 0;
    scheduleDefaultRemindMins =
        _prefs.getInt("aegis_schedule_default_remind") ?? 15;
    weekStartDay = _prefs.getInt("aegis_week_start_day") ?? 1;

    final rawAch = _prefs.getString("unlocked_achievements");
    if (rawAch != null && rawAch.isNotEmpty) {
      try {
        unlockedAchievements = jsonDecode(rawAch);
      } catch (_) {}
    }
    notifyListeners();
  }

  // 轻敲悬浮按钮与状态胶囊个性化设置
  Future<void> setShowNudgeFab(bool v) async {
    _showNudgeFab = v;
    await _prefs.setBool(_kShowNudgeFabKey, v);
    notifyListeners();
  }

  Future<void> setShowPartnerStatusPill(bool v) async {
    _showPartnerStatusPill = v;
    await _prefs.setBool(_kShowPartnerStatusPillKey, v);
    notifyListeners();
  }

  Future<void> setNudgeHapticEnabled(bool v) async {
    _nudgeHapticEnabled = v;
    await _prefs.setBool(_kNudgeHapticKey, v);
    notifyListeners();
  }

  Future<void> setPrivacyPolicyAccepted(bool v) async {
    _privacyPolicyAccepted = v;
    await _prefs.setBool(_kPrivacyAcceptedKey, v);
    notifyListeners();
  }

  // 环境天气动效设置写入
  Future<void> setWeatherEffectEnabled(bool v) async {
    _weatherEffectEnabled = v;
    await _prefs.setBool(_kWeatherEffectEnabledKey, v);
    notifyListeners();
  }

  Future<void> setWeatherPreviewMode(String mode) async {
    _weatherPreviewMode = mode;
    await _prefs.setString(_kWeatherPreviewModeKey, mode);
    notifyListeners();
  }

  Future<void> setWeatherIntensity(String intensity) async {
    _weatherIntensity = intensity;
    await _prefs.setString(_kWeatherIntensityKey, intensity);
    notifyListeners();
  }

  // 看板与纪念日/语录配置写入
  Future<void> setShowTipsBanner(bool v) async {
    showTipsBanner = v;
    // 只有当本地已有可轮播语录或开启纪念日时，开启常驻看板才收起临时透传贴士
    if (v &&
        (customTips.isNotEmpty ||
            partnerTips.isNotEmpty ||
            (enableMilestone && milestoneDate != null))) {
      unreadPartnerTip = null;
    }
    await _prefs.setBool("aegis_show_tips_banner", v);
    notifyListeners();
  }

  /// 从云端拉取/实时同步语录列表时调用（不触发 onSyncCustomTips 防止死循环）
  Future<void> applySyncedCustomTips(List<String> tips) async {
    final cleaned =
    tips.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    customTips = cleaned;
    await _prefs.setStringList("aegis_custom_tips", customTips);
    notifyListeners();
  }

  Future<void> setMyStatus(UserStatus? status) async {
    _myStatus = status;
    if (status == null) {
      await _prefs.remove(_kMyStatusKey);
    } else {
      await _prefs.setString(_kMyStatusKey, jsonEncode(status.toJson()));
    }
    notifyListeners();
    unawaited(onSyncMyStatus?.call(status));
  }

  /// 静默更新搭档状态（不弹通知、不进收件箱）
  void replacePartnerStatus(UserStatus? remoteStatus, double remoteTs) {
    // 切换搭档或解绑时强制重置
    if (remoteStatus == null && remoteTs == 0.0) {
      final hadStatus = _partnerStatus != null;
      _partnerStatus = null;
      lastPartnerStatusSyncTs = 0.0;
      _prefs.remove(_kPartnerStatusKey);
      _prefs.setDouble(_kPartnerStatusSyncTsKey, 0.0);
      if (hadStatus) notifyListeners();
      return;
    }

    if (remoteTs < lastPartnerStatusSyncTs && _partnerStatus != null) return;
    lastPartnerStatusSyncTs = remoteTs;
    _prefs.setDouble(_kPartnerStatusSyncTsKey, remoteTs);

    final next = (remoteStatus != null && !remoteStatus.isExpired)
        ? remoteStatus
        : null;
    final changed =
        _partnerStatus?.toJson().toString() != next?.toJson().toString();
    _partnerStatus = next;

    if (next == null) {
      _prefs.remove(_kPartnerStatusKey);
    } else {
      _prefs.setString(_kPartnerStatusKey, jsonEncode(next.toJson()));
    }
    if (changed) notifyListeners();
  }

  /// 用云端对方的完整 tips 列表覆盖本地缓存（含空数组清空），返回是否有新增条目
  bool replacePartnerTips(List<String> remoteTips, double remoteTs) {
    // 切换搭档或解绑时强制重置
    if (remoteTips.isEmpty && remoteTs == 0.0) {
      final hadTips = partnerTips.isNotEmpty || unreadPartnerTip != null;
      partnerTips = [];
      unreadPartnerTip = null;
      lastPartnerTipsSyncTs = 0.0;
      _prefs.setStringList(_kPartnerTipsKey, partnerTips);
      _prefs.setDouble(_kPartnerTipsSyncTsKey, 0.0);
      if (hadTips) notifyListeners();
      return false;
    }

    if (remoteTs <= lastPartnerTipsSyncTs) return false;

    final cleaned = remoteTips
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final prevSet = partnerTips.toSet();
    final hasNew = cleaned.any((t) => !prevSet.contains(t));

    lastPartnerTipsSyncTs = remoteTs;
    partnerTips = cleaned;

    // 独立持久化，绝不写入 customTips
    _prefs.setStringList(_kPartnerTipsKey, partnerTips);
    _prefs.setDouble(_kPartnerTipsSyncTsKey, lastPartnerTipsSyncTs);

    notifyListeners();
    return hasNew;
  }

  /// 用户点击看板后收起临时透传贴士
  void dismissUnreadPartnerTip() {
    if (unreadPartnerTip != null) {
      unreadPartnerTip = null;
      notifyListeners();
    }
  }

  Future<void> setEnableMilestone(bool v) async {
    enableMilestone = v;
    await _prefs.setBool("aegis_enable_milestone", v);
    notifyListeners();
  }

  Future<void> setMilestoneInfo({
    String? title,
    DateTime? date,
    String? badge,
  }) async {
    if (title != null && title.trim().isNotEmpty) {
      milestoneTitle = title.trim();
      await _prefs.setString("aegis_milestone_title", milestoneTitle);
    }
    if (date != null) {
      milestoneDate = DateTime(date.year, date.month, date.day);
      await _prefs.setString(
          "aegis_milestone_date", milestoneDate!.toIso8601String());
    }
    if (badge != null && badge.trim().isNotEmpty) {
      badgeTitle = badge.trim();
      await _prefs.setString("aegis_badge_title", badgeTitle);
    }
    notifyListeners();
  }

  Future<void> toggleTipCategory(String category, bool enabled) async {
    enabledTipCategories = [];
    await _prefs.setStringList("aegis_tip_categories", const []);
    notifyListeners();
  }

  Future<void> addCustomTip(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    customTips = [...customTips, clean];
    await _prefs.setStringList("aegis_custom_tips", customTips);
    notifyListeners();
    unawaited(onSyncCustomTips?.call(customTips));
  }

  Future<void> updateCustomTip(int index, String text) async {
    final clean = text.trim();
    if (clean.isEmpty || index < 0 || index >= customTips.length) return;
    final next = List<String>.from(customTips);
    next[index] = clean;
    customTips = next;
    await _prefs.setStringList("aegis_custom_tips", next);
    notifyListeners();
    unawaited(onSyncCustomTips?.call(customTips));
  }

  Future<void> removeCustomTip(int index) async {
    if (index < 0 || index >= customTips.length) return;
    final next = List<String>.from(customTips);
    next.removeAt(index);
    customTips = next;
    await _prefs.setStringList("aegis_custom_tips", next);
    notifyListeners();
    unawaited(onSyncCustomTips?.call(customTips));
  }

  /// 批量删除自定义贴士（按索引一次性移除，避免多次触发云端同步）
  Future<void> removeCustomTips(Iterable<int> indices) async {
    final sorted = indices
        .where((i) => i >= 0 && i < customTips.length)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a)); // 倒序删除避免索引偏移
    if (sorted.isEmpty) return;

    final next = List<String>.from(customTips);
    for (final idx in sorted) {
      next.removeAt(idx);
    }
    customTips = next;
    await _prefs.setStringList("aegis_custom_tips", next);
    notifyListeners();
    unawaited(onSyncCustomTips?.call(customTips));
  }

  Future<void> bindRole(String role) async {
    userRole = role;
    isRoleLocked = true;
    await _prefs.setString("user_role", role);
    await _prefs.setBool("is_role_locked", true);
    notifyListeners();
  }

  Future<void> setThemeMode(String mode) async {
    themeMode = mode;
    await _prefs.setString("theme_mode", mode);
    notifyListeners();
  }

  Future<void> setPomodoroDurations(int focus, int rest) async {
    pomodoroFocusMins = focus;
    pomodoroRestMins = rest;
    await _prefs.setInt("pomodoro_focus_mins", focus);
    await _prefs.setInt("pomodoro_rest_mins", rest);
    notifyListeners();
  }

  Future<void> setKeepScreenOnMode(String mode) async {
    keepScreenOnMode = mode;
    await _prefs.setString("aegis_keep_screen_on", mode);
    notifyListeners();
  }

  Future<void> setFlipToFocus(bool v) async {
    flipToFocus = v;
    await _prefs.setBool("aegis_flip_to_focus", v);
    notifyListeners();
  }

  Future<void> setAutoStartRest(bool v) async {
    autoStartRest = v;
    await _prefs.setBool("aegis_auto_start_rest", v);
    notifyListeners();
  }

  Future<void> setAutoStartNextFocus(bool v) async {
    autoStartNextFocus = v;
    await _prefs.setBool("aegis_auto_start_next_focus", v);
    notifyListeners();
  }

  Future<void> setPomodoroSound(bool v) async {
    pomodoroSound = v;
    await _prefs.setBool("aegis_pomodoro_sound", v);
    notifyListeners();
  }

  Future<void> setPomodoroVibrate(bool v) async {
    pomodoroVibrate = v;
    await _prefs.setBool("aegis_pomodoro_vibrate", v);
    notifyListeners();
  }

  Future<void> setFullscreenAutoDark(bool v) async {
    fullscreenAutoDark = v;
    await _prefs.setBool("aegis_fullscreen_auto_dark", v);
    notifyListeners();
  }

  Future<void> setPomodoroSyncStatus(bool v) async {
    pomodoroSyncStatus = v;
    await _prefs.setBool("aegis_pomodoro_sync_status", v);
    notifyListeners();
  }

  Future<void> setNotifyPartnerTodoDone(bool v) async {
    notifyPartnerTodoDone = v;
    await _prefs.setBool("aegis_notify_partner_todo", v);
    notifyListeners();
  }

  Future<void> setNotifyPartnerScheduleChange(bool v) async {
    notifyPartnerScheduleChange = v;
    await _prefs.setBool("aegis_notify_partner_schedule", v);
    notifyListeners();
  }

  Future<void> setDndEnabled(bool v) async {
    dndEnabled = v;
    await _prefs.setBool("aegis_dnd_enabled", v);
    notifyListeners();
  }

  Future<void> setDndTime(
      {required bool isStart, required TimeOfDay time}) async {
    if (isStart) {
      dndStartHour = time.hour;
      dndStartMinute = time.minute;
      await _prefs.setInt("aegis_dnd_start_h", time.hour);
      await _prefs.setInt("aegis_dnd_start_m", time.minute);
    } else {
      dndEndHour = time.hour;
      dndEndMinute = time.minute;
      await _prefs.setInt("aegis_dnd_end_h", time.hour);
      await _prefs.setInt("aegis_dnd_end_m", time.minute);
    }
    notifyListeners();
  }

  Future<void> setRemindBeforeMinutes(int minutes) async {
    _remindBeforeMinutes = minutes;
    notifyListeners();
    await _prefs.setInt("remind_before_minutes", minutes);
  }

  Future<void> setAutoCarryOverTodos(bool v) async {
    autoCarryOverTodos = v;
    await _prefs.setBool("aegis_auto_carry_over_todos", v);
    notifyListeners();
  }

  Future<void> setCompletedCleanupDays(int days) async {
    completedCleanupDays = days;
    await _prefs.setInt("aegis_completed_cleanup_days", days);
    notifyListeners();
  }

  Future<void> setScheduleDefaultRemindMins(int mins) async {
    scheduleDefaultRemindMins = mins;
    await _prefs.setInt("aegis_schedule_default_remind", mins);
    notifyListeners();
  }

  Future<void> setWeekStartDay(int day) async {
    weekStartDay = day;
    await _prefs.setInt("aegis_week_start_day", day);
    notifyListeners();
  }

  Future<void> recordFocusComplete(int mins) async {
    final todayStr = DateTime.now().toIso8601String().substring(0, 10);
    if (todayFocusDate != todayStr) {
      todayFocusDate = todayStr;
      todayFocusCount = 0;
    }
    todayFocusCount += 1;
    totalFocusMinutes += mins;
    await _prefs.setString("today_focus_date", todayFocusDate);
    await _prefs.setInt("today_focus_count", todayFocusCount);
    await _prefs.setInt("total_focus_minutes", totalFocusMinutes);
    _checkAchievement("act_focus", totalFocusMinutes, [25, 300, 1200, 3000]);
    notifyListeners();
  }

  Future<void> incrementTodoDone() async {
    totalTodosDone += 1;
    await _prefs.setInt("total_todos_done", totalTodosDone);
    _checkAchievement("act_todos", totalTodosDone, [1, 5, 20, 100, 300]);
    notifyListeners();
  }

  void _checkAchievement(String id, int currentVal, List<int> targets) {
    int targetLv = 0;
    for (int i = 0; i < targets.length; i++) {
      if (currentVal >= targets[i]) targetLv = i + 1;
    }
    if (targetLv <= 0) return;
    final prevLv = (unlockedAchievements[id]?["level"] as int?) ?? 0;
    if (targetLv > prevLv) {
      unlockedAchievements[id] = {
        "level": targetLv,
        "time": DateTime.now().toString().substring(0, 16),
      };
      _prefs.setString(
          "unlocked_achievements", jsonEncode(unlockedAchievements));
    }
  }
}

class UserStatus {
  final String code;
  final String emoji;
  final String label;
  final String text;
  final double updatedAt;
  final double expiresAt;

  const UserStatus({
    required this.code,
    required this.emoji,
    required this.label,
    this.text = "",
    required this.updatedAt,
    required this.expiresAt,
  });

  bool get isExpired {
    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
    return expiresAt > 0 && nowSec >= expiresAt;
  }

  /// 胶囊内展示的紧凑文案
  String get shortDisplay =>
      text.trim().isNotEmpty ? "$emoji ${text.trim()}" : "$emoji $label";

  /// 设置页展示的完整文案
  String get fullDisplay => text.trim().isNotEmpty
      ? "$emoji $label · ${text.trim()}"
      : "$emoji $label";

  Map<String, dynamic> toJson() => {
    "code": code,
    "emoji": emoji,
    "label": label,
    "text": text,
    "updated_at": updatedAt,
    "expires_at": expiresAt,
  };

  static UserStatus? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final code = (raw["code"] ?? "").toString().trim();
    final emoji = (raw["emoji"] ?? "").toString().trim();
    final label = (raw["label"] ?? "").toString().trim();
    if (code.isEmpty || label.isEmpty) return null;
    return UserStatus(
      code: code,
      emoji: emoji,
      label: label,
      text: (raw["text"] ?? "").toString().trim(),
      updatedAt: (raw["updated_at"] as num?)?.toDouble() ?? 0.0,
      expiresAt: (raw["expires_at"] as num?)?.toDouble() ?? 0.0,
    );
  }
}
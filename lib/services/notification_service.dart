import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

typedef RowMap = Map<String, dynamic>;

class NotificationService {
  static final NotificationService instance = NotificationService._();
  NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
  FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  int _instantSeq = 2000000;

  static const String _instantChannelId = 'aegis_instant_alert_v4';
  static const String _nudgeChannelId = 'aegis_nudge_alert_v3';
  static const String _alarmChannelId = 'aegis_alarm_v4';

  Future<void> init({bool isBackground = false}) async {
    if (_initialized) return;

    try {
      tz.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));
    } catch (_) {}

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(android: androidInit);

    await _plugin.initialize(settings: initSettings);

    // 显式向 Android / HyperOS 预先注册高优先级轻敲渠道，确保横幅与震动生效
    final androidImpl = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (androidImpl != null) {
      await androidImpl.createNotificationChannel(
        AndroidNotificationChannel(
          _nudgeChannelId,
          'Aegis 双人轻敲提醒',
          description: '实时接收搭档发送的轻敲震动提醒',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          vibrationPattern: Int64List.fromList([0, 140, 100, 180]),
        ),
      );
      await androidImpl.createNotificationChannel(
        const AndroidNotificationChannel(
          _alarmChannelId,
          'Aegis 日程与待办闹钟',
          description: '待办截止、日程与番茄钟结束的精确提醒',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
        ),
      );
    }

    if (!isBackground) {
      await requestPermissions();
    }
    _initialized = true;
  }

  /// 申请通知权限与精确闹钟权限，返回通知权限是否可用
  Future<bool> requestPermissions() async {
    final androidImpl = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final notifGranted = await androidImpl?.requestNotificationsPermission();
    await androidImpl?.requestExactAlarmsPermission();
    return notifGranted ?? true;
  }

  /// 发送即时系统通知并保留在下拉通知栏
  Future<void> showInstant({
    int? id,
    required String title,
    required String body,
  }) async {
    await init();
    final notifId = id ?? (_instantSeq++ % 899999 + 2000000);

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        _instantChannelId,
        'Aegis 伙伴动态与即时提醒',
        channelDescription: '伙伴完成待办与即时动态通知',
        importance: Importance.max,
        priority: Priority.max,
        visibility: NotificationVisibility.public,
        autoCancel: true,
        playSound: true,
        enableVibration: true,
        ticker: 'Aegis 提醒',
      ),
    );

    await _plugin.show(
      id: notifId,
      title: title,
      body: body,
      notificationDetails: details,
    );
  }

  /// 收到搭档轻敲时的系统级横幅通知 + 双连震波形（兼容前后台 Isolate 调用）
  Future<void> notifyPartnerNudge(
      String partnerName, {
        bool isLove = false,
        String? customBody,
        bool isBackground = false,
      }) async {
    await init(isBackground: isBackground);
    final notifId = _instantSeq++ % 899999 + 2000000;
    final title =
    isLove ? '收到$partnerName的爱心雨' : '收到$partnerName的轻敲';
    final body = customBody ?? '$partnerName轻敲了你一下';

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _nudgeChannelId,
        'Aegis 双人轻敲提醒',
        channelDescription: '实时接收搭档发送的轻敲震动提醒',
        importance: Importance.max,
        priority: Priority.max,
        visibility: NotificationVisibility.public,
        category: AndroidNotificationCategory.message,
        autoCancel: true,
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 140, 100, 180]),
        ticker: title,
      ),
    );

    await _plugin.show(
      id: notifId,
      title: title,
      body: body,
      notificationDetails: details,
    );
  }

  /// 兼容 main.dart：伙伴完成待办通知
  Future<void> notifyPartnerTodoCompleted({
    required String partnerName,
    required List<String> completedTitles,
    bool isAllDone = false,
  }) async {
    if (completedTitles.isEmpty) return;
    final title = isAllDone
        ? "$partnerName 完成了全部待办"
        : "$partnerName 完成了 ${completedTitles.length} 项待办";
    await showInstant(
      title: title,
      body: completedTitles.join("、"),
    );
  }

  /// 注册系统级精确定时提醒
  Future<void> scheduleReminder({
    required int id,
    required String title,
    required String body,
    required DateTime triggerTime,
    bool fullScreenIntent = true,
  }) async {
    await init();
    final now = DateTime.now();
    if (triggerTime.isBefore(now)) {
      if (kDebugMode) {
        debugPrint('[Notif] skip past id=$id trigger=$triggerTime now=$now');
      }
      return;
    }

    final androidImpl = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (kDebugMode && androidImpl != null) {
      final enabled = await androidImpl.areNotificationsEnabled();
      final exact = await androidImpl.canScheduleExactNotifications();
      debugPrint(
        '[Notif] precheck id=$id enabled=$enabled exact=$exact trigger=$triggerTime now=$now',
      );
    }

    final tzTime = tz.TZDateTime.from(triggerTime, tz.local);
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _alarmChannelId,
        'Aegis 日程与待办闹钟',
        channelDescription: '待办截止、日程与番茄钟结束的精确提醒',
        importance: Importance.max,
        priority: Priority.max,
        visibility: NotificationVisibility.public,
        category: AndroidNotificationCategory.alarm,
        fullScreenIntent: fullScreenIntent,
        playSound: true,
        enableVibration: true,
      ),
    );

    try {
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: tzTime,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      );
      if (kDebugMode) {
        debugPrint('[Notif] scheduled exact id=$id at $tzTime');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Notif] exact FAILED id=$id err=$e, trying alarmClock');
      }
      try {
        await _plugin.zonedSchedule(
          id: id,
          title: title,
          body: body,
          scheduledDate: tzTime,
          notificationDetails: details,
          androidScheduleMode: AndroidScheduleMode.alarmClock,
        );
        if (kDebugMode) {
          debugPrint('[Notif] scheduled alarmClock id=$id at $tzTime');
        }
      } catch (e2) {
        if (kDebugMode) {
          debugPrint('[Notif] alarmClock FAILED id=$id err=$e2, trying inexact');
        }
        try {
          await _plugin.zonedSchedule(
            id: id,
            title: title,
            body: body,
            scheduledDate: tzTime,
            notificationDetails: details,
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          );
          if (kDebugMode) {
            debugPrint('[Notif] scheduled inexact id=$id at $tzTime');
          }
        } catch (e3) {
          if (kDebugMode) {
            debugPrint('[Notif] inexact FAILED id=$id err=$e3');
          }
        }
      }
    }
  }

  Future<void> cancel(int id) async {
    if (kDebugMode) {
      debugPrint('[Notif] cancel id=$id');
    }
    await _plugin.cancel(id: id);
  }

  /// 兼容 main.dart：同步待办与日程定时提醒
  Future<void> syncTodoReminders(
      List<RowMap> rows,
      int advanceMinutes,
      ) async {
    await syncAllReminders(myRows: rows, advanceMinutes: advanceMinutes);
  }

  int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

  DateTime? _nextScheduleNotifyTime({
    required DateTime origStart,
    required String note,
    required String category,
    required int advanceMinutes,
    required DateTime now,
  }) {
    final countMatch = RegExp(r'\[COUNT:(\d+)\]').firstMatch(note);
    final maxCount =
    countMatch != null ? int.tryParse(countMatch.group(1) ?? '') : null;

    DateTime? occurrenceAt(int idx) {
      if (maxCount != null && idx >= maxCount) return null;
      if (idx == 0) return origStart;

      if (note.contains('[DAILY]')) {
        return origStart.add(Duration(days: idx));
      } else if (note.contains('[MONTHLY]')) {
        final totalMonths = (origStart.year * 12 + origStart.month - 1) + idx;
        final y = totalMonths ~/ 12;
        final m = totalMonths % 12 + 1;
        final d = origStart.day.clamp(1, _daysInMonth(y, m));
        return DateTime(y, m, d, origStart.hour, origStart.minute);
      } else if (note.contains('[HALFYEARLY]')) {
        final totalMonths =
            (origStart.year * 12 + origStart.month - 1) + idx * 6;
        final y = totalMonths ~/ 12;
        final m = totalMonths % 12 + 1;
        final d = origStart.day.clamp(1, _daysInMonth(y, m));
        return DateTime(y, m, d, origStart.hour, origStart.minute);
      } else if (note.contains('[YEARLY]') || category == 'life') {
        final y = origStart.year + idx;
        final d = origStart.day.clamp(1, _daysInMonth(y, origStart.month));
        return DateTime(y, origStart.month, d, origStart.hour, origStart.minute);
      } else {
        final m = RegExp(r'\[CUSTOM:(\d+):(day|week|month)\]').firstMatch(note);
        if (m != null) {
          final interval = (int.tryParse(m.group(1) ?? '1') ?? 1).clamp(1, 999);
          final unit = m.group(2) ?? 'day';
          if (unit == 'day') {
            return origStart.add(Duration(days: idx * interval));
          } else if (unit == 'week') {
            return origStart.add(Duration(days: idx * interval * 7));
          } else if (unit == 'month') {
            final totalMonths =
                (origStart.year * 12 + origStart.month - 1) + idx * interval;
            final y = totalMonths ~/ 12;
            final mon = totalMonths % 12 + 1;
            final d = origStart.day.clamp(1, _daysInMonth(y, mon));
            return DateTime(y, mon, d, origStart.hour, origStart.minute);
          }
        }
      }
      return null;
    }

    for (int idx = 0; idx < 500; idx++) {
      final occ = occurrenceAt(idx);
      if (occ == null) return null;
      final notifyAt = occ.subtract(Duration(minutes: advanceMinutes));
      if (notifyAt.isAfter(now)) {
        return notifyAt;
      }
    }
    return null;
  }

  /// 全量刷新定时闹钟（不调用 cancelAll，避免清除已弹出的通知）
  Future<void> syncAllReminders({
    required List<RowMap> myRows,
    required int advanceMinutes,
  }) async {
    await init();
    if (advanceMinutes <= 0) return;

    final now = DateTime.now();
    for (final r in myRows) {
      final id = r['id'];
      if (id is! int || id <= 0) continue;

      final src = (r['source'] ?? 'todo').toString();
      final title = (r['title'] ?? '').toString();

      if (src == 'todo') {
        if (r['is_done'] == true) {
          await cancel(id);
          continue;
        }
        final rawDdl = r['deadline'];
        if (rawDdl is num && rawDdl > 0) {
          final ddl = DateTime.fromMillisecondsSinceEpoch(
              (rawDdl.toDouble() * 1000).round());
          final notifyAt = ddl.subtract(Duration(minutes: advanceMinutes));
          if (notifyAt.isAfter(now)) {
            await scheduleReminder(
              id: id,
              title: '待办即将截止（提前 $advanceMinutes 分钟）',
              body: title,
              triggerTime: notifyAt,
            );
          }
        }
      } else if (src == 'schedule') {
        final dateStr = (r['date_str'] ?? '').toString();
        final timeRange = (r['time_range'] ?? '全天').toString();
        final note = (r['note'] ?? '').toString();
        final cat = (r['category'] ?? 'academic').toString();
        final parts = dateStr.split('-');
        if (parts.length != 3) continue;

        final y = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final d = int.tryParse(parts[2]);
        if (y == null || m == null || d == null) continue;

        int hour = 9;
        int minute = 0;
        final timeMatch = RegExp(r'^(\d{2}):(\d{2})').firstMatch(timeRange);
        if (timeMatch != null) {
          hour = int.tryParse(timeMatch.group(1) ?? '9') ?? 9;
          minute = int.tryParse(timeMatch.group(2) ?? '0') ?? 0;
        }

        final origStart = DateTime(y, m, d, hour, minute);
        final notifyAt = _nextScheduleNotifyTime(
          origStart: origStart,
          note: note,
          category: cat,
          advanceMinutes: advanceMinutes,
          now: now,
        );
        if (notifyAt != null) {
          await scheduleReminder(
            id: 1000000 + id,
            title: '日程提醒（提前 $advanceMinutes 分钟）',
            body: '$title（$timeRange）',
            triggerTime: notifyAt,
          );
        }
      }
    }
  }
}
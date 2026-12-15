import 'dart:convert';
import 'dart:ui';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants.dart';
import 'notification_service.dart';

@pragma('vm:entry-point')
void startAegisKeepAliveCallback() {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  FlutterForegroundTask.setTaskHandler(_AegisKeepAliveTaskHandler());
}

class _AegisKeepAliveTaskHandler extends TaskHandler {
  bool _isPolling = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    await _pollNudgeInBackground();
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    _pollNudgeInBackground();
  }

  @override
  Future<void> onDestroy(DateTime timestamp, [bool isTimeout = false]) async {}

  double _parseTimestamp(dynamic raw) {
    if (raw is num) return raw.toDouble();
    if (raw is String && raw.isNotEmpty) {
      final dt = DateTime.tryParse(raw);
      if (dt != null) {
        return dt.millisecondsSinceEpoch / 1000.0;
      }
    }
    return 0.0;
  }

  Future<String?> _refreshTokenInBg(
      SharedPreferences prefs, String refreshToken) async {
    try {
      final dio = Dio(BaseOptions(
        baseUrl: "${AppConstants.supabaseUrl}/auth/v1",
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 6),
        headers: {
          "apikey": AppConstants.supabaseAnonKey,
          "Content-Type": "application/json",
        },
      ));
      final resp = await dio.post(
        "/token",
        queryParameters: {"grant_type": "refresh_token"},
        data: {"refresh_token": refreshToken},
      );
      final data = resp.data;
      if (data is Map) {
        final newAccess = data["access_token"] as String?;
        final newRefresh = data["refresh_token"] as String?;
        if (newAccess != null && newAccess.isNotEmpty) {
          await prefs.setString("auth_access_token", newAccess);
        }
        if (newRefresh != null && newRefresh.isNotEmpty) {
          await prefs.setString("auth_refresh_token", newRefresh);
        }
        return newAccess;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _pollNudgeInBackground() async {
    if (_isPolling) return;
    _isPolling = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();

      String? accessToken = prefs.getString("auth_access_token");
      final refreshToken = prefs.getString("auth_refresh_token");
      final userId = prefs.getString("auth_user_id");
      final userEmail =
      (prefs.getString("auth_user_email") ?? "").trim().toLowerCase();
      final spaceId = prefs.getString("auth_space_id");
      final myNickname = (prefs.getString("auth_nickname") ?? "").trim();

      if (accessToken == null ||
          accessToken.isEmpty ||
          userId == null ||
          userId.isEmpty ||
          spaceId == null ||
          spaceId.isEmpty) {
        return;
      }

      Future<Response<dynamic>> fetchNudgeRows(String token) {
        final dio = Dio(BaseOptions(
          baseUrl: "${AppConstants.supabaseUrl}/rest/v1/items",
          connectTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
          headers: {
            "apikey": AppConstants.supabaseAnonKey,
            "Authorization": "Bearer $token",
            "Accept": "application/json",
          },
        ));
        return dio.get("", queryParameters: {
          "space_id": "eq.$spaceId",
          "source": "eq.nudge",
          "select": "owner_id,title,updated_at",
        });
      }

      Response<dynamic> resp;
      try {
        resp = await fetchNudgeRows(accessToken);
      } on DioException catch (e) {
        if (e.response?.statusCode == 401 &&
            refreshToken != null &&
            refreshToken.isNotEmpty) {
          final refreshed = await _refreshTokenInBg(prefs, refreshToken);
          if (refreshed == null || refreshed.isEmpty) return;
          accessToken = refreshed;
          resp = await fetchNudgeRows(accessToken);
        } else {
          return;
        }
      }

      final rows = resp.data is List ? resp.data as List : const [];
      double latestTs = 0.0;
      String latestTitle = "";

      for (final item in rows) {
        if (item is! Map) continue;
        final ownerId = (item["owner_id"] ?? "").toString();
        if (ownerId.isEmpty || ownerId == userId) continue;

        final title = (item["title"] ?? "").toString();
        if (title == "__AEGIS_SNAP_REQ__" || title == "__AEGIS_SNAP_RES__") {
          continue;
        }

        final ts = _parseTimestamp(item["updated_at"]);
        if (ts > latestTs) {
          latestTs = ts;
          latestTitle = title;
        }
      }

      final tsKey = "aegis_last_partner_nudge_ts_$userId";
      final savedTs = prefs.getDouble(tsKey);

      if (savedTs == null) {
        await prefs.setDouble(tsKey, latestTs);
        return;
      }

      // 仅当检测到对方发来新的轻敲时间戳时，才发送一次系统通知与震动
      if (latestTs > savedTs + 0.1) {
        await prefs.setDouble(tsKey, latestTs);

        final remark = (prefs.getString("auth_partner_remark") ?? "").trim();
        final rawPartner =
        (prefs.getString("auth_partner_nickname") ?? "").trim();
        final partnerName = remark.isNotEmpty
            ? remark
            : (rawPartner.isNotEmpty ? rawPartner : "搭档");
        final myDisplayName = myNickname.isNotEmpty ? myNickname : "你";

        const exclusiveEmails = <String>{
          "2543930683@qq.com",
        };
        final isLove = latestTitle == "__AEGIS_LOVE_NUDGE__" &&
            exclusiveEmails.contains(userEmail);

        final notifTitle =
        isLove ? "收到$partnerName的爱心雨" : "收到$partnerName的轻敲";
        final notifBody = isLove
            ? "$partnerName对你说：$myDisplayName，我也超级爱你❤️"
            : "$partnerName轻敲了你一下";

        await NotificationService.instance.notifyPartnerNudge(
          partnerName,
          isLove: isLove,
          customBody: notifBody,
          isBackground: true,
        );

        final pendingKey = "aegis_bg_pending_nudges_$userId";
        final existingRaw = prefs.getString(pendingKey);
        final pendingList = existingRaw != null && existingRaw.isNotEmpty
            ? List<dynamic>.from(jsonDecode(existingRaw) as List)
            : <dynamic>[];
        pendingList.add({
          "title": notifTitle,
          "body": notifBody,
          "isLove": isLove,
        });
        await prefs.setString(pendingKey, jsonEncode(pendingList));
      }
    } catch (_) {
    } finally {
      _isPolling = false;
    }
  }
}

class BackgroundKeepAlive {
  static Future<void> initAndStart() async {
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'aegis_sync_keepalive_silent_v2',
        channelName: 'Aegis 后台静默保活',
        channelDescription: '静默维持网络连接以接收搭档轻敲提醒',
        channelImportance: NotificationChannelImportance.MIN,
        priority: NotificationPriority.MIN,
        enableVibration: false,
        playSound: false,
        showWhen: false,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(3000),
        autoRunOnBoot: true,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );

    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
    await FlutterForegroundTask.startService(
      notificationTitle: 'Aegis 云端同步运行中',
      notificationText: '正在实时守护双人待办与轻敲提醒',
      callback: startAegisKeepAliveCallback,
    );
  }
}
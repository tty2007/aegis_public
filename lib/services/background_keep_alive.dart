import 'package:flutter_foreground_task/flutter_foreground_task.dart';

class BackgroundKeepAlive {
  static Future<void> initAndStart() async {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'aegis_sync_keepalive',
        channelName: 'Aegis 双人实时同步服务',
        channelDescription: '保持后台活跃以实时接收另一半的轻敲与待办动态',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(5000),
        autoRunOnBoot: true,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );

    if (!await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.startService(
        notificationTitle: 'Aegis 云端同步运行中',
        notificationText: '正在实时守护双人待办与心跳轻敲',
      );
    }
  }
}
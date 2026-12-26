import 'app_settings.dart';
import 'env_config.dart';

class AppConstants {
  static const String appVersion = "1.0.0-beta.8";
  static const String releaseApiUrl = EnvConfig.updateCheckUrl;
  static const String repoWebUrl = EnvConfig.updateCheckUrl;

  static const String supabaseUrl = EnvConfig.supabaseUrl;
  static const String supabaseAnonKey = EnvConfig.supabaseAnonKey;

  /// 功能开关：是否启用右下角语音备忘录悬浮球
  static const bool enableVoiceMemo = false;

  /// 版本更新记录（发版脚本会自动将新版本插入到锚点下方）
  static const List changelogHistory = [
    // [AUTO_CHANGELOG_ANCHOR]
    {
      "version": "1.0.0-beta.8",
      "date": "2026-12-26",
      "notes": "优化了一些问题",
    },
    {
      "version": "1.0.0-beta.7",
      "date": "2026-12-26",
      "notes": "优化了一些问题",
    },
    {
      "version": "1.0.0-beta.6",
      "date": "2026-12-25",
      "notes": "优化了一些问题",
    },
    {
      "version": "1.0.0-beta.5",
      "date": "2026-12-21",
      "notes": "优化了一些问题",
    },
    {
      "version": "1.0.0-beta.3",
      "date": "2026-12-20",
      "notes": "优化了日程创建的逻辑和表现方式",
    },
    {
      "version": "1.0.0-beta.4",
      "date": "2026-12-19",
      "notes": "更新了登陆页面 新增了‘状态’",
    },
    {
      "version": "1.0.0-beta.2",
      "date": "2026-12-18",
      "notes": "优化了一些问题",
    },
  ];

  /// 保留方法签名兼容启动流程，不再拉取云端公共鸡汤贴士
  static Future<void> fetchCloudConfig() async {}

  /// 仅返回用户自定义语录与已开启的纪念日，不包含任何系统预设文案
  static List<String> getTipsList([AppSettings? settings]) {
    if (settings == null || !settings.showTipsBanner) {
      return [];
    }

    final List<String> pool = [];

    // 1. 纪念日 / 重要日子播报（仅当用户主动开启并选定了日期时展示）
    if (settings.enableMilestone && settings.milestoneDate != null) {
      final days = settings.milestoneDays;
      final dateStr = settings.formattedMilestoneDate;
      pool.addAll([
        "从 $dateStr 到现在，已经一起走过 $days 天啦~",
        "今天是「${settings.milestoneTitle}」的第 $days 天",
      ]);
    }

    // 2. 用户自定义语录（支持 {days}、{date}、{title} 动态变量）
    if (settings.customTips.isNotEmpty) {
      for (final raw in settings.customTips) {
        final rendered = raw
            .replaceAll('{days}', '${settings.milestoneDays}')
            .replaceAll('{date}', settings.formattedMilestoneDate)
            .replaceAll('{title}', settings.milestoneTitle);
        if (rendered.trim().isNotEmpty) {
          pool.add(rendered);
        }
      }
    }

    return pool;
  }
}
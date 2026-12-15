import 'package:dio/dio.dart';
import 'app_settings.dart';
import 'env_config.dart';

class AppConstants {
  static const String appVersion = "1.0.0-beta.1";
  static const String releaseApiUrl = EnvConfig.updateCheckUrl;
  static const String repoWebUrl = EnvConfig.updateCheckUrl;

  static const String supabaseUrl = EnvConfig.supabaseUrl;
  static const String supabaseAnonKey = EnvConfig.supabaseAnonKey;

  static List<String>? _cloudTips;

  static Future<void> fetchCloudConfig() async {
    if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) return;
    try {
      final headers = <String, dynamic>{
        "apikey": supabaseAnonKey,
      };
      // 仅旧版 JWT 格式密钥需要 Bearer 头，新版 sb_publishable_ 密钥仅需 apikey
      if (supabaseAnonKey.startsWith("eyJ")) {
        headers["Authorization"] = "Bearer $supabaseAnonKey";
      }

      final dio = Dio(BaseOptions(
        baseUrl: "$supabaseUrl/rest/v1/app_config",
        connectTimeout: const Duration(seconds: 6),
        headers: headers,
      ));
      final resp = await dio.get("", queryParameters: {"select": "key,value"});
      for (final row in (resp.data as List)) {
        if (row["key"] == "tips_list" && row["value"] is List) {
          _cloudTips = List<String>.from(row["value"]);
        }
      }
    } catch (_) {}
  }

  static List<String> getTipsList([AppSettings? settings]) {
    if (settings != null && !settings.showTipsBanner) {
      return [];
    }

    final List<String> pool = [];

    // 1. 纪念日 / 重要日子播报（仅当用户主动开启并选定了日期时展示）
    if (settings != null &&
        settings.enableMilestone &&
        settings.milestoneDate != null) {
      final days = settings.milestoneDays;
      final dateStr = settings.formattedMilestoneDate;
      pool.addAll([
        "从 $dateStr 到现在，已经一起走过 $days 天啦~",
        "今天是「${settings.milestoneTitle}」的第 $days 天，继续加油吧",
      ]);
    }

    // 2. 预设语录分类
    final categories = settings?.enabledTipCategories ??
        const ['encouragement', 'partner'];

    if (categories.contains('encouragement')) {
      pool.addAll([
        "忙累了就喝口水，活动一下肩颈，注意保护眼睛哦",
        "无论多忙，都要记得按时吃饭、好好照顾自己",
        "每完成一个小待办，离休息就更近一步啦！",
        "点击左上角的能量进度环，可以查看专属成就图鉴哦~",
      ]);
    }

    if (categories.contains('partner')) {
      pool.addAll([
        "今天也要元气满满呀，和搭档一起推进目标吧~",
        "在忙碌的间隙，别忘了给搭档发个轻量问候",
        "双人列表各自独立编辑，互不打扰又彼此陪伴",
      ]);
    }

    // 3. 云端下发的公共 Tips（如有）
    if (_cloudTips != null && _cloudTips!.isNotEmpty) {
      pool.addAll(_cloudTips!);
    }

    // 4. 用户自定义语录（支持 {days}、{date}、{title} 动态变量）
    if (settings != null && settings.customTips.isNotEmpty) {
      for (final raw in settings.customTips) {
        final rendered = raw
            .replaceAll('{days}', '${settings.milestoneDays}')
            .replaceAll('{date}', settings.formattedMilestoneDate)
            .replaceAll('{title}', settings.milestoneTitle);
        pool.add(rendered);
      }
    }

    // 若用户取消勾选了所有分类且没有自定义语录，提供一条兜底提示
    if (pool.isEmpty) {
      pool.add("专注当下，保持节奏，每天进步一点点~");
    }

    return pool;
  }
}
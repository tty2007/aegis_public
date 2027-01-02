import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/space_relation_theme.dart';
import '../services/auth_space_service.dart';
import '../services/cloud_todo_service.dart';
import '../services/inbox_service.dart';
import '../services/weather_service.dart';
import 'golden_toast.dart';

Future<void> showInboxSheet(BuildContext context) async {
  await InboxService.instance.markAllRead();
  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => const _InboxBottomSheet(),
  );
}

class _InboxBottomSheet extends StatelessWidget {
  const _InboxBottomSheet();

  /// 兼容旧缓存：识别历史消息中的爱心雨与新贴士
  InboxType _resolveEffectiveType(InboxMessage item) {
    if (item.type == InboxType.nudge) {
      if (item.title.contains("新贴士")) {
        return InboxType.tip;
      }
      if (item.title.contains("爱心") || item.body.contains("爱你❤️")) {
        return InboxType.love;
      }
    }
    return item.type;
  }

  /// 判断消息方向（优先使用显式 isSent，历史无标记消息则按标题特征推断）
  bool? _resolveIsSent(InboxMessage item, InboxType effectiveType) {
    if (item.isSent != null) return item.isSent;
    if (effectiveType != InboxType.nudge && effectiveType != InboxType.love) {
      return null;
    }
    if (item.title.startsWith("收到") ||
        item.title.contains("了你") ||
        item.title.contains("向你")) {
      return false;
    }
    if (item.title.startsWith("已") ||
        item.title.startsWith("向") ||
        item.title.startsWith("发送")) {
      return true;
    }
    return null;
  }

  IconData _iconForType(InboxType t) {
    switch (t) {
      case InboxType.rename:
        return Icons.badge_outlined;
      case InboxType.todo:
        return Icons.check_circle_outline_rounded;
      case InboxType.schedule:
        return Icons.event_available_rounded;
      case InboxType.nudge:
        return Icons.waving_hand_rounded;
      case InboxType.love:
        return Icons.favorite_rounded;
      case InboxType.tip:
        return Icons.auto_awesome;
      case InboxType.system:
        return Icons.notifications_outlined;
    }
  }

  Color _colorForType(InboxType t, bool isDark) {
    switch (t) {
      case InboxType.rename:
        return const Color(0xFF0284C7);
      case InboxType.todo:
        return const Color(0xFF10B981);
      case InboxType.schedule:
        return const Color(0xFF8B5CF6);
      case InboxType.nudge:
        return SpaceRelationTheme.fromType(
          AuthSpaceService.instance.relationType,
        ).resolvePrimary(isDark);
      case InboxType.love:
        return const Color(0xFFF43F5E);
      case InboxType.tip:
        return const Color(0xFF0EA5E9);
      case InboxType.system:
        return const Color(0xFFF59E0B);
    }
  }

  String _formatTime(DateTime dt) {
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (now.year == dt.year && now.month == dt.month && now.day == dt.day) {
      return "今天 $hh:$mm";
    }
    return "${dt.month}月${dt.day}日 $hh:$mm";
  }

  Future<void> _openRemarkDialog(BuildContext context) async {
    final auth = AuthSpaceService.instance;
    final ctrl = TextEditingController(text: auth.partnerRemark ?? "");
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("设置搭档专属备注"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "对方当前云端昵称：${auth.rawPartnerNickname ?? "搭档"}",
              style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              maxLength: 16,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: "留空则默认显示对方云端昵称",
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("取消"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("保存"),
          ),
        ],
      ),
    );

    final val = ctrl.text.trim();
    Future.delayed(const Duration(milliseconds: 300), ctrl.dispose);

    if (ok == true) {
      await auth.setPartnerRemark(val);
      if (context.mounted) {
        showGoldenToast(
          context,
          val.isEmpty ? "已清除专属备注" : "专属备注已更新",
          val.isEmpty ? "已恢复显示对方云端昵称" : "全局将显示为「$val」",
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0F172A) : Colors.white;
    final inbox = InboxService.instance;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.68,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
            child: Row(
              children: [
                const Icon(Icons.inbox_rounded,
                    size: 20, color: Color(0xFF0284C7)),
                const SizedBox(width: 8),
                const Text(
                  "动态与系统收件箱",
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                ListenableBuilder(
                  listenable: inbox,
                  builder: (context, _) {
                    if (inbox.messages.isEmpty) return const SizedBox.shrink();
                    return TextButton.icon(
                      onPressed: () => inbox.clearAll(),
                      icon: const Icon(Icons.delete_sweep_outlined, size: 17),
                      label: const Text("清空", style: TextStyle(fontSize: 12.5)),
                    );
                  },
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          const _WeatherCareBanner(),
          Expanded(
            child: ListenableBuilder(
              listenable: Listenable.merge([inbox, AuthSpaceService.instance]),
              builder: (context, _) {
                final list = inbox.messages;
                if (list.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.mark_email_read_outlined,
                            size: 42,
                            color: Colors.grey.withValues(alpha: 0.45)),
                        const SizedBox(height: 8),
                        Text(
                          "暂无新动态",
                          style: TextStyle(
                              fontSize: 13.5, color: Colors.grey.shade500),
                        ),
                      ],
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final item = list[idx];
                    final effectiveType = _resolveEffectiveType(item);
                    final isSent = _resolveIsSent(item, effectiveType);
                    final isChristmasGreeting =
                        effectiveType == InboxType.system &&
                            item.title.contains("圣诞");
                    final baseColor = isChristmasGreeting
                        ? (isDark
                            ? const Color(0xFFEF5350)
                            : const Color(0xFFE53935))
                        : _colorForType(effectiveType, isDark);

                    // 「发出」使用更内敛的灰蓝色调；「收到」使用高亮主题色
                    final isOutgoing = isSent == true;
                    final displayColor = isOutgoing
                        ? (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B))
                        : baseColor;
                    final cardBg = isOutgoing
                        ? (isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : const Color(0xFFF8FAFC))
                        : baseColor.withValues(alpha: isDark ? 0.13 : 0.08);
                    final borderColor = isOutgoing
                        ? Colors.grey.withValues(alpha: isDark ? 0.22 : 0.26)
                        : baseColor.withValues(alpha: isDark ? 0.42 : 0.34);

                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: borderColor,
                          width: isOutgoing ? 0.8 : 1.1,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 左侧图标 + 右下角发出/收到方向角标
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              CircleAvatar(
                                radius: 16,
                                backgroundColor:
                                displayColor.withValues(alpha: 0.15),
                                child: Icon(
                                  isChristmasGreeting
                                      ? Icons.card_giftcard_rounded
                                      : _iconForType(effectiveType),
                                  size: 16.5,
                                  color: displayColor,
                                ),
                              ),
                              if (isSent != null)
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: Container(
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                      color: isOutgoing
                                          ? (isDark
                                          ? const Color(0xFF334155)
                                          : const Color(0xFFE2E8F0))
                                          : baseColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: bgColor,
                                        width: 1.5,
                                      ),
                                    ),
                                    child: Icon(
                                      isOutgoing
                                          ? Icons.north_east_rounded
                                          : Icons.south_west_rounded,
                                      size: 8.5,
                                      color: isOutgoing
                                          ? (isDark
                                          ? Colors.white70
                                          : const Color(0xFF475569))
                                          : Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (isSent != null) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 5.5, vertical: 1.5),
                                        margin:
                                        const EdgeInsets.only(right: 6),
                                        decoration: BoxDecoration(
                                          color: isOutgoing
                                              ? Colors.grey
                                              .withValues(alpha: 0.14)
                                              : baseColor
                                              .withValues(alpha: 0.16),
                                          borderRadius:
                                          BorderRadius.circular(5),
                                        ),
                                        child: Text(
                                          isOutgoing ? "发出" : "收到",
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: isOutgoing
                                                ? (isDark
                                                ? Colors.white60
                                                : const Color(0xFF475569))
                                                : baseColor,
                                          ),
                                        ),
                                      ),
                                    ],
                                    Expanded(
                                      child: Text(
                                        item.title,
                                        style: TextStyle(
                                          fontWeight: isOutgoing
                                              ? FontWeight.w500
                                              : FontWeight.w600,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      _formatTime(item.createdAt),
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.grey.shade500,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  item.body,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.4,
                                    color: isDark
                                        ? Colors.white70
                                        : Colors.black87,
                                  ),
                                ),
                                if (item.careId != null &&
                                    item.careId!.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: isOutgoing
                                        ? Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                item.isAcknowledged
                                                    ? Icons
                                                        .check_circle_rounded
                                                    : Icons
                                                        .schedule_rounded,
                                                size: 13.5,
                                                color: item.isAcknowledged
                                                    ? const Color(0xFF10B981)
                                                    : Colors.grey.shade500,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                item.isAcknowledged
                                                    ? "对方已收到"
                                                    : "等待对方确认",
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight:
                                                      item.isAcknowledged
                                                          ? FontWeight.w600
                                                          : FontWeight.w500,
                                                  color: item.isAcknowledged
                                                      ? const Color(0xFF10B981)
                                                      : Colors.grey.shade500,
                                                ),
                                              ),
                                            ],
                                          )
                                        : item.isAcknowledged
                                            ? Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons
                                                        .check_circle_outline_rounded,
                                                    size: 13.5,
                                                    color: Colors.grey.shade500,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    "已收到",
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      color:
                                                          Colors.grey.shade500,
                                                    ),
                                                  ),
                                                ],
                                              )
                                            : SizedBox(
                                                height: 28,
                                                child: FilledButton.tonal(
                                                  style:
                                                      FilledButton.styleFrom(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 12,
                                                      vertical: 0,
                                                    ),
                                                    backgroundColor: baseColor
                                                        .withValues(alpha: 0.16),
                                                    foregroundColor: baseColor,
                                                    shape:
                                                        RoundedRectangleBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              999),
                                                    ),
                                                  ),
                                                  onPressed: () async {
                                                    final cid = item.careId!;
                                                    await InboxService.instance
                                                        .acknowledgeCare(cid);
                                                    try {
                                                      await CloudTodoService()
                                                          .sendWeatherCareAck(
                                                              cid);
                                                    } catch (_) {}
                                                  },
                                                  child: const Text(
                                                    "收到",
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                  ),
                                ],
                                if (effectiveType == InboxType.rename &&
                                    AuthSpaceService.instance.hasPartner) ...[
                                  const SizedBox(height: 6),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: SizedBox(
                                      height: 28,
                                      child: FilledButton.tonal(
                                        style: FilledButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10),
                                        ),
                                        onPressed: () =>
                                            _openRemarkDialog(context),
                                        child: const Text(
                                          "修改TA的备注",
                                          style: TextStyle(fontSize: 11.5),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 收件箱顶部轻量「天气问候」提示条（有搭档且已获取天气时自动浮现，一键轻敲关心对方）
class _WeatherCareBanner extends StatefulWidget {
  const _WeatherCareBanner();

  @override
  State<_WeatherCareBanner> createState() => _WeatherCareBannerState();
}

class _WeatherCareBannerState extends State<_WeatherCareBanner> {
  static const String _kCooldownKey = "aegis_last_weather_care_sent_ms";
  static const int _cooldownMs = 30 * 60 * 1000; // 30 分钟本地冷却，防手滑连发

  bool _sending = false;
  bool _sent = false;

  @override
  void initState() {
    super.initState();
    _loadCooldown();
  }

  Future<void> _loadCooldown() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastMs = prefs.getInt(_kCooldownKey) ?? 0;
      if (lastMs > 0 &&
          DateTime.now().millisecondsSinceEpoch - lastMs < _cooldownMs) {
        if (mounted) setState(() => _sent = true);
      }
    } catch (_) {}
  }

  (IconData, String, String, Color) _buildCareMeta(
    WeatherSnapshot snap,
    bool isDark,
  ) {
    final tempStr =
        snap.temperatureC != null ? " ${snap.temperatureC!.round()}°C" : "";
    final partner = AuthSpaceService.instance.partnerNickname ?? "搭档";
    final place = snap.cityName.trim().isNotEmpty
        ? "（${snap.cityName.trim()}）"
        : "";

    if (snap.kind.isRain || snap.kind == WeatherKind.thunder) {
      return (
        Icons.umbrella_rounded,
        "$partner那边$place${snap.conditionText}$tempStr · 提醒带伞？",
        "看你那边正在下雨，出门记得带伞别淋湿呀",
        isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
      );
    }
    if (snap.kind.isSnow) {
      return (
        Icons.ac_unit_rounded,
        "$partner那边$place${snap.conditionText}$tempStr · 提醒保暖防滑",
        "看你那边下雪啦，路上小心慢行记得多穿点",
        isDark ? const Color(0xFF7DD3FC) : const Color(0xFF0EA5E9),
      );
    }
    if (snap.kind == WeatherKind.wind) {
      return (
        Icons.air_rounded,
        "$partner那边$place大风$tempStr · 提醒防风添衣",
        "看你那边风挺大的，记得穿暖一点",
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
      );
    }
    if (snap.kind == WeatherKind.fog) {
      return (
        Icons.cloud_outlined,
        "$partner那边$place${snap.conditionText}$tempStr · 提醒外出防护",
        "看你那边有点雾/霾，出门记得注意防护",
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
      );
    }
    if (snap.temperatureC != null && snap.temperatureC! <= 8) {
      return (
        Icons.thermostat_rounded,
        "$partner那边$place气温较低$tempStr · 提醒多穿点",
        "看你那边天气有点凉啦，记得添件衣服别着凉",
        isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
      );
    }
    return (
      snap.isDay ? Icons.wb_sunny_rounded : Icons.nights_stay_rounded,
      "$partner那边$place${snap.conditionText}$tempStr · 发个轻敲问候？",
      "今天你那边天气不错，顺手敲你一下问个好",
      isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
    );
  }

  Future<void> _sendCareNudge(String message) async {
    if (_sending || _sent) return;
    setState(() => _sending = true);
    try {
      final careId = "wc_${DateTime.now().microsecondsSinceEpoch}";
      final cloud = CloudTodoService();
      await cloud.sendWeatherCare(careId: careId, message: message);
      await InboxService.instance.addMessage(
        type: InboxType.nudge,
        title: "已发送天气提醒",
        body: message,
        isSent: true,
        careId: careId,
        isAcknowledged: false,
      );
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(
          _kCooldownKey,
          DateTime.now().millisecondsSinceEpoch,
        );
      } catch (_) {}
      if (mounted) {
        setState(() => _sent = true);
        showGoldenToast(context, "已轻敲提醒搭档", message);
      }
    } catch (e) {
      if (mounted) {
        showGoldenToast(context, "发送失败", "$e");
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ListenableBuilder(
      listenable: Listenable.merge([
        AuthSpaceService.instance,
        WeatherService.instance,
      ]),
      builder: (context, _) {
        if (!AuthSpaceService.instance.hasPartner) {
          return const SizedBox.shrink();
        }
        // 严格只读取搭档同步过来的当地天气，绝不用本机天气冒充
        final snap = WeatherService.instance.partnerWeather;
        if (snap == null) return const SizedBox.shrink();

        final (icon, hint, msg, color) = _buildCareMeta(snap, isDark);

        return Container(
          margin: const EdgeInsets.fromLTRB(16, 10, 16, 2),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: color.withValues(alpha: isDark ? 0.14 : 0.08),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: color.withValues(alpha: isDark ? 0.34 : 0.24),
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.2,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: (_sending || _sent) ? null : () => _sendCareNudge(msg),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: _sent
                      ? Colors.grey.withValues(alpha: 0.18)
                      : color.withValues(alpha: 0.18),
                  foregroundColor: _sent ? Colors.grey : color,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                child: Text(
                  _sent ? "已提醒" : (_sending ? "发送中" : "轻敲提醒"),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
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
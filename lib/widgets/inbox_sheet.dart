import 'package:flutter/material.dart';
import '../core/space_relation_theme.dart';
import '../services/auth_space_service.dart';
import '../services/inbox_service.dart';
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
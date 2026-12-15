import 'package:flutter/material.dart';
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

  IconData _iconForType(InboxType t) {
    switch (t) {
      case InboxType.rename:
        return Icons.badge_outlined;
      case InboxType.todo:
        return Icons.check_circle_outline_rounded;
      case InboxType.schedule:
        return Icons.event_available_rounded;
      case InboxType.nudge:
        return Icons.favorite_rounded;
      case InboxType.system:
        return Icons.notifications_outlined;
    }
  }

  Color _colorForType(InboxType t) {
    switch (t) {
      case InboxType.rename:
        return const Color(0xFF0284C7);
      case InboxType.todo:
        return const Color(0xFF10B981);
      case InboxType.schedule:
        return const Color(0xFF8B5CF6);
      case InboxType.nudge:
        return const Color(0xFFF43F5E);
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
              listenable: inbox,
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
                    final color = _colorForType(item.type);

                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: isDark ? 0.10 : 0.06),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: color.withValues(alpha: 0.22),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 16,
                            backgroundColor: color.withValues(alpha: 0.16),
                            child: Icon(_iconForType(item.type),
                                size: 17, color: color),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.title,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    ),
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
                                if (item.type == InboxType.rename &&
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
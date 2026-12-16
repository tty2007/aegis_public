import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_settings.dart';
import 'golden_toast.dart';

Future<void> showTipsConfigSheet(BuildContext context, AppSettings settings) {
  HapticFeedback.selectionClick();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _TipsConfigSheet(settings: settings),
  );
}

class _TipsConfigSheet extends StatefulWidget {
  final AppSettings settings;
  const _TipsConfigSheet({required this.settings});

  @override
  State<_TipsConfigSheet> createState() => _TipsConfigSheetState();
}

class _TipsConfigSheetState extends State<_TipsConfigSheet> {
  late final TextEditingController _titleCtrl;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.settings.milestoneTitle);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickMilestoneDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: widget.settings.milestoneDate ?? now,
      firstDate: DateTime(1990, 1, 1),
      lastDate: DateTime(now.year + 20, 12, 31),
    );
    if (picked == null) return;
    await widget.settings.setMilestoneInfo(date: picked);
  }

  Future<void> _insertAutoDaysToken(
      BuildContext dialogCtx,
      TextEditingController ctrl,
      ) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: dialogCtx,
      initialDate: now,
      firstDate: DateTime(1990, 1, 1),
      lastDate: now,
      helpText: "选择起始日期",
    );
    if (picked == null) return;

    final y = picked.year.toString().padLeft(4, '0');
    final m = picked.month.toString().padLeft(2, '0');
    final d = picked.day.toString().padLeft(2, '0');
    final token = "[$y-$m-${d}至今天数]";

    final cur = ctrl.text;
    final sel = ctrl.selection;
    if (sel.isValid && sel.start >= 0) {
      final next = cur.replaceRange(sel.start, sel.end, token);
      ctrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: sel.start + token.length),
      );
    } else {
      ctrl.text = "$cur$token";
    }
  }

  Future<void> _showTipEditorDialog({int? editIndex}) async {
    final isEdit = editIndex != null;
    final ctrl = TextEditingController(
      text: isEdit ? widget.settings.customTips[editIndex] : "",
    );

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isEdit ? "编辑自定义语录" : "新增自定义语录"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              maxLines: 3,
              minLines: 2,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: "写下想展示在顶部看板或发给搭档的句子~",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            ActionChip(
              avatar: const Icon(Icons.calendar_today_rounded, size: 15),
              label: const Text(
                "插入自动天数",
                style: TextStyle(fontSize: 12),
              ),
              visualDensity: VisualDensity.compact,
              onPressed: () => _insertAutoDaysToken(ctx, ctrl),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("取消"),
          ),
          FilledButton(
            onPressed: () {
              if (ctrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text("保存"),
          ),
        ],
      ),
    );

    final text = ctrl.text.trim();
    Future.delayed(const Duration(milliseconds: 300), ctrl.dispose);
    if (saved != true || text.isEmpty) return;

    if (isEdit) {
      await widget.settings.updateCustomTip(editIndex, text);
    } else {
      await widget.settings.addCustomTip(text);
    }
    if (mounted) {
      showGoldenToast(
        context,
        isEdit ? "语录已更新" : "已添加到轮播池",
        AppSettings.resolveTipText(text),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final cardBg = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFFF1F5F9);
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        final s = widget.settings;
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.86,
          ),
          padding: EdgeInsets.only(bottom: bottomInset),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                child: Row(
                  children: [
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        "贴士与纪念日设置",
                        style: TextStyle(
                            fontSize: 16.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  children: [
                    // 1. 纪念日 / 重要日子开关与设置
                    Material(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                "展示重要日子",
                                style: TextStyle(
                                    fontSize: 14.5, fontWeight: FontWeight.w600),
                              ),
                              subtitle: const Text(
                                "开启后可自动计算累计天数并加入轮播",
                                style: TextStyle(fontSize: 12),
                              ),
                              value: s.enableMilestone,
                              onChanged: (v) async {
                                await s.setEnableMilestone(v);
                                if (v &&
                                    s.milestoneDate == null &&
                                    context.mounted) {
                                  await _pickMilestoneDate();
                                }
                              },
                            ),
                            if (s.enableMilestone) ...[
                              const Divider(height: 16),
                              Row(
                                children: [
                                  const Text("起始日期",
                                      style: TextStyle(fontSize: 13.5)),
                                  const Spacer(),
                                  FilledButton.tonalIcon(
                                    onPressed: _pickMilestoneDate,
                                    icon: const Icon(
                                        Icons.calendar_today_rounded,
                                        size: 15),
                                    label: Text(
                                      s.milestoneDate == null
                                          ? "点击选择日期"
                                          : "${s.formattedMilestoneDate}（第 ${s.milestoneDays} 天）",
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _titleCtrl,
                                decoration: const InputDecoration(
                                  labelText: "日子名称",
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                                onChanged: (v) => s.setMilestoneInfo(title: v),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 2. 用户自定义语录管理
                    Material(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    "我的自定义语录",
                                    style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () => _showTipEditorDialog(),
                                  icon: Icon(Icons.add_rounded,
                                      size: 18, color: accent),
                                  label: Text("新增一条",
                                      style: TextStyle(color: accent)),
                                ),
                              ],
                            ),
                            if (s.customTips.isEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 8),
                                child: Text(
                                  "暂无自定义语录，点击右上角「新增一条」吧~",
                                  style: TextStyle(
                                      fontSize: 12.5, color: Colors.grey),
                                ),
                              )
                            else
                              ...List.generate(s.customTips.length, (i) {
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: Text(
                                    AppSettings.resolveTipText(s.customTips[i]),
                                    style: const TextStyle(fontSize: 13.5),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.edit_outlined,
                                            size: 18),
                                        onPressed: () =>
                                            _showTipEditorDialog(editIndex: i),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline,
                                            size: 18, color: Colors.redAccent),
                                        onPressed: () => s.removeCustomTip(i),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
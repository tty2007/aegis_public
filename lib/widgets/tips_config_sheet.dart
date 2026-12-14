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
  late final TextEditingController _badgeCtrl;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.settings.milestoneTitle);
    _badgeCtrl = TextEditingController(text: widget.settings.badgeTitle);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _badgeCtrl.dispose();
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
                hintText: "例如：从 {date} 到现在，已经一起走过 {days} 天啦~",
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              "点击插入动态变量：",
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _varChip(ctrl, "{days}", "累计天数"),
                _varChip(ctrl, "{date}", "起始日期"),
                _varChip(ctrl, "{title}", "日子名称"),
              ],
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
      showGoldenToast(context, isEdit ? "语录已更新" : "已添加到轮播池", text);
    }
  }

  Widget _varChip(TextEditingController ctrl, String token, String label) {
    return ActionChip(
      label: Text("$label $token", style: const TextStyle(fontSize: 11.5)),
      visualDensity: VisualDensity.compact,
      onPressed: () {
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
      },
    );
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
                    const Icon(Icons.auto_awesome, color: Color(0xFFFBBF24), size: 20),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        "首页看板与纪念日设置",
                        style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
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
                    // 1. 顶部 Tips 展示开关
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text("显示首页顶部 Tips 轮播", style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                        subtitle: const Text("关闭后首页顶部将更加简洁", style: TextStyle(fontSize: 12)),
                        value: s.showTipsBanner,
                        onChanged: s.setShowTipsBanner,
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 2. 纪念日 / 重要日子开关与设置
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            title: const Text("展示纪念日 / 重要日子", style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                            subtitle: const Text("开启后可自动计算累计天数并加入轮播", style: TextStyle(fontSize: 12)),
                            value: s.enableMilestone,
                            onChanged: (v) async {
                              await s.setEnableMilestone(v);
                              if (v && s.milestoneDate == null && context.mounted) {
                                await _pickMilestoneDate();
                              }
                            },
                          ),
                          if (s.enableMilestone) ...[
                            const Divider(height: 16),
                            Row(
                              children: [
                                const Text("起始日期", style: TextStyle(fontSize: 13.5)),
                                const Spacer(),
                                FilledButton.tonalIcon(
                                  onPressed: _pickMilestoneDate,
                                  icon: const Icon(Icons.calendar_today_rounded, size: 15),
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
                                labelText: "日子名称（如：相伴纪念日 / 考研打卡）",
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (v) => s.setMilestoneInfo(title: v),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _badgeCtrl,
                              decoration: const InputDecoration(
                                labelText: "专属称号（如：同行伙伴 / 考研搭子）",
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (v) => s.setMilestoneInfo(badge: v),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 3. 预设 Tips 内容池勾选
                    if (s.showTipsBanner) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              "预设语录内容包",
                              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 4),
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text("专注与健康关怀提醒"),
                              subtitle: const Text("喝水休息、完成待办鼓励等通用提示"),
                              value: s.enabledTipCategories.contains('encouragement'),
                              onChanged: (v) => s.toggleTipCategory('encouragement', v ?? false),
                            ),
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text("双人搭档互动语录"),
                              subtitle: const Text("适合情侣、室友或学习搭子的暖心提示"),
                              value: s.enabledTipCategories.contains('partner'),
                              onChanged: (v) => s.toggleTipCategory('partner', v ?? false),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 4. 用户自定义语录管理
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    "我的自定义语录",
                                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () => _showTipEditorDialog(),
                                  icon: Icon(Icons.add_rounded, size: 18, color: accent),
                                  label: Text("新增一条", style: TextStyle(color: accent)),
                                ),
                              ],
                            ),
                            if (s.customTips.isEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 8),
                                child: Text(
                                  "暂无自定义语录，点击右上角「新增一条」吧~",
                                  style: TextStyle(fontSize: 12.5, color: Colors.grey),
                                ),
                              )
                            else
                              ...List.generate(s.customTips.length, (i) {
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: Text(
                                    s.customTips[i],
                                    style: const TextStyle(fontSize: 13.5),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.edit_outlined, size: 18),
                                        onPressed: () => _showTipEditorDialog(editIndex: i),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                                        onPressed: () => s.removeCustomTip(i),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                          ],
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
  }
}
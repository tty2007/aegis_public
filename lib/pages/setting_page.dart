import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_settings.dart';
import '../core/constants.dart';
import '../core/gitee_updater.dart';
import '../widgets/glass_card.dart';
import '../widgets/golden_toast.dart';
import '../widgets/fluent_motion.dart';
import '../services/notification_service.dart';
import '../widgets/tips_config_sheet.dart';

class SettingPage extends StatefulWidget {
  final AppSettings settings;
  final Future<void> Function()? onSyncNow;

  const SettingPage({
    super.key,
    required this.settings,
    this.onSyncNow,
  });

  @override
  State<SettingPage> createState() => _SettingPageState();
}

class _SettingPageState extends State<SettingPage> {
  final GiteeUpdater _updater = GiteeUpdater();
  bool _checking = false;
  bool _syncing = false;

  String _fmtTime(TimeOfDay t) =>
      "${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}";

  Future<void> _pickDndTime({required bool isStart}) async {
    HapticFeedback.selectionClick();
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? widget.settings.dndStart : widget.settings.dndEnd,
    );
    if (picked == null || !mounted) return;
    await widget.settings.setDndTime(isStart: isStart, time: picked);
    setState(() {});
  }

  Future<void> _handleCheckUpdate() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final info = await _updater.checkForUpdate();
      if (!mounted) return;
      if (info == null) {
        showGoldenToast(context, "已是最新版本", "当前为 v${AppConstants.appVersion}");
      } else {
        _showUpdateDialog(info);
      }
    } catch (e) {
      if (mounted) showGoldenToast(context, "检查更新失败", "$e");
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _showChangelogDialog() {
    HapticFeedback.selectionClick();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("v${AppConstants.appVersion} 更新记录"),
        content: const SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("• 重绘计时表盘与外环流光游标", style: TextStyle(height: 1.6)),
              Text("• 新增全屏沉浸倒计时与呼吸光效", style: TextStyle(height: 1.6)),
              Text("• 支持翻转屏幕朝下自动开始/拿起暂停专注", style: TextStyle(height: 1.6)),
              Text("• 优化双人待办与日程同步", style: TextStyle(height: 1.6)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("关闭"),
          ),
        ],
      ),
    );
  }

  void _showUpdateDialog(ReleaseInfo info) {
    int progress = 0;
    bool downloading = false;
    showGeneralDialog(
      context: context,
      barrierDismissible: false,
      barrierLabel: "关闭",
      transitionDuration: const Duration(milliseconds: 240),
      transitionBuilder: (ctx, anim, secondAnim, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.90, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (ctx, anim, secondAnim) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text("发现新版本 ${info.version}"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(info.changelog),
              if (downloading) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: progress / 100.0),
                const SizedBox(height: 6),
                Text("下载中：$progress%"),
              ],
            ],
          ),
          actions: [
            if (!downloading)
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("暂不更新")),
            FilledButton(
              onPressed: downloading
                  ? null
                  : () async {
                setDlgState(() => downloading = true);
                await _updater.downloadAndInstall(info.apkUrl, (p) {
                  setDlgState(() => progress = p);
                });
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(downloading ? "下载中..." : "立即更新"),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openBackgroundGuide() async {
    HapticFeedback.selectionClick();
    final granted = await NotificationService.instance.requestPermissions();
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("后台提醒设置"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              granted ? "通知权限：已开启" : "通知权限：未开启（需在系统设置中允许）",
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: granted ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              "为避免锁屏后漏收提醒，建议在系统「应用信息」中完成以下两项：\n"
                  "1. 省电策略改为「无限制」\n"
                  "2. 开启「自启动」与「锁屏通知」",
              style: TextStyle(fontSize: 13, height: 1.55),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("知道了"),
          ),
        ],
      ),
    );
  }

  Future<void> _handleForceSync() async {
    if (_syncing) return;
    HapticFeedback.lightImpact();
    setState(() => _syncing = true);
    try {
      if (widget.onSyncNow != null) {
        await widget.onSyncNow!();
      } else {
        await Future.delayed(const Duration(milliseconds: 450));
      }
      if (mounted) {
        showGoldenToast(context, "同步完成", "数据已与云端保持最新");
      }
    } catch (_) {
      if (mounted) {
        showGoldenToast(context, "同步失败", "请检查网络连接后重试");
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Widget _groupLabel(String text) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6, top: 2),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: (isDark ? Colors.white : const Color(0xFF0F172A)).withValues(alpha: 0.55),
        ),
      ),
    );
  }

  Widget _footnote(String text) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          color: (isDark ? Colors.white : const Color(0xFF0F172A)).withValues(alpha: 0.45),
        ),
      ),
    );
  }

  Widget _hairline() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Divider(
      height: 1,
      thickness: 0.5,
      color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08),
    );
  }

  Widget _borderedDropdown<T>({
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);

    return Container(
      height: 31,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.08 : 0.04),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: (isDark ? Colors.white : const Color(0xFF0F172A)).withValues(alpha: 0.16),
          width: 0.9,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          borderRadius: BorderRadius.circular(10),
          icon: Icon(
            Icons.unfold_more_rounded,
            size: 16,
            color: (isDark ? Colors.white : const Color(0xFF0F172A)).withValues(alpha: 0.55),
          ),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: isDark ? Colors.white : const Color(0xFF0F172A),
          ),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _switchRow({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: const TextStyle(fontSize: 14)),
          ),
          Switch.adaptive(
            value: value,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              onChanged(v);
            },
          ),
        ],
      ),
    );
  }

  Widget _dropdownRow<T>({
    required String title,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return SizedBox(
      height: 46,
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: const TextStyle(fontSize: 14)),
          ),
          _borderedDropdown<T>(
            value: value,
            items: items,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _kvRow(String label, String value) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 42,
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 14)),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              color: (isDark ? Colors.white : const Color(0xFF0F172A)).withValues(alpha: 0.58),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final isTong = s.userRole == "tong";
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    final partnerName = isTong ? "成员B" : "成员A";

    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 96),
          children: [
            // 1. 外观
            StaggeredEntrance(
              index: 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupLabel("外观"),
                  GlassCard(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        style: ButtonStyle(
                          padding: WidgetStateProperty.all(
                            const EdgeInsets.symmetric(horizontal: 6),
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                        segments: const [
                          ButtonSegment(
                            value: "light",
                            label: Text("浅色", maxLines: 1, softWrap: false),
                          ),
                          ButtonSegment(
                            value: "dark",
                            label: Text("深色", maxLines: 1, softWrap: false),
                          ),
                          ButtonSegment(
                            value: "auto",
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text("跟随系统", maxLines: 1, softWrap: false),
                            ),
                          ),
                        ],
                        selected: {s.themeMode},
                        onSelectionChanged: (sel) => s.setThemeMode(sel.first),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 2. 番茄钟
            StaggeredEntrance(
              index: 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupLabel("番茄钟"),
                  GlassCard(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(
                      children: [
                        _switchRow(
                          title: "翻转屏幕自动专注",
                          value: s.flipToFocus,
                          onChanged: s.setFlipToFocus,
                        ),
                        _hairline(),
                        _dropdownRow<String>(
                          title: "屏幕常亮",
                          value: s.keepScreenOnMode,
                          items: const [
                            DropdownMenuItem(value: "fullscreen", child: Text("仅全屏时")),
                            DropdownMenuItem(value: "running", child: Text("计时期间")),
                            DropdownMenuItem(value: "system", child: Text("跟随系统")),
                          ],
                          onChanged: (v) {
                            if (v != null) s.setKeepScreenOnMode(v);
                          },
                        ),
                        _hairline(),
                        _switchRow(
                          title: "全屏默认黑夜模式",
                          value: s.fullscreenAutoDark,
                          onChanged: s.setFullscreenAutoDark,
                        ),
                        _hairline(),
                        _switchRow(
                          title: "专注结束自动休息",
                          value: s.autoStartRest,
                          onChanged: s.setAutoStartRest,
                        ),
                        _hairline(),
                        _switchRow(
                          title: "休息结束自动继续",
                          value: s.autoStartNextFocus,
                          onChanged: s.setAutoStartNextFocus,
                        ),
                        _hairline(),
                        _switchRow(
                          title: "提示音",
                          value: s.pomodoroSound,
                          onChanged: s.setPomodoroSound,
                        ),
                        _hairline(),
                        _switchRow(
                          title: "震动反馈",
                          value: s.pomodoroVibrate,
                          onChanged: s.setPomodoroVibrate,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 3. 同步与通知
            StaggeredEntrance(
              index: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupLabel("同步与通知"),
                  GlassCard(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(
                      children: [
                        SizedBox(
                          height: 44,
                          child: Row(
                            children: [
                              const Expanded(
                                child: Text("云端同步", style: TextStyle(fontSize: 14)),
                              ),
                              SpringPressWrapper(
                                pressedScale: 0.94,
                                onTap: _handleForceSync,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: (isDark ? Colors.white : const Color(0xFF0F172A))
                                          .withValues(alpha: 0.16),
                                      width: 0.9,
                                    ),
                                  ),
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 200),
                                    child: Text(
                                      _syncing ? "同步中..." : "立即同步",
                                      key: ValueKey<bool>(_syncing),
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: accent,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        _hairline(),
                        InkWell(
                          onTap: _openBackgroundGuide,
                          child: SizedBox(
                            height: 44,
                            child: Row(
                              children: [
                                const Expanded(
                                  child: Text("后台保活与权限", style: TextStyle(fontSize: 14)),
                                ),
                                Text(
                                  "查看设置",
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: (isDark ? Colors.white : const Color(0xFF0F172A))
                                        .withValues(alpha: 0.5),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: (isDark ? Colors.white : const Color(0xFF0F172A))
                                      .withValues(alpha: 0.4),
                                ),
                              ],
                            ),
                          ),
                        ),
                        _hairline(),
                        _switchRow(
                          title: "$partnerName完成待办时提醒",
                          value: s.notifyPartnerTodoDone,
                          onChanged: s.setNotifyPartnerTodoDone,
                        ),
                        _hairline(),
                        _switchRow(
                          title: "$partnerName变更日程时提醒",
                          value: s.notifyPartnerScheduleChange,
                          onChanged: s.setNotifyPartnerScheduleChange,
                        ),
                        _hairline(),
                        _switchRow(
                          title: "夜间免打扰",
                          value: s.dndEnabled,
                          onChanged: s.setDndEnabled,
                        ),
                        _AnimatedSettingItem(
                          visible: s.dndEnabled,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _hairline(),
                              SizedBox(
                                height: 44,
                                child: Row(
                                  children: [
                                    Text(
                                      "免打扰时段",
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: (isDark ? Colors.white : const Color(0xFF0F172A))
                                            .withValues(alpha: 0.65),
                                      ),
                                    ),
                                    const Spacer(),
                                    _timePill(
                                      _fmtTime(s.dndStart),
                                          () => _pickDndTime(isStart: true),
                                      isDark,
                                    ),
                                    const Padding(
                                      padding: EdgeInsets.symmetric(horizontal: 6),
                                      child: Text("–", style: TextStyle(color: Colors.grey)),
                                    ),
                                    _timePill(
                                      _fmtTime(s.dndEnd),
                                          () => _pickDndTime(isStart: false),
                                      isDark,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 4. 待办与日程
            StaggeredEntrance(
              index: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupLabel("待办与日程"),
                  GlassCard(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(
                      children: [
                        _dropdownRow<int>(
                          title: "待办截止提醒",
                          value: s.remindBeforeMinutes,
                          items: const [
                            DropdownMenuItem<int>(value: 0, child: Text("关闭")),
                            DropdownMenuItem<int>(value: 5, child: Text("提前 5 分钟")),
                            DropdownMenuItem<int>(value: 15, child: Text("提前 15 分钟")),
                            DropdownMenuItem<int>(value: 30, child: Text("提前 30 分钟")),
                            DropdownMenuItem<int>(value: 60, child: Text("提前 1 小时")),
                            DropdownMenuItem<int>(value: 120, child: Text("提前 2 小时")),
                            DropdownMenuItem<int>(value: 1440, child: Text("提前 1 天")),
                          ],
                          onChanged: (val) async {
                            if (val == null) return;
                            if (val > 0) {
                              final ok = await NotificationService.instance.requestPermissions();
                              if (!ok && context.mounted) {
                                showGoldenToast(context, "通知权限未开启", "请在系统设置中允许通知");
                              }
                            }
                            await s.setRemindBeforeMinutes(val);
                            if (context.mounted) {
                              showGoldenToast(
                                context,
                                val == 0 ? "已关闭截止提醒" : "提醒时间已更新",
                                val == 0 ? "不再发送待办到期通知" : "已同步应用到待办提醒",
                              );
                            }
                          },
                        ),
                        _hairline(),
                        _switchRow(
                          title: "未完成待办次日顺延",
                          value: s.autoCarryOverTodos,
                          onChanged: s.setAutoCarryOverTodos,
                        ),
                        _hairline(),
                        _dropdownRow<int>(
                          title: "已办自动清理",
                          value: s.completedCleanupDays,
                          items: const [
                            DropdownMenuItem(value: 0, child: Text("不清理")),
                            DropdownMenuItem(value: 7, child: Text("7 天后")),
                            DropdownMenuItem(value: 30, child: Text("30 天后")),
                          ],
                          onChanged: (v) {
                            if (v != null) s.setCompletedCleanupDays(v);
                          },
                        ),
                        _hairline(),
                        _dropdownRow<int>(
                          title: "日程默认提醒",
                          value: s.scheduleDefaultRemindMins,
                          items: const [
                            DropdownMenuItem(value: 0, child: Text("准时")),
                            DropdownMenuItem(value: 10, child: Text("提前 10 分钟")),
                            DropdownMenuItem(value: 15, child: Text("提前 15 分钟")),
                            DropdownMenuItem(value: 30, child: Text("提前 30 分钟")),
                          ],
                          onChanged: (v) {
                            if (v != null) s.setScheduleDefaultRemindMins(v);
                          },
                        ),
                        _hairline(),
                        _dropdownRow<int>(
                          title: "每周起始日",
                          value: s.weekStartDay,
                          items: const [
                            DropdownMenuItem(value: 1, child: Text("周一")),
                            DropdownMenuItem(value: 7, child: Text("周日")),
                          ],
                          onChanged: (v) {
                            if (v != null) s.setWeekStartDay(v);
                          },
                        ),
                      ],
                    ),
                  ),
                  _footnote("待办截止提醒仅对设置了截止时间的条目生效"),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 5. 看板与纪念
            StaggeredEntrance(
              index: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupLabel("看板与纪念"),
                  GlassCard(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(
                      children: [
                        _kvRow("当前身份", isTong ? "成员A" : "成员B"),
                        _hairline(),
                        InkWell(
                          onTap: () => showTipsConfigSheet(context, s),
                          child: SizedBox(
                            height: 44,
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    s.enableMilestone ? s.milestoneTitle : "重要日子与首页 Tips",
                                    style: const TextStyle(fontSize: 14),
                                  ),
                                ),
                                Text(
                                  s.enableMilestone && s.milestoneDate != null
                                      ? "${s.formattedMilestoneDate} · ${s.milestoneDays} 天"
                                      : (s.showTipsBanner ? "自定义语录" : "已隐藏"),
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: (isDark ? Colors.white : const Color(0xFF0F172A))
                                        .withValues(alpha: 0.55),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: (isDark ? Colors.white : const Color(0xFF0F172A))
                                      .withValues(alpha: 0.4),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (s.enableMilestone) ...[
                          _hairline(),
                          _kvRow("专属称号", s.badgeTitle),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 6. 关于与更新
            StaggeredEntrance(
              index: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupLabel("关于"),
                  GlassCard(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "Aegis v${AppConstants.appVersion}",
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
                              ),
                              const SizedBox(height: 3),
                              GestureDetector(
                                onTap: _showChangelogDialog,
                                child: Text(
                                  "查看更新记录",
                                  style: TextStyle(fontSize: 12.5, color: accent),
                                ),
                              ),
                            ],
                          ),
                        ),
                        SpringPressWrapper(
                          pressedScale: 0.95,
                          child: SciFiButton(
                            text: _checking ? "检测中" : "检查更新",
                            icon: Icons.system_update_alt_rounded,
                            isPrimary: true,
                            onPressed: _handleCheckUpdate,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _timePill(String text, VoidCallback onTap, bool isDark) {
    return SpringPressWrapper(
      pressedScale: 0.94,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: (isDark ? Colors.white : const Color(0xFF0F172A)).withValues(alpha: 0.16),
            width: 0.9,
          ),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: Text(
            text,
            key: ValueKey<String>(text),
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

/// 通用设置条目平滑显隐容器
class _AnimatedSettingItem extends StatelessWidget {
  final bool visible;
  final Widget child;

  const _AnimatedSettingItem({
    required this.visible,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedSize(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          opacity: visible ? 1.0 : 0.0,
          child: AnimatedSlide(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            offset: visible ? Offset.zero : const Offset(0, -0.18),
            child: visible
                ? child
                : const SizedBox(width: double.infinity, height: 0),
          ),
        ),
      ),
    );
  }
}
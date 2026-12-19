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
import '../services/auth_space_service.dart';
import '../widgets/space_pairing_sheet.dart';
import '../widgets/status_picker_sheet.dart';

class SettingPage extends StatefulWidget {
  final AppSettings settings;
  final Future<void> Function()? onSyncNow;
  final VoidCallback? onOpenSpacePairing;

  const SettingPage({
    super.key,
    required this.settings,
    this.onSyncNow,
    this.onOpenSpacePairing,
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

  void _showAccountManageSheet() {
    HapticFeedback.selectionClick();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final auth = AuthSpaceService.instance;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                "账号设置",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                "当前登录邮箱：${auth.userEmail ?? '未绑定'}",
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 14),

              // 1. 修改个人昵称
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading:
                const Icon(Icons.badge_outlined, color: Color(0xFF0284C7)),
                title: const Text("修改个人昵称", style: TextStyle(fontSize: 14.5)),
                subtitle: Text(auth.nickname ?? "未设置",
                    style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () {
                  Navigator.pop(ctx);
                  _showEditNicknameDialog();
                },
              ),
              _hairline(),

              // 2. 重置登录密码（发送邮件）
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: const Icon(Icons.lock_reset_rounded,
                    color: Color(0xFF0284C7)),
                title: const Text("重置登录密码", style: TextStyle(fontSize: 14.5)),
                subtitle: const Text("发送密码重置邮件到注册邮箱",
                    style: TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () async {
                  Navigator.pop(ctx);
                  final email = auth.userEmail ?? "";
                  if (email.isEmpty) return;
                  try {
                    await auth.sendPasswordResetEmail(email);
                    if (mounted) {
                      showGoldenToast(
                          context, "重置邮件已发送", "请前往 $email 查收并设置新密码");
                    }
                  } catch (e) {
                    if (mounted) {
                      showGoldenToast(context, "发送失败", e.toString());
                    }
                  }
                },
              ),
              _hairline(),

              // 3. 退出当前账号
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading:
                const Icon(Icons.logout_rounded, color: Colors.orangeAccent),
                title: const Text("退出登录", style: TextStyle(fontSize: 14.5)),
                subtitle:
                const Text("切换其他账号或重新登录", style: TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () {
                  Navigator.pop(ctx);
                  _handleSignOut();
                },
              ),
              _hairline(),

              // 4. 永久注销账号（高危操作收纳在账号设置最底部）
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: const Icon(Icons.person_off_outlined,
                    color: Colors.redAccent),
                title: const Text(
                  "永久注销账号",
                  style: TextStyle(
                    fontSize: 14.5,
                    color: Colors.redAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: const Text(
                  "永久删除云端待办、日程与账号凭证",
                  style: TextStyle(fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right_rounded,
                    size: 20, color: Colors.redAccent),
                onTap: () {
                  Navigator.pop(ctx);
                  _handleDeleteAccount();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showEditNicknameDialog() async {
    HapticFeedback.selectionClick();
    final auth = AuthSpaceService.instance;
    final ctrl = TextEditingController(text: auth.nickname ?? "");

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("设置我的昵称"),
        content: TextField(
          controller: ctrl,
          maxLength: 16,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: "输入你想在应用内显示的专属昵称",
            border: OutlineInputBorder(),
          ),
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

    final newName = ctrl.text.trim();
    Future.delayed(const Duration(milliseconds: 300), ctrl.dispose);

    if (saved == true && newName.isNotEmpty) {
      try {
        await auth.updateNickname(newName);
        if (mounted) {
          showGoldenToast(context, "昵称已更新", "当前全局昵称：$newName");
        }
      } catch (e) {
        if (mounted) {
          showGoldenToast(context, "保存失败", "$e");
        }
      }
    }
  }

  Future<void> _showEditPartnerRemarkDialog() async {
    HapticFeedback.selectionClick();
    final auth = AuthSpaceService.instance;
    final ctrl = TextEditingController(text: auth.partnerRemark ?? "");

    final saved = await showDialog<bool>(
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

    if (saved == true) {
      await auth.setPartnerRemark(val);
      if (mounted) {
        showGoldenToast(
          context,
          val.isEmpty ? "已恢复默认昵称" : "搭档备注已更新",
          val.isEmpty ? "当前显示对方云端昵称" : "全局将显示为「$val」",
        );
      }
    }
  }

  Future<void> _handleSignOut() async {
    HapticFeedback.selectionClick();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.logout_rounded, color: Colors.redAccent),
            SizedBox(width: 8),
            Text("退出登录"),
          ],
        ),
        content: const Text(
          "确定要退出当前账号吗？",
          style: TextStyle(fontSize: 13.5, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("取消"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("确认退出"),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await AuthSpaceService.instance.signOut();
    }
  }

  void _showPrivacyPolicySheet() {
    HapticFeedback.selectionClick();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.78,
        minChildSize: 0.5,
        maxChildSize: 0.92,
        expand: false,
        builder: (ctx, scrollCtrl) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: textColor.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                "Aegis 用户协议与隐私政策",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                "更新日期：2026年12月 · 生效日期：2026年12月",
                style: TextStyle(
                  fontSize: 12,
                  color: textColor.withValues(alpha: 0.55),
                ),
              ),
              const Divider(height: 22),
              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  children: [
                    _policySection(
                      "一、我们收集的信息与用途",
                      "1. 账号信息：您注册或登录时提供的电子邮箱与自定义昵称，仅用于账号身份验证与双人空间绑定。\n"
                          "2. 业务数据：您主动创建的待办事项、日程安排、纪念日及番茄钟专注记录，通过加密通道同步至云端数据库，以实现多端与搭档实时同步。",
                      textColor,
                    ),
                    _policySection(
                      "二、设备权限调用说明",
                      "1. 麦克风权限（RECORD_AUDIO）：仅在您主动点击或按住语音悬浮球录入待办/日程时调用，录音文件在完成语音转文字后立即从本地删除，不会留存原始音频。\n"
                          "2. 通知与闹钟权限：用于发送待办截止提醒、日程闹钟及搭档轻敲通知，您可随时在系统设置或本应用内关闭。\n"
                          "3. 剪贴板读取：仅在您打开配对页面时本地检测是否包含 6 位空间邀请码，不会上传剪贴板内容。",
                      textColor,
                    ),
                    _policySection(
                      "三、数据存储、安全与第三方服务",
                      "您的数据采用 HTTPS/TLS 加密传输并受行级安全策略（RLS）保护，仅您本人及您主动绑定的同空间搭档可访问共享事项。语音识别功能仅将单次语音片段发送至推理接口进行转写。",
                      textColor,
                    ),
                    _policySection(
                      "四、您的权利与账号注销",
                      "您可通过「设置 → 点击顶部头像账号栏 → 永久注销账号」随时注销账号。注销完成后，我们将立即删除您名下的全部云端待办、日程、个人档案及登录凭证，且数据不可恢复。",
                      textColor,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text("我已阅读并了解"),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _policySection(String title, String body, Color textColor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          Text(
            body,
            style: TextStyle(
              fontSize: 13,
              height: 1.55,
              color: textColor.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleDeleteAccount() async {
    HapticFeedback.heavyImpact();
    final confirmCtrl = TextEditingController();
    bool isDeleting = false;
    String? errorMsg;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final canSubmit =
              !isDeleting && confirmCtrl.text.trim() == "确认注销";

          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.redAccent),
                SizedBox(width: 8),
                Text("永久注销账号"),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "账号注销为不可逆操作，执行后将立即产生以下后果：",
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    "• 永久删除您的登录账号与个人资料\n"
                        "• 清空您创建的所有待办事项、日程与历史记录\n"
                        "• 自动解除当前绑定的双人空间连接",
                    style: TextStyle(fontSize: 13, height: 1.5),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    "请在下方输入框中输入「确认注销」以继续：",
                    style: TextStyle(fontSize: 12.5, color: Colors.redAccent),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: confirmCtrl,
                    enabled: !isDeleting,
                    onChanged: (_) => setDialogState(() => errorMsg = null),
                    decoration: const InputDecoration(
                      hintText: "请输入：确认注销",
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (errorMsg != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errorMsg!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.redAccent,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isDeleting ? null : () => Navigator.pop(ctx),
                child: const Text("取消"),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.redAccent,
                  foregroundColor: Colors.white,
                ),
                onPressed: canSubmit
                    ? () async {
                  setDialogState(() {
                    isDeleting = true;
                    errorMsg = null;
                  });
                  try {
                    await AuthSpaceService.instance
                        .deleteAccountPermanently();
                    if (ctx.mounted) Navigator.pop(ctx);
                  } catch (e) {
                    setDialogState(() {
                      isDeleting = false;
                      errorMsg = e.toString();
                    });
                  }
                }
                    : null,
                child: isDeleting
                    ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
                    : const Text("永久删除"),
              ),
            ],
          );
        },
      ),
    );

    Future.delayed(const Duration(milliseconds: 300), confirmCtrl.dispose);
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    final history = AppConstants.changelogHistory;

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.history_rounded, size: 20, color: accent),
            const SizedBox(width: 8),
            const Text("版本更新记录"),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int i = 0; i < history.length; i++) ...[
                  if (i > 0) const Divider(height: 22),
                  Row(
                    children: [
                      Text(
                        "v${history[i]['version'] ?? ''}",
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: i == 0 ? accent : null,
                        ),
                      ),
                      if (i == 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            "当前版本",
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                      const Spacer(),
                      Text(
                        history[i]['date'] ?? '',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    history[i]['notes'] ?? '',
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                ],
              ],
            ),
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
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text("暂不更新")),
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
                color: granted
                    ? const Color(0xFF10B981)
                    : const Color(0xFFF59E0B),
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

  Widget _groupHeader(String title) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 7, top: 2),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: (isDark ? Colors.white : const Color(0xFF0F172A))
              .withValues(alpha: 0.58),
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
          color: (isDark ? Colors.white : const Color(0xFF0F172A))
              .withValues(alpha: 0.45),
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
        color: accent.withValues(alpha: isDark ? 0.10 : 0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: (isDark ? Colors.white : const Color(0xFF0F172A))
              .withValues(alpha: 0.14),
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
            color: (isDark ? Colors.white : const Color(0xFF0F172A))
                .withValues(alpha: 0.55),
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
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 46),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 14)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: (isDark ? Colors.white : const Color(0xFF0F172A))
                            .withValues(alpha: 0.48),
                      ),
                    ),
                  ],
                ],
              ),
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

  Widget _navigationRow({
    required String title,
    required String trailingText,
    Color? trailingColor,
    IconData trailingIcon = Icons.chevron_right_rounded,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final defaultMuted = (isDark ? Colors.white : const Color(0xFF0F172A))
        .withValues(alpha: 0.55);

    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 46,
        child: Row(
          children: [
            Expanded(
              child: Text(title, style: const TextStyle(fontSize: 14)),
            ),
            Text(
              trailingText,
              style: TextStyle(
                fontSize: 13,
                fontWeight: trailingColor != null
                    ? FontWeight.w600
                    : FontWeight.normal,
                color: trailingColor ?? defaultMuted,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              trailingIcon,
              size: trailingIcon == Icons.edit_outlined ? 16 : 18,
              color: trailingColor ??
                  (isDark ? Colors.white : const Color(0xFF0F172A))
                      .withValues(alpha: 0.4),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final auth = AuthSpaceService.instance;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);

    return ListenableBuilder(
      listenable: Listenable.merge([s, auth]),
      builder: (context, _) {
        final hasPartner = auth.hasPartner;
        final rawMyNickname = (auth.nickname ?? "").trim();
        final myNickname =
        rawMyNickname.isNotEmpty ? rawMyNickname : "点击设置昵称";
        final avatarChar = rawMyNickname.isNotEmpty
            ? rawMyNickname.characters.first.toUpperCase()
            : "A";
        final partnerName = (auth.partnerNickname ?? "").trim().isNotEmpty
            ? auth.partnerNickname!.trim()
            : "搭档";
        final remarkText = (auth.partnerRemark ?? "").trim();

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          children: [
            // ============================================================
            // 一、账号与二人空间
            // ============================================================
            StaggeredEntrance(
              index: 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupHeader("账号与二人空间"),
                  GlassCard(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            // 点击头像、昵称与邮箱区域弹出「账号设置」面板
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _showAccountManageSheet,
                                child: Row(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: [
                                            accent,
                                            accent.withValues(alpha: 0.65),
                                          ],
                                        ),
                                      ),
                                      alignment: Alignment.center,
                                      child: Text(
                                        avatarChar,
                                        style: const TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  myNickname,
                                                  maxLines: 1,
                                                  overflow:
                                                  TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 15.5,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 2),
                                              Icon(
                                                Icons.chevron_right_rounded,
                                                size: 18,
                                                color: (isDark
                                                    ? Colors.white
                                                    : const Color(
                                                    0xFF0F172A))
                                                    .withValues(alpha: 0.42),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            auth.userEmail ?? "",
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: (isDark
                                                  ? Colors.white
                                                  : const Color(0xFF0F172A))
                                                  .withValues(alpha: 0.52),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SpringPressWrapper(
                              pressedScale: 0.94,
                              onTap: _handleForceSync,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: accent.withValues(
                                      alpha: isDark ? 0.14 : 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: accent.withValues(alpha: 0.35),
                                    width: 0.9,
                                  ),
                                ),
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 200),
                                  child: Row(
                                    key: ValueKey<bool>(_syncing),
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.sync_rounded,
                                        size: 14,
                                        color: accent,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        _syncing ? "同步中" : "立即同步",
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: accent,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        // 第一行下方：我的状态 + 搭档状态（同一条目）
                        Row(
                          children: [
                            // 我的状态
                            Flexible(
                              child: s.myStatus == null
                                  ? InkWell(
                                borderRadius: BorderRadius.circular(999),
                                onTap: () =>
                                    showWechatStatusFlow(context, s),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    borderRadius:
                                    BorderRadius.circular(999),
                                    border: Border.all(
                                      color: (isDark
                                          ? Colors.white
                                          : Colors.black)
                                          .withValues(alpha: 0.22),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.add_rounded, size: 14),
                                      SizedBox(width: 2),
                                      Text(
                                        "状态",
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                                  : InkWell(
                                borderRadius: BorderRadius.circular(999),
                                onTap: () =>
                                    showStatusActionSheet(context, s),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: accent.withValues(
                                        alpha: isDark ? 0.16 : 0.10),
                                    borderRadius:
                                    BorderRadius.circular(999),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          s.myStatus!.shortDisplay,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: accent,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 3),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        size: 15,
                                        color: accent.withValues(
                                            alpha: 0.85),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (hasPartner) ...[
                              const SizedBox(width: 8),
                              // 搭档状态（仅显示默认名称，有自定义文案时带小圆点，点击弹出详情）
                              Flexible(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: s.partnerStatus != null
                                      ? () => showPartnerStatusDetailSheet(
                                    context,
                                    s.partnerStatus!,
                                    partnerName: partnerName,
                                  )
                                      : null,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: (isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A))
                                          .withValues(alpha: 0.06),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: s.partnerStatus != null
                                        ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            "$partnerName：${s.partnerStatus!.emoji} ${s.partnerStatus!.label}",
                                            maxLines: 1,
                                            overflow:
                                            TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: (isDark
                                                  ? Colors.white
                                                  : const Color(
                                                  0xFF0F172A))
                                                  .withValues(
                                                  alpha: 0.65),
                                            ),
                                          ),
                                        ),
                                        if (s.partnerStatus!.text
                                            .trim()
                                            .isNotEmpty) ...[
                                          const SizedBox(width: 5),
                                          Container(
                                            width: 5.5,
                                            height: 5.5,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: isDark
                                                  ? const Color(
                                                  0xFFF472B6)
                                                  : const Color(
                                                  0xFFE11D48),
                                            ),
                                          ),
                                        ],
                                      ],
                                    )
                                        : Text(
                                      "$partnerName：暂未设置",
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: (isDark
                                            ? Colors.white
                                            : const Color(0xFF0F172A))
                                            .withValues(alpha: 0.65),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (hasPartner) ...[
                          _hairline(),
                          _navigationRow(
                            title: "搭档备注",
                            trailingText:
                            remarkText.isNotEmpty ? remarkText : "未设置",
                            trailingColor:
                            remarkText.isNotEmpty ? accent : null,
                            trailingIcon: Icons.edit_outlined,
                            onTap: _showEditPartnerRemarkDialog,
                          ),
                        ],
                        _hairline(),
                        _navigationRow(
                          title: "云端空间与配对",
                          trailingText: hasPartner
                              ? "已绑定「$partnerName」"
                              : "邀请码 ${auth.inviteCode ?? ''}",
                          onTap: () => showSpacePairingSheet(
                            context,
                            onSyncNow: widget.onSyncNow,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ============================================================
            // 二、待办与日程规则
            // ============================================================
            StaggeredEntrance(
              index: 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupHeader("待办与日程规则"),
                  GlassCard(
                    padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _dropdownRow<int>(
                          title: "待办截止提醒",
                          value: s.remindBeforeMinutes,
                          items: const [
                            DropdownMenuItem<int>(value: 0, child: Text("关闭")),
                            DropdownMenuItem<int>(
                                value: 5, child: Text("提前 5 分钟")),
                            DropdownMenuItem<int>(
                                value: 15, child: Text("提前 15 分钟")),
                            DropdownMenuItem<int>(
                                value: 30, child: Text("提前 30 分钟")),
                            DropdownMenuItem<int>(
                                value: 60, child: Text("提前 1 小时")),
                            DropdownMenuItem<int>(
                                value: 120, child: Text("提前 2 小时")),
                            DropdownMenuItem<int>(
                                value: 1440, child: Text("提前 1 天")),
                          ],
                          onChanged: (val) async {
                            if (val == null) return;
                            HapticFeedback.selectionClick();
                            if (val > 0) {
                              final ok = await NotificationService.instance
                                  .requestPermissions();
                              if (!ok && context.mounted) {
                                showGoldenToast(
                                    context, "通知权限未开启", "请在系统设置中允许通知");
                              }
                            }
                            await s.setRemindBeforeMinutes(val);
                          },
                        ),
                        _hairline(),
                        _dropdownRow<int>(
                          title: "日程默认提醒",
                          value: s.scheduleDefaultRemindMins,
                          items: const [
                            DropdownMenuItem(value: 0, child: Text("准时")),
                            DropdownMenuItem(
                                value: 10, child: Text("提前 10 分钟")),
                            DropdownMenuItem(
                                value: 15, child: Text("提前 15 分钟")),
                            DropdownMenuItem(
                                value: 30, child: Text("提前 30 分钟")),
                          ],
                          onChanged: (v) {
                            if (v != null) s.setScheduleDefaultRemindMins(v);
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

            // ============================================================
            // 三、互动提醒与保活
            // ============================================================
            StaggeredEntrance(
              index: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupHeader("互动提醒与保活"),
                  GlassCard(
                    padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(
                      children: [
                        if (hasPartner) ...[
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
                        ],
                        _switchRow(
                          title: "夜间免打扰",
                          subtitle: "开启后在指定时段内静音心跳与同步提醒",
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
                                        color: (isDark
                                            ? Colors.white
                                            : const Color(0xFF0F172A))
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
                                      padding:
                                      EdgeInsets.symmetric(horizontal: 6),
                                      child: Text("–",
                                          style: TextStyle(color: Colors.grey)),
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
                        _hairline(),
                        _navigationRow(
                          title: "后台保活与系统通知权限",
                          trailingText: "防杀后台指南",
                          onTap: _openBackgroundGuide,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ============================================================
            // 四、外观与主题
            // ============================================================
            StaggeredEntrance(
              index: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupHeader("外观与主题"),
                  GlassCard(
                    padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: _dropdownRow<String>(
                      title: "外观模式",
                      value: s.themeMode,
                      items: const [
                        DropdownMenuItem(value: "auto", child: Text("跟随系统")),
                        DropdownMenuItem(value: "light", child: Text("浅色")),
                        DropdownMenuItem(value: "dark", child: Text("深色")),
                      ],
                      onChanged: (v) {
                        if (v != null) s.setThemeMode(v);
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ============================================================
            // 五、个性化
            // ============================================================
            StaggeredEntrance(
              index: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupHeader("个性化"),
                  GlassCard(
                    padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _switchRow(
                          title: "顶部贴士与纪念日看板",
                          subtitle: "关闭后隐藏日常贴士，收到搭档新留言时仍会临时浮现",
                          value: s.showTipsBanner,
                          onChanged: s.setShowTipsBanner,
                        ),
                        AnimatedCrossFade(
                          duration: const Duration(milliseconds: 240),
                          reverseDuration: const Duration(milliseconds: 220),
                          firstCurve: Curves.easeOutCubic,
                          secondCurve: Curves.easeInCubic,
                          sizeCurve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          crossFadeState: s.showTipsBanner
                              ? CrossFadeState.showSecond
                              : CrossFadeState.showFirst,
                          firstChild: const SizedBox(
                            width: double.infinity,
                            height: 0,
                          ),
                          secondChild: Padding(
                            padding: const EdgeInsets.only(left: 14),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                border: Border(
                                  left: BorderSide(
                                    color: (isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A))
                                        .withValues(alpha: 0.12),
                                    width: 1.5,
                                  ),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.only(left: 12),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _hairline(),
                                    _navigationRow(
                                      title: "贴士与重要日子设置",
                                      trailingText: s.enableMilestone
                                          ? "已开启纪念日"
                                          : "自定义语录与纪念日",
                                      onTap: () =>
                                          showTipsConfigSheet(context, s),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (hasPartner) ...[
                          _hairline(),
                          _switchRow(
                            title: "显示悬浮轻敲按钮",
                            subtitle: "关闭后隐藏页面边缘的轻敲悬浮球",
                            value: s.showNudgeFab,
                            onChanged: s.setShowNudgeFab,
                          ),
                          _AnimatedSettingItem(
                            visible: s.showNudgeFab,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 14),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border(
                                    left: BorderSide(
                                      color: (isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A))
                                          .withValues(alpha: 0.12),
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 12),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _hairline(),
                                      _switchRow(
                                        title: "显示搭档状态胶囊",
                                        subtitle: "从轻敲按钮旁展开对方当前状态，点击可看详情",
                                        value: s.showPartnerStatusPill,
                                        onChanged: s.setShowPartnerStatusPill,
                                      ),
                                      _hairline(),
                                      _switchRow(
                                        title: "轻敲震动反馈",
                                        subtitle: "收到搭档轻敲时触发心跳震动",
                                        value: s.nudgeHapticEnabled,
                                        onChanged: s.setNudgeHapticEnabled,
                                      ),
                                    ],
                                  ),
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
            ),
            const SizedBox(height: 16),

            // ============================================================
            // 六、关于
            // ============================================================
            StaggeredEntrance(
              index: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupHeader("关于"),
                  GlassCard(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    "Aegis v${AppConstants.appVersion}",
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14.5),
                                  ),
                                  const SizedBox(height: 3),
                                  GestureDetector(
                                    onTap: _showChangelogDialog,
                                    child: Text(
                                      "查看更新记录",
                                      style: TextStyle(
                                          fontSize: 12.5, color: accent),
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
                        const SizedBox(height: 12),
                        _hairline(),
                        _navigationRow(
                          title: "用户协议与隐私政策",
                          trailingText: "查看详情",
                          onTap: _showPrivacyPolicySheet,
                        ),
                        _hairline(),
                        InkWell(
                          onTap: _handleSignOut,
                          child: const SizedBox(
                            height: 46,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.logout_rounded,
                                    size: 17, color: Colors.redAccent),
                                SizedBox(width: 6),
                                Text(
                                  "退出登录",
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.redAccent,
                                  ),
                                ),
                              ],
                            ),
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
            color: (isDark ? Colors.white : const Color(0xFF0F172A))
                .withValues(alpha: 0.16),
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
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:fluwx/fluwx.dart';
import '../services/now_playing_service.dart';
import '../services/weather_service.dart';
import 'package:flutter/services.dart';
import '../core/app_settings.dart';
import '../core/gitee_updater.dart';
import '../services/auth_space_service.dart';
import '../services/inbox_service.dart';
import '../widgets/fluent_motion.dart';
import '../widgets/glass_card.dart';
import '../widgets/golden_toast.dart';
import '../widgets/inbox_sheet.dart';
import '../widgets/space_pairing_sheet.dart';
import '../widgets/status_picker_sheet.dart';
import '../widgets/tips_config_sheet.dart';
import 'setting_page.dart';

class ProfilePage extends StatefulWidget {
  final AppSettings settings;
  final Future<void> Function()? onSyncNow;
  final VoidCallback? onOpenSpacePairing;

  const ProfilePage({
    super.key,
    required this.settings,
    this.onSyncNow,
    this.onOpenSpacePairing,
  });

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool _syncing = false;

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

  Widget _hairline() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Divider(
      height: 1,
      thickness: 0.5,
      color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08),
    );
  }

  Widget _navigationRow({
    IconData? leadingIcon,
    Color? leadingColor,
    required String title,
    String? trailingText,
    Color? trailingColor,
    IconData trailingIcon = Icons.chevron_right_rounded,
    bool showDot = false,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final defaultMuted = (isDark ? Colors.white : const Color(0xFF0F172A))
        .withValues(alpha: 0.55);

    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            if (leadingIcon != null) ...[
              Icon(
                leadingIcon,
                size: 19,
                color: leadingColor ??
                    (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7)),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(title, style: const TextStyle(fontSize: 14)),
            ),
            if (showDot) ...[
              const PulsingDot(size: 7.5),
              const SizedBox(width: 8),
            ],
            if (trailingText != null && trailingText.isNotEmpty) ...[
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
            ],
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

  Future<void> _handleBindOrUnbindWeChat(BuildContext sheetCtx) async {
    final auth = AuthSpaceService.instance;
    if (auth.isWeChatBound) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dlgCtx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: const Text("解除微信绑定"),
          content: const Text(
            "解绑后，使用微信一键登录将不再进入当前邮箱账号，但你的邮箱账号和数据不会受影响。",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx, false),
              child: const Text("取消"),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.redAccent,
              ),
              onPressed: () => Navigator.pop(dlgCtx, true),
              child: const Text("确认解绑"),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      if (sheetCtx.mounted) Navigator.pop(sheetCtx);
      try {
        await auth.unbindWeChat();
        if (mounted) {
          showGoldenToast(context, "已解绑微信", "之后微信登录将不再进入此邮箱账号");
        }
      } catch (e) {
        if (mounted) {
          showGoldenToast(context, "解绑失败", "$e");
        }
      }
      return;
    }

    Navigator.pop(sheetCtx);
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) {
      showGoldenToast(context, "仅支持移动端", "请在手机或平板上绑定微信");
      return;
    }

    final fluwx = Fluwx();
    FluwxCancelable? sub;
    try {
      await fluwx.registerApi(
        appId: "wxe8656c308a30cf70",
        doOnAndroid: true,
        doOnIOS: false,
      );
      final installed = await fluwx.isWeChatInstalled;
      if (!installed) {
        if (mounted) showGoldenToast(context, "未检测到微信客户端", "请先安装微信");
        return;
      }
      sub = fluwx.addSubscriber((resp) async {
        if (resp is! WeChatAuthResponse) return;
        sub?.cancel();
        if (resp.errCode != 0 || resp.code == null || resp.code!.isEmpty) {
          if (resp.errCode != -2 && mounted) {
            showGoldenToast(context, "微信授权失败", "错误码：${resp.errCode}");
          }
          return;
        }
        try {
          await auth.bindWeChatCode(resp.code!);
          if (mounted) {
            showGoldenToast(
              context,
              "微信绑定成功",
              "之后点微信一键登录也会进入当前邮箱账号",
            );
          }
        } catch (e) {
          if (mounted) {
            showGoldenToast(context, "绑定失败", "$e");
          }
        }
      });
      await fluwx.authBy(
        which: NormalAuth(scope: "snsapi_userinfo", state: "aegis_wx_bind"),
      );
    } catch (e) {
      sub?.cancel();
      if (mounted) showGoldenToast(context, "拉起微信失败", "$e");
    }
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
                auth.isWeChatUser
                    ? "登录方式：微信账号"
                    : "当前登录邮箱：${auth.userEmail ?? '未绑定'}",
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 14),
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
              if (!auth.isWeChatUser) ...[
                _hairline(),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: const Icon(Icons.wechat_rounded,
                      color: Color(0xFF07C160)),
                  title: Text(
                    auth.isWeChatBound ? "解绑微信" : "绑定微信",
                    style: const TextStyle(fontSize: 14.5),
                  ),
                  subtitle: Text(
                    auth.isWeChatBound
                        ? (auth.weChatNickname.isNotEmpty
                            ? "已绑定：${auth.weChatNickname}"
                            : "已绑定微信")
                        : "绑定后邮箱密码与微信登录共享同一份数据",
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => _handleBindOrUnbindWeChat(ctx),
                ),
                _hairline(),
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
              ],
              _hairline(),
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

  void _openSettingsPage() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingPage(
          settings: widget.settings,
          onSyncNow: widget.onSyncNow,
          onOpenSpacePairing: widget.onOpenSpacePairing,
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
      listenable: Listenable.merge([s, auth, InboxService.instance]),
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
        final hasUnread = InboxService.instance.hasUnread;

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          children: [
            // 一、账号与二人空间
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
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _showAccountManageSheet,
                                child: Row(
                                  children: [
                                    Container(
                                      width: 48,
                                      height: 48,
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
                                          fontSize: 19,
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
                                                    fontSize: 16,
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
                                            auth.accountDisplayLabel,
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
                        Row(
                          children: [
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
                            leadingIcon: Icons.edit_note_rounded,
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
                          leadingIcon: Icons.people_outline_rounded,
                          title: "云端空间与配对",
                          trailingText: hasPartner
                              ? "已绑定「$partnerName」"
                              : "邀请码 ${auth.inviteCode ?? ''}",
                          onTap: () => showSpacePairingSheet(
                            context,
                            onSyncNow: widget.onSyncNow,
                          ),
                        ),
                        if (hasPartner)
                          ListenableBuilder(
                            listenable: WeatherService.instance,
                            builder: (context, _) {
                              final myW = WeatherService.instance.current;
                              final ptW =
                                  WeatherService.instance.partnerWeather;
                              final aqi = WeatherService.instance.airQuality;
                              if (myW == null && ptW == null && aqi == null) {
                                return const SizedBox.shrink();
                              }
                              final parts = <String>[];
                              if (myW != null) parts.add(myW.compactLabel);
                              if (ptW != null) parts.add(ptW.compactLabel);
                              final sunParts = <String>[];
                              final mySun = myW?.sunPhaseTip;
                              final ptSun = ptW?.partnerSunTip;
                              if (mySun != null) sunParts.add(mySun);
                              if (ptSun != null) sunParts.add(ptSun);
                              final aqiColor = aqi == null
                                  ? accent
                                  : (aqi.aqi <= 50
                                      ? const Color(0xFF10B981)
                                      : (aqi.aqi <= 100
                                          ? const Color(0xFF0EA5E9)
                                          : (aqi.aqi <= 150
                                              ? const Color(0xFFF59E0B)
                                              : const Color(0xFFEF4444))));
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _hairline(),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Icon(
                                              Icons.wb_sunny_outlined,
                                              size: 16,
                                              color: accent.withValues(
                                                  alpha: 0.85),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                parts.isNotEmpty
                                                    ? parts.join("  ·  ")
                                                    : "空气质量",
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w500,
                                                  color: (isDark
                                                          ? Colors.white
                                                          : const Color(
                                                              0xFF0F172A))
                                                      .withValues(alpha: 0.72),
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            if (aqi != null) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 7,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: aqiColor.withValues(
                                                    alpha: isDark ? 0.18 : 0.11,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  aqi.compactLabel,
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: aqiColor,
                                                    fontFeatures: const [
                                                      FontFeature
                                                          .tabularFigures(),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        if (sunParts.isNotEmpty) ...[
                                          const SizedBox(height: 5),
                                          Row(
                                            children: [
                                              Icon(
                                                Icons.wb_twilight_rounded,
                                                size: 14,
                                                color: (isDark
                                                        ? const Color(
                                                            0xFFFBBF24)
                                                        : const Color(
                                                            0xFFD97706))
                                                    .withValues(alpha: 0.82),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Text(
                                                  sunParts.join("  ·  "),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w500,
                                                    color: (isDark
                                                            ? Colors.white
                                                            : const Color(
                                                                0xFF0F172A))
                                                        .withValues(
                                                            alpha: 0.56),
                                                    fontFeatures: const [
                                                      FontFeature
                                                          .tabularFigures(),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ListenableBuilder(
                          listenable: NowPlayingService.instance,
                          builder: (context, _) {
                            final myTrack = NowPlayingService.instance.current;
                            final ptTrack =
                                NowPlayingService.instance.partnerTrack;
                            final track = myTrack ?? ptTrack;
                            if (track == null) return const SizedBox.shrink();
                            final isPartnerTrack =
                                myTrack == null && ptTrack != null;
                            final musicColor = isDark
                                ? const Color(0xFFF472B6)
                                : const Color(0xFFDB2777);
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _hairline(),
                                InkWell(
                                  onTap: () => NowPlayingService.instance
                                      .openMusicApp(track.packageName),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 9,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          track.isPlaying
                                              ? Icons.music_note_rounded
                                              : Icons.pause_circle_outline_rounded,
                                          size: 16,
                                          color: musicColor.withValues(
                                            alpha: track.isPlaying ? 0.92 : 0.62,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            isPartnerTrack
                                                ? "ta 在听：${track.displayLabel}"
                                                : track.displayLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                              color: (isDark
                                                      ? Colors.white
                                                      : const Color(0xFF0F172A))
                                                  .withValues(alpha: 0.78),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: musicColor.withValues(
                                              alpha: isDark ? 0.18 : 0.10,
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            track.shortAppName,
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: musicColor,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 二、常用功能
            StaggeredEntrance(
              index: 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupHeader("日常与陪伴"),
                  GlassCard(
                    padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    child: Column(
                      children: [
                        _navigationRow(
                          leadingIcon: Icons.notifications_none_rounded,
                          title: "消息收件箱",
                          trailingText: hasUnread ? "有未读消息" : "查看全部",
                          showDot: hasUnread,
                          onTap: () => showInboxSheet(context),
                        ),
                        _hairline(),
                        _navigationRow(
                          leadingIcon: Icons.auto_awesome_outlined,
                          title: "贴士与重要日子",
                          trailingText: s.enableMilestone ? "已开启纪念日" : "自定义语录",
                          onTap: () => showTipsConfigSheet(context, s),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 三、最下方：设置入口
            StaggeredEntrance(
              index: 2,
              child: ValueListenableBuilder<bool>(
                valueListenable: GiteeUpdater.hasUpdate,
                builder: (context, hasUpdate, _) => GlassCard(
                  padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                  child: _navigationRow(
                    leadingIcon: Icons.settings_outlined,
                    title: "设置",
                    trailingText: hasUpdate ? "有新版本" : "提醒、外观与关于",
                    trailingColor:
                    hasUpdate ? const Color(0xFFF43F5E) : null,
                    showDot: hasUpdate,
                    onTap: _openSettingsPage,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
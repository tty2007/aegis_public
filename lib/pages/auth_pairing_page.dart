import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/auth_space_service.dart';
import '../widgets/glass_card.dart';
import '../widgets/golden_toast.dart';
import '../widgets/fluent_motion.dart';

class AuthPairingPage extends StatefulWidget {
  final VoidCallback onEnterApp;
  final bool isFromSettings;
  const AuthPairingPage({
    super.key,
    required this.onEnterApp,
    this.isFromSettings = false,
  });

  @override
  State<AuthPairingPage> createState() => _AuthPairingPageState();
}

class _AuthPairingPageState extends State<AuthPairingPage>
    with WidgetsBindingObserver {
  final _auth = AuthSpaceService.instance;
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();

  bool _isRegister = false;
  bool _loading = false;
  bool _obscurePass = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkClipboardInvite());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkClipboardInvite();
    }
  }

  /// 检测剪贴板中是否复制了好友发来的 #XXXXXX# 口令
  Future<void> _checkClipboardInvite() async {
    if (!_auth.isLoggedIn || _auth.hasPartner || !mounted) return;
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final code = _auth.extractCodeFromClipboard(clip?.text);
    if (code == null || !mounted) return;

    final join = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.link_rounded, color: Color(0xFF0284C7)),
            SizedBox(width: 8),
            Text("检测到双人空间邀请"),
          ],
        ),
        content: Text("识别到剪贴板中的邀请码 #$code#，是否立即与对方绑定双人空间？"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("暂不绑定"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("立即加入"),
          ),
        ],
      ),
    );

    if (join == true && mounted) {
      await _handleJoinByCode(code);
    } else {
      await _auth.ignoreClipboardCode(code);
    }
  }

  Future<void> _showForgotPasswordDialog() async {
    final resetCtrl = TextEditingController(text: _emailCtrl.text.trim());
    final sent = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("找回密码"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "输入你注册时使用的邮箱地址，我们将向该邮箱发送密码重置链接：",
              style: TextStyle(fontSize: 13, height: 1.45),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: resetCtrl,
              keyboardType: TextInputType.emailAddress,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: "注册邮箱",
                prefixIcon: Icon(Icons.email_outlined),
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
            onPressed: () {
              final em = resetCtrl.text.trim();
              if (em.isEmpty || !em.contains("@")) return;
              Navigator.pop(ctx, true);
            },
            child: const Text("发送重置邮件"),
          ),
        ],
      ),
    );

    final targetEmail = resetCtrl.text.trim();
    Future.delayed(const Duration(milliseconds: 300), resetCtrl.dispose);

    if (sent == true && targetEmail.isNotEmpty) {
      setState(() => _loading = true);
      try {
        await _auth.sendPasswordResetEmail(targetEmail);
        if (mounted) {
          showGoldenToast(
            context,
            "重置邮件已发送",
            "请前往 $targetEmail 查收并按提示重设密码",
          );
        }
      } catch (e) {
        if (mounted) showGoldenToast(context, "发送失败", "$e");
      } finally {
        if (mounted) setState(() => _loading = false);
      }
    }
  }

  Future<void> _handleEditNickname() async {
    final ctrl = TextEditingController(text: _auth.nickname ?? "");
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("修改我的昵称"),
        content: TextField(
          controller: ctrl,
          maxLength: 16,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: "输入你想在应用内显示的昵称",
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

    final val = ctrl.text.trim();
    Future.delayed(const Duration(milliseconds: 300), ctrl.dispose);

    if (ok == true && val.isNotEmpty) {
      try {
        await _auth.updateNickname(val);
        if (mounted) showGoldenToast(context, "昵称已更新", "当前昵称：$val");
      } catch (e) {
        if (mounted) showGoldenToast(context, "保存失败", "$e");
      }
    }
  }

  Future<void> _handleEditPartnerRemark() async {
    final ctrl = TextEditingController(text: _auth.partnerRemark ?? "");
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("设置搭档专属备注"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "对方当前云端昵称：${_auth.rawPartnerNickname ?? "搭档"}",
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
      await _auth.setPartnerRemark(val);
      if (mounted) {
        showGoldenToast(
          context,
          val.isEmpty ? "已恢复默认昵称" : "备注已设置",
          val.isEmpty ? "当前显示对方云端昵称" : "全局将显示为「$val」",
        );
      }
    }
  }

  Future<void> _handleLeaveDualSpace() async {
    final partnerName = _auth.partnerNickname ?? "对方";
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.link_off_rounded, color: Colors.redAccent),
            SizedBox(width: 8),
            Text("退出二人空间"),
          ],
        ),
        content: Text(
          "确定要退出与「$partnerName」的二人空间吗？\n\n退出后，你的个人待办与日程将保留并迁移至新的独立空间，双方将不再共享动态。",
          style: const TextStyle(fontSize: 13.5, height: 1.5),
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

    if (confirmed != true || !mounted) return;

    setState(() => _loading = true);
    try {
      await _auth.leaveDualSpace();
      if (mounted) {
        showGoldenToast(context, "已退出二人空间", "已为你切换回独立个人空间");
      }
    } catch (e) {
      if (mounted) showGoldenToast(context, "退出失败", "$e");
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _handleAuthSubmit() async {
    final email = _emailCtrl.text.trim();
    final pass = _passCtrl.text;

    if (_isRegister && _nameCtrl.text.trim().isEmpty) {
      showGoldenToast(context, "请填写昵称", "请输入你的专属昵称（用于应用内展示）");
      return;
    }
    if (email.isEmpty || !email.contains("@")) {
      showGoldenToast(context, "格式提示", "请输入有效的邮箱地址");
      return;
    }
    if (pass.length < 6) {
      showGoldenToast(context, "密码太短", "密码长度至少需要 6 位");
      return;
    }

    setState(() => _loading = true);
    try {
      if (_isRegister) {
        await _auth.signUp(
          email: email,
          password: pass,
          displayName: _nameCtrl.text.trim(),
        );
        if (mounted) showGoldenToast(context, "注册成功", "已为你创建专属云端空间");
      } else {
        await _auth.signIn(email: email, password: pass);
        if (mounted) showGoldenToast(context, "欢迎回来", "云端数据已就绪");
      }
      if (mounted) {
        setState(() {});
        await _checkClipboardInvite();
      }
    } catch (e) {
      if (mounted) {
        showGoldenToast(context, _isRegister ? "注册失败" : "登录失败", "$e");
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _handleJoinByCode([String? overrideCode]) async {
    final code = overrideCode ?? _codeCtrl.text.trim();
    if (code.length != 6) {
      showGoldenToast(context, "邀请码格式有误", "请输入对方发来的 6 位字母/数字码");
      return;
    }
    setState(() => _loading = true);
    try {
      await _auth.joinSpaceByCode(code);
      if (!mounted) return;
      showGoldenToast(
        context,
        "配对成功",
        "已成功加入「${_auth.partnerNickname ?? "搭档"}」的二人空间！",
      );
      widget.onEnterApp();
    } catch (e) {
      if (mounted) showGoldenToast(context, "加入失败", "$e");
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);

    return PopScope(
      canPop: !widget.isFromSettings,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.isFromSettings) {
          widget.onEnterApp();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: ListenableBuilder(
                  listenable: _auth,
                  builder: (context, _) {
                    return _auth.isLoggedIn
                        ? _buildSpacePairingCard(accent)
                        : _buildLoginCard(accent);
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 视图 A：邮箱登录 / 注册卡片
  Widget _buildLoginCard(Color accent) {
    return GlassCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.shield_moon_rounded,
              size: 44, color: Color(0xFF0284C7)),
          const SizedBox(height: 10),
          Text(
            _isRegister ? "创建 Aegis 账号" : "登录 Aegis 云端空间",
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,

            ),
          ),
          const SizedBox(height: 6),
          Text(
            "多端实时同步 · 支持单人自律与双人邀请码配对",
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 20),
          if (_isRegister) ...[
            TextField(
              controller: _nameCtrl,
              maxLength: 16,
              decoration: const InputDecoration(
                labelText: "你的昵称（必填，展示给对方）",
                counterText: "",
                prefixIcon: Icon(Icons.person_outline_rounded),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: "登录邮箱",
              prefixIcon: Icon(Icons.email_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passCtrl,
            obscureText: _obscurePass,
            decoration: InputDecoration(
              labelText: "密码（至少 6 位）",
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon:
                Icon(_obscurePass ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _obscurePass = !_obscurePass),
              ),
            ),
            onSubmitted: (_) => _handleAuthSubmit(),
          ),
          if (!_isRegister)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _loading ? null : _showForgotPasswordDialog,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  "忘记密码？",
                  style: TextStyle(fontSize: 12.5, color: accent),
                ),
              ),
            ),
          const SizedBox(height: 14),
          SciFiButton(
            text: _loading ? "处理中..." : (_isRegister ? "立即注册并进入" : "登录"),
            icon: Icons.arrow_forward_rounded,
            isPrimary: true,
            onPressed: _loading ? () {} : _handleAuthSubmit,
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _loading
                ? null
                : () => setState(() => _isRegister = !_isRegister),
            child: Text(
              _isRegister ? "已有账号？返回登录" : "没有账号？用邮箱免费注册",
              style: TextStyle(color: accent, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  /// 视图 B：已登录后的空间配对 / 退出二人空间卡片（不展示任何邮箱信息）
  Widget _buildSpacePairingCard(Color accent) {
    final currentNickname = (_auth.nickname ?? "").trim().isNotEmpty
        ? _auth.nickname!.trim()
        : "Aegis成员";

    return GlassCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.isFromSettings) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: widget.onEnterApp,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(Icons.arrow_back_ios_new_rounded, size: 15, color: accent),
                label: Text(
                  "返回",
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              CircleAvatar(
                backgroundColor: accent.withValues(alpha: 0.16),
                child: Text(
                  currentNickname.substring(0, 1).toUpperCase(),
                  style: TextStyle(color: accent, fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        currentNickname,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                    IconButton(
                      tooltip: "修改我的昵称",
                      constraints:
                      const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.edit_outlined, size: 16, color: accent),
                      onPressed: _handleEditNickname,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          if (_auth.hasPartner) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.favorite_rounded, color: Color(0xFF10B981)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "已与「${_auth.partnerNickname}」绑定二人空间",
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                        if ((_auth.partnerRemark ?? "").isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              "对方当前昵称：${_auth.rawPartnerNickname ?? ""}",
                              style: TextStyle(
                                  fontSize: 12, color: Colors.grey.shade600),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _loading ? null : _handleLeaveDualSpace,
                icon: const Icon(Icons.link_off_rounded,
                    size: 16, color: Colors.redAccent),
                label: const Text(
                  "退出二人空间",
                  style: TextStyle(color: Colors.redAccent, fontSize: 12.5),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ] else ...[
            const Text(
              "邀请搭档加入你的空间",
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: accent.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text("我的 6 位空间邀请码",
                          style: TextStyle(fontSize: 11.5, color: Colors.grey)),
                      const SizedBox(height: 2),
                      SelectableText(
                        _auth.inviteCode ?? "------",
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 4,
                          color: accent,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: _auth.buildSharePassphrase()),
                      );
                      if (mounted) {
                        showGoldenToast(
                          context,
                          "邀请口令已复制",
                          "去微信/QQ粘贴发给对方，打开 App 即可自动识别绑定",
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text("复制口令"),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              "或输入对方的 6 位邀请码",
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _codeCtrl,
                    maxLength: 6,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      hintText: "例如：AE89K2",
                      counterText: "",
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.tonal(
                  onPressed: _loading ? null : () => _handleJoinByCode(),
                  child: const Text("绑定加入"),
                ),
              ],
            ),
            const SizedBox(height: 18),
          ],
          if (!widget.isFromSettings)
            SciFiButton(
              text: _auth.hasPartner ? "进入二人主页" : "先自己使用，进入主页",
              icon: Icons.rocket_launch_rounded,
              isPrimary: true,
              onPressed: widget.onEnterApp,
            ),
        ],
      ),
    );
  }
}
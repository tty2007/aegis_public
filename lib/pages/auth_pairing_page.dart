import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluwx/fluwx.dart';
import '../services/auth_space_service.dart';
import '../widgets/christmas_decor.dart';
import '../widgets/glass_card.dart';
import '../widgets/golden_toast.dart';
import '../widgets/fluent_motion.dart';
import '../widgets/pairing_celebration_overlay.dart';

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
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final _auth = AuthSpaceService.instance;
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();

  final _emailFocus = FocusNode();
  final _passFocus = FocusNode();
  final _nameFocus = FocusNode();

  bool _isRegister = false;
  bool _loading = false;
  bool _obscurePass = true;
  bool _copiedInvite = false;
  String? _errorBubbleText;

  // 背景氛围光晕动画
  late final AnimationController _auroraCtrl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  )..repeat(reverse: true);

  // 校验失败水平抖动动画
  late final AnimationController _shakeCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  // Logo 表情变形动画：0.0 = 笑脸，1.0 = 哭脸
  late final AnimationController _moodCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );

  // 登录成功动画：0.0 = 默认蓝笑脸，1.0 = 翠绿笑脸 + 气泡缓缓收起
  late final AnimationController _successCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  bool _loginSucceeded = false;

  Timer? _moodResetTimer;
  static const String _weChatAppId = "wxe8656c308a30cf70";
  final Fluwx _fluwx = Fluwx();
  FluwxCancelable? _wxSub;
  bool _wxReady = false;
  bool _wxLoading = false;

  bool get _isMobilePlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  // 页面入场动画
  late final AnimationController _enterCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  )..forward();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkClipboardInvite());
    _initWeChat();
  }

  Future<void> _initWeChat() async {
    if (!_isMobilePlatform) return;
    try {
      await _fluwx.registerApi(
        appId: _weChatAppId,
        doOnAndroid: true,
        doOnIOS: false,
      );
      _wxReady = true;
      _wxSub = _fluwx.addSubscriber((resp) {
        if (resp is WeChatAuthResponse) {
          _onWeChatAuthResponse(resp);
        }
      });
    } catch (_) {
      _wxReady = false;
    }
  }

  Future<void> _onWeChatAuthResponse(WeChatAuthResponse resp) async {
    if (!mounted) return;
    if (resp.errCode != 0 || resp.code == null || resp.code!.isEmpty) {
      setState(() => _wxLoading = false);
      if (resp.errCode != -2) {
        _showBubbleError("微信授权失败(${resp.errCode})");
      }
      return;
    }
    try {
      final isNew = await _auth.signInWithWeChatCode(resp.code!);
      if (!mounted) return;
      showGoldenToast(
        context,
        isNew ? "欢迎加入" : "欢迎回来",
        isNew ? "已通过微信创建云端账号" : "已通过微信同步云端空间",
      );
      HapticFeedback.mediumImpact();
      setState(() {
        _wxLoading = false;
        _loginSucceeded = true;
      });
      _moodCtrl.animateTo(0.0, duration: const Duration(milliseconds: 220));
      await _successCtrl.forward(from: 0.0);
      await Future.delayed(const Duration(milliseconds: 180));
      if (mounted) widget.onEnterApp();
    } catch (e) {
      if (mounted) {
        setState(() => _wxLoading = false);
        _showBubbleError("微信登录失败：$e");
        showGoldenToast(context, "微信登录失败", "$e");
      }
    }
  }

  Future<void> _handleWeChatLogin() async {
    if (_loading || _wxLoading) return;
    FocusScope.of(context).unfocus();
    _recoverHappyMood();
    if (!_wxReady) {
      await _initWeChat();
    }
    try {
      final installed = await _fluwx.isWeChatInstalled;
      if (!installed) {
        if (mounted) _showBubbleError("未检测到微信客户端");
        return;
      }
      HapticFeedback.lightImpact();
      setState(() => _wxLoading = true);
      final sent = await _fluwx.authBy(
        which: NormalAuth(scope: "snsapi_userinfo", state: "aegis_wx_login"),
      );
      if (!sent && mounted) {
        setState(() => _wxLoading = false);
        _showBubbleError("拉起微信失败");
      }
    } catch (e) {
      if (mounted) {
        setState(() => _wxLoading = false);
        _showBubbleError("拉起微信失败");
      }
    }
  }

  @override
  void dispose() {
    _wxSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _moodResetTimer?.cancel();
    _auroraCtrl.dispose();
    _shakeCtrl.dispose();
    _moodCtrl.dispose();
    _successCtrl.dispose();
    _enterCtrl.dispose();
    _emailFocus.dispose();
    _passFocus.dispose();
    _nameFocus.dispose();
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

  void _showBubbleError(String message) {
    HapticFeedback.heavyImpact();
    _shakeCtrl.forward(from: 0.0);
    setState(() => _errorBubbleText = message);
    _moodResetTimer?.cancel();
    _moodCtrl.animateTo(1.0, curve: Curves.easeOutCubic);
    _moodResetTimer = Timer(const Duration(milliseconds: 1350), () {
      if (!mounted) return;
      _recoverHappyMood();
    });
  }

  void _recoverHappyMood() {
    _moodResetTimer?.cancel();
    if (_errorBubbleText != null) {
      setState(() => _errorBubbleText = null);
    }
    if (_moodCtrl.value > 0) {
      _moodCtrl.animateTo(0.0, curve: Curves.easeOutCubic);
    }
  }

  /// 检测剪贴板中是否复制了好友发来的 #XXXXXXXX# 口令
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
            Text("检测到空间邀请"),
          ],
        ),
        content: Text("识别到邀请码 #$code#，是否立即绑定？"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("忽略"),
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
    HapticFeedback.selectionClick();
    final resetCtrl = TextEditingController(text: _emailCtrl.text.trim());
    final sent = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("找回密码"),
        content: TextField(
          controller: resetCtrl,
          keyboardType: TextInputType.emailAddress,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: "注册邮箱",
            prefixIcon: Icon(Icons.email_outlined),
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
          showGoldenToast(context, "重置邮件已发送", "请前往 $targetEmail 查收");
        }
      } catch (e) {
        if (mounted) _showBubbleError("发送失败：$e");
      } finally {
        if (mounted) setState(() => _loading = false);
      }
    }
  }

  Future<void> _handleEditNickname() async {
    HapticFeedback.selectionClick();
    final ctrl = TextEditingController(text: _auth.nickname ?? "");
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("修改昵称"),
        content: TextField(
          controller: ctrl,
          maxLength: 16,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: "输入昵称",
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
        if (mounted) showGoldenToast(context, "昵称已更新", val);
      } catch (e) {
        if (mounted) showGoldenToast(context, "保存失败", "$e");
      }
    }
  }

  Future<void> _handleLeaveDualSpace() async {
    HapticFeedback.selectionClick();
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
          "确定解除与「$partnerName」的空间绑定吗？",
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
        showGoldenToast(context, "已退出二人空间", "已切换回个人空间");
      }
    } catch (e) {
      if (mounted) showGoldenToast(context, "退出失败", "$e");
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _handleAuthSubmit() async {
    FocusScope.of(context).unfocus();
    final email = _emailCtrl.text.trim();
    final pass = _passCtrl.text;

    if (_isRegister && _nameCtrl.text.trim().isEmpty) {
      _showBubbleError("请先填写昵称");
      return;
    }
    if (email.isEmpty || !email.contains("@")) {
      _showBubbleError("邮箱格式不对");
      return;
    }
    if (pass.length < 6) {
      _showBubbleError("密码至少 6 位");
      return;
    }

    _recoverHappyMood();
    HapticFeedback.lightImpact();
    setState(() => _loading = true);
    try {
      if (_isRegister) {
        await _auth.signUp(
          email: email,
          password: pass,
          displayName: _nameCtrl.text.trim(),
        );
        if (mounted) showGoldenToast(context, "注册成功", "欢迎加入 Aegis");
      } else {
        await _auth.signIn(email: email, password: pass);
        if (mounted) showGoldenToast(context, "欢迎回来", "已同步云端空间");
      }
      if (mounted) {
        HapticFeedback.mediumImpact();
        setState(() => _loginSucceeded = true);
        _moodCtrl.animateTo(0.0, duration: const Duration(milliseconds: 220));
        await _successCtrl.forward(from: 0.0);
        await Future.delayed(const Duration(milliseconds: 180));
        if (mounted) {
          widget.onEnterApp();
        }
      }
    } catch (e) {
      if (mounted) {
        _showBubbleError(_isRegister ? "注册失败：$e" : "账号或密码有误");
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _handleJoinByCode([String? overrideCode]) async {
    FocusScope.of(context).unfocus();
    final code = (overrideCode ?? _codeCtrl.text.trim()).toUpperCase();
    if (code.length != 8) {
      _showBubbleError("请输入 8 位邀请码");
      return;
    }
    _recoverHappyMood();
    HapticFeedback.lightImpact();
    setState(() => _loading = true);
    try {
      await _auth.joinSpaceByCode(code);
      if (!mounted) return;
      await PairingCelebrationOverlay.show(
        context,
        partnerName: _auth.partnerNickname,
      );
      if (!mounted) return;
      showGoldenToast(
        context,
        "配对成功",
        "已加入「${_auth.partnerNickname ?? "搭档"}」的空间",
      );
      widget.onEnterApp();
    } catch (e) {
      if (mounted) {
        _showBubbleError("加入失败：$e");
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _copyInviteCode() async {
    HapticFeedback.selectionClick();
    await Clipboard.setData(
      ClipboardData(text: _auth.buildSharePassphrase()),
    );
    if (!mounted) return;
    setState(() => _copiedInvite = true);
    showGoldenToast(context, "口令已复制", "发送给搭档即可自动识别绑定");
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copiedInvite = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    final bgBase = isDark ? const Color(0xFF090D16) : const Color(0xFFF3F7FD);

    return PopScope(
      canPop: !widget.isFromSettings,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.isFromSettings) {
          widget.onEnterApp();
        }
      },
      child: Scaffold(
        backgroundColor: bgBase,
        body: Stack(
          children: [
            // 动态极光氛围背景
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _auroraCtrl,
                builder: (context, _) {
                  final t = _auroraCtrl.value;
                  final x1 = -0.55 + t * 0.35;
                  final y1 = -0.65 + math.sin(t * math.pi) * 0.18;
                  final x2 = 0.65 - t * 0.30;
                  final y2 = 0.55 - math.sin(t * math.pi) * 0.22;
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment(x1, y1),
                        radius: 0.95,
                        colors: [
                          accent.withValues(alpha: isDark ? 0.20 : 0.14),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: Alignment(x2, y2),
                          radius: 0.9,
                          colors: [
                            const Color(0xFFA78BFA)
                                .withValues(alpha: isDark ? 0.14 : 0.10),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            // 主内容区
            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding:
                  const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: FadeTransition(
                      opacity: CurvedAnimation(
                        parent: _enterCtrl,
                        curve: Curves.easeOutCubic,
                      ),
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.05),
                          end: Offset.zero,
                        ).animate(CurvedAnimation(
                          parent: _enterCtrl,
                          curve: Curves.easeOutCubic,
                        )),
                        child: AnimatedBuilder(
                          animation: _shakeCtrl,
                          builder: (context, child) {
                            final dx = math.sin(_shakeCtrl.value * math.pi * 4) *
                                8 *
                                (1 - _shakeCtrl.value);
                            return Transform.translate(
                              offset: Offset(dx, 0),
                              child: child,
                            );
                          },
                          child: ListenableBuilder(
                            listenable: _auth,
                            builder: (context, _) {
                              return AnimatedSwitcher(
                                duration: const Duration(milliseconds: 340),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                transitionBuilder: (child, anim) =>
                                    FadeTransition(
                                      opacity: anim,
                                      child: ScaleTransition(
                                        scale: Tween<double>(begin: 0.96, end: 1.0)
                                            .animate(anim),
                                        child: child,
                                      ),
                                    ),
                                child: (widget.isFromSettings && _auth.isLoggedIn)
                                    ? KeyedSubtree(
                                  key: const ValueKey("pairing"),
                                  child: _buildSpacePairingCard(
                                      accent, isDark),
                                )
                                    : KeyedSubtree(
                                  key: const ValueKey("login"),
                                  child: _buildLoginCard(accent, isDark),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // 圣诞限定顶部暖光小彩灯串（不拦截触摸事件）
            if (ChristmasSeason.isActive)
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: ChristmasStringLights(
                    height: 28,
                    bulbCount: 11,
                  ),
                ),
              ),

            // 圣诞限定全屏轻飘雪（不拦截触摸事件）
            if (ChristmasSeason.isActive)
              const Positioned.fill(
                child: ChristmasSnowOverlay(flakeCount: 38),
              ),
          ],
        ),
      ),
    );
  }

  /// 精致无边框柔光输入框
  Widget _modernInput({
    required TextEditingController controller,
    required FocusNode focusNode,
    required String hint,
    required IconData icon,
    required Color accent,
    required bool isDark,
    bool obscureText = false,
    Widget? suffix,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    int? maxLength,
    TextCapitalization textCapitalization = TextCapitalization.none,
    ValueChanged<String>? onChanged,
    ValueChanged<String>? onSubmitted,
  }) {
    final fill = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : const Color(0xFF0F172A).withValues(alpha: 0.045);

    return AnimatedBuilder(
      animation: focusNode,
      builder: (context, _) {
        final focused = focusNode.hasFocus;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: focused
                ? (isDark
                ? Colors.white.withValues(alpha: 0.09)
                : Colors.white)
                : fill,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: focused
                  ? accent.withValues(alpha: 0.72)
                  : (isDark ? Colors.white : Colors.black)
                  .withValues(alpha: 0.08),
              width: focused ? 1.3 : 0.9,
            ),
            boxShadow: focused
                ? [
              BoxShadow(
                color: accent.withValues(alpha: isDark ? 0.16 : 0.10),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ]
                : const [],
          ),
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            obscureText: obscureText,
            keyboardType: keyboardType,
            textInputAction: textInputAction,
            maxLength: maxLength,
            textCapitalization: textCapitalization,
            onChanged: (v) {
              _recoverHappyMood();
              onChanged?.call(v);
            },
            onSubmitted: onSubmitted,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.normal,
                color: (isDark ? Colors.white : const Color(0xFF0F172A))
                    .withValues(alpha: 0.36),
              ),
              counterText: "",
              prefixIcon: Icon(
                icon,
                size: 20,
                color: focused
                    ? accent
                    : (isDark ? Colors.white : const Color(0xFF0F172A))
                    .withValues(alpha: 0.42),
              ),
              suffixIcon: suffix,
              border: InputBorder.none,
              contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
            ),
          ),
        );
      },
    );
  }

  /// 滑动分段切换器：登录 / 注册
  Widget _buildModeSegment(Color accent, bool isDark) {
    final trackBg = isDark
        ? Colors.white.withValues(alpha: 0.07)
        : const Color(0xFF0F172A).withValues(alpha: 0.06);

    return Container(
      height: 42,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: trackBg,
        borderRadius: BorderRadius.circular(13),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tabW = constraints.maxWidth / 2;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                left: _isRegister ? tabW : 0,
                top: 0,
                bottom: 0,
                width: tabW,
                child: Container(
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color:
                        Colors.black.withValues(alpha: isDark ? 0.3 : 0.08),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (!_isRegister) return;
                        HapticFeedback.selectionClick();
                        _recoverHappyMood();
                        setState(() => _isRegister = false);
                      },
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 200),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: !_isRegister
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: !_isRegister
                                ? accent
                                : (isDark
                                ? Colors.white
                                : const Color(0xFF0F172A))
                                .withValues(alpha: 0.52),
                          ),
                          child: const Text("登录"),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (_isRegister) return;
                        HapticFeedback.selectionClick();
                        _recoverHappyMood();
                        setState(() => _isRegister = true);
                      },
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 200),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight:
                            _isRegister ? FontWeight.w700 : FontWeight.w500,
                            color: _isRegister
                                ? accent
                                : (isDark
                                ? Colors.white
                                : const Color(0xFF0F172A))
                                .withValues(alpha: 0.52),
                          ),
                          child: const Text("注册"),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// 视图 A：极简高级登录 / 注册卡片
  Widget _buildLoginCard(Color accent, bool isDark) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 顶部笑脸/哭脸 Logo（圣诞期间戴帽） + 左侧小尖角打字机气泡
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ChristmasHatLogo(
              enabled: ChristmasSeason.isActive,
              hatSize: 38,
              offset: const Offset(2, -10),
              child: _MoodLogoBadge(
                moodAnimation: _moodCtrl,
                successAnimation: _successCtrl,
                isDark: isDark,
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 380),
              curve: Curves.easeInOutCubic,
              alignment: Alignment.centerLeft,
              child: _loginSucceeded
                  ? const SizedBox.shrink()
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(width: 10),
                        _LogoTypewriterBubble(
                          isDark: isDark,
                          accent: accent,
                          moodAnimation: _moodCtrl,
                          errorText: _errorBubbleText,
                        ),
                      ],
                    ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          "Aegis",
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 24),

        GlassCard(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildModeSegment(accent, isDark),
              const SizedBox(height: 18),

              // 昵称框（仅注册时丝滑展开）
              AnimatedSize(
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _isRegister
                    ? Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _modernInput(
                    controller: _nameCtrl,
                    focusNode: _nameFocus,
                    hint: "昵称",
                    icon: Icons.person_outline_rounded,
                    accent: accent,
                    isDark: isDark,
                    maxLength: 16,
                    textInputAction: TextInputAction.next,
                  ),
                )
                    : const SizedBox(width: double.infinity, height: 0),
              ),

              _modernInput(
                controller: _emailCtrl,
                focusNode: _emailFocus,
                hint: "邮箱",
                icon: Icons.email_outlined,
                accent: accent,
                isDark: isDark,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),

              _modernInput(
                controller: _passCtrl,
                focusNode: _passFocus,
                hint: "密码",
                icon: Icons.lock_outline_rounded,
                accent: accent,
                isDark: isDark,
                obscureText: _obscurePass,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _handleAuthSubmit(),
                suffix: IconButton(
                  splashRadius: 18,
                  icon: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: Icon(
                      _obscurePass
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      key: ValueKey(_obscurePass),
                      size: 19,
                      color: (isDark ? Colors.white : const Color(0xFF0F172A))
                          .withValues(alpha: 0.45),
                    ),
                  ),
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    setState(() => _obscurePass = !_obscurePass);
                  },
                ),
              ),

              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: !_isRegister
                    ? Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TextButton(
                      onPressed: _loading ? null : _showForgotPasswordDialog,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        "忘记密码？",
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: accent,
                        ),
                      ),
                    ),
                  ),
                )
                    : const SizedBox(width: double.infinity, height: 0),
              ),

              const SizedBox(height: 18),

              // 主操作按钮（带按压缩放 + 加载态无缝切换）
              SpringPressWrapper(
                pressedScale: 0.96,
                onTap: _loading ? null : _handleAuthSubmit,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  height: 48,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        accent,
                        isDark
                            ? const Color(0xFF6366F1)
                            : const Color(0xFF0369A1),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: accent.withValues(alpha: isDark ? 0.30 : 0.26),
                        blurRadius: 14,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _loading
                        ? const SizedBox(
                      key: ValueKey("loading"),
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                        : Row(
                      key: ValueKey(_isRegister),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _isRegister ? "创建账号" : "登录",
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.arrow_forward_rounded,
                          size: 18,
                          color: Colors.white,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_isMobilePlatform) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Divider(
                        height: 1,
                        color: (isDark ? Colors.white : const Color(0xFF0F172A))
                            .withValues(alpha: 0.12),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        "或",
                        style: TextStyle(
                          fontSize: 12,
                          color: (isDark ? Colors.white : const Color(0xFF0F172A))
                              .withValues(alpha: 0.42),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Divider(
                        height: 1,
                        color: (isDark ? Colors.white : const Color(0xFF0F172A))
                            .withValues(alpha: 0.12),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SpringPressWrapper(
                  onTap: (_loading || _wxLoading) ? null : _handleWeChatLogin,
                  child: Container(
                    height: 46,
                    decoration: BoxDecoration(
                      color: const Color(0xFF07C160).withValues(
                        alpha: isDark ? 0.18 : 0.10,
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFF07C160).withValues(
                          alpha: isDark ? 0.42 : 0.30,
                        ),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: _wxLoading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF07C160),
                            ),
                          )
                        : const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.wechat_rounded,
                                size: 20,
                                color: Color(0xFF07C160),
                              ),
                              SizedBox(width: 7),
                              Text(
                                "微信一键登录",
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF07C160),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 视图 B：空间配对卡片
  Widget _buildSpacePairingCard(Color accent, bool isDark) {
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
                  padding:
                  const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(Icons.arrow_back_ios_new_rounded,
                    size: 15, color: accent),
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
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [accent, accent.withValues(alpha: 0.65)],
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  currentNickname.characters.first.toUpperCase(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 18,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        currentNickname,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 16.5),
                      ),
                    ),
                    IconButton(
                      tooltip: "修改昵称",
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
          const Divider(height: 26),
          if (_auth.hasPartner) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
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
                          "已绑定「${_auth.partnerNickname}」",
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 14.5),
                        ),
                        if ((_auth.partnerRemark ?? "").isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              _auth.rawPartnerNickname ?? "",
                              style: TextStyle(
                                  fontSize: 12, color: Colors.grey.shade500),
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
                  "解除绑定",
                  style: TextStyle(color: Colors.redAccent, fontSize: 12.5),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ] else ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: isDark ? 0.10 : 0.06),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: accent.withValues(alpha: 0.28)),
              ),
              child: Row(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "我的邀请码",
                        style: TextStyle(
                          fontSize: 11.5,
                          color:
                          (isDark ? Colors.white : const Color(0xFF0F172A))
                              .withValues(alpha: 0.55),
                        ),
                      ),
                      const SizedBox(height: 3),
                      SelectableText(
                        _auth.inviteCode ?? "--------",
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 4,
                          color: accent,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _copyInviteCode,
                    icon: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        _copiedInvite ? Icons.check_rounded : Icons.copy_rounded,
                        key: ValueKey(_copiedInvite),
                        size: 16,
                      ),
                    ),
                    label: Text(_copiedInvite ? "已复制" : "复制"),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _codeCtrl,
                    maxLength: 8,
                    textCapitalization: TextCapitalization.characters,
                    style: const TextStyle(
                      letterSpacing: 2,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    decoration: InputDecoration(
                      hintText: "输入 8 位邀请码",
                      counterText: "",
                      isDense: true,
                      filled: true,
                      fillColor: isDark
                          ? Colors.white.withValues(alpha: 0.06)
                          : const Color(0xFF0F172A).withValues(alpha: 0.045),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.tonal(
                  onPressed: _loading ? null : () => _handleJoinByCode(),
                  child: const Text("加入"),
                ),
              ],
            ),
            const SizedBox(height: 18),
          ],
          if (!widget.isFromSettings)
            SciFiButton(
              text: _auth.hasPartner ? "进入空间" : "先自己使用",
              icon: Icons.arrow_forward_rounded,
              isPrimary: true,
              onPressed: widget.onEnterApp,
            ),
        ],
      ),
    );
  }
}

/// 丝滑变形的笑脸 -> 哭脸 Logo（仅改变嘴角，保持双眼不变）
class _MoodLogoBadge extends StatelessWidget {
  final Animation<double> moodAnimation;
  final Animation<double>? successAnimation;
  final bool isDark;

  const _MoodLogoBadge({
    required this.moodAnimation,
    this.successAnimation,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final listenable = successAnimation == null
        ? moodAnimation
        : Listenable.merge([moodAnimation, successAnimation!]);
    return AnimatedBuilder(
      animation: listenable,
      builder: (context, _) {
        final t = moodAnimation.value;
        final s = successAnimation?.value ?? 0.0;
        final happyColor =
            isDark ? const Color(0xFF60A5FA) : const Color(0xFF1D358A);
        const sadColor = Color(0xFFF43F5E);
        const successColor = Color(0xFF10B981);
        final baseColor = Color.lerp(happyColor, sadColor, t) ?? happyColor;
        final color = Color.lerp(baseColor, successColor, s) ?? baseColor;

        return Transform.scale(
          scale: 1.0 + 0.08 * math.sin(s * math.pi),
          child: SizedBox(
            width: 96,
            height: 96,
            child: CustomPaint(
              painter: _MoodFacePainter(mood: t, color: color),
            ),
          ),
        );
      },
    );
  }
}

class _MoodFacePainter extends CustomPainter {
  final double mood; // 0 = 笑脸, 1 = 哭脸
  final Color color;

  const _MoodFacePainter({required this.mood, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 固定双眼：稍微拉大眼距（0.32 / 0.68），位置、大小、角度均不随 mood 变化
    final eyePaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(w * 0.32, h * 0.34),
          width: w * 0.125,
          height: h * 0.22,
        ),
        const Radius.circular(999),
      ),
      eyePaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(w * 0.68, h * 0.34),
          width: w * 0.125,
          height: h * 0.22,
        ),
        const Radius.circular(999),
      ),
      eyePaint,
    );

    // 仅改变嘴角弧线：从笑脸平滑过渡到哭脸
    final mouthPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.095
      ..strokeCap = StrokeCap.round;

    final leftPt = Offset(w * 0.22, h * (0.62 + mood * 0.14));
    final rightPt = Offset(w * 0.78, h * (0.62 + mood * 0.14));
    final ctrlY = h * (0.89 - mood * 0.34);

    final mouthPath = Path()
      ..moveTo(leftPt.dx, leftPt.dy)
      ..quadraticBezierTo(w * 0.5, ctrlY, rightPt.dx, rightPt.dy);
    canvas.drawPath(mouthPath, mouthPaint);
  }

  @override
  bool shouldRepaint(covariant _MoodFacePainter oldDelegate) =>
      oldDelegate.mood != mood || oldDelegate.color != color;
}

class _LogoTypewriterBubble extends StatefulWidget {
  final bool isDark;
  final Color accent;
  final Animation<double> moodAnimation;
  final String? errorText;

  const _LogoTypewriterBubble({
    required this.isDark,
    required this.accent,
    required this.moodAnimation,
    this.errorText,
  });

  @override
  State<_LogoTypewriterBubble> createState() => _LogoTypewriterBubbleState();
}

class _LogoTypewriterBubbleState extends State<_LogoTypewriterBubble> {
  static const _phrases = [
    "欢迎回来",
    "今天也要一起推进吗",
    "云端空间已就绪",
    "搭档在线吗？",
    "先定一个小目标？",
    "待办和日程都给你存着呢",
    "敲敲你的小搭档",
    "专注模式随时待命",
    "把今天过得轻盈一点",
    "准备好了就出发",
  ];

  Timer? _typeTimer;
  Timer? _pauseTimer;
  Timer? _cursorTimer;
  bool _cursorVisible = true;

  int _phraseIndex = 0;
  int _charCount = 0;
  bool _isDeleting = false;

  String? _activeErrorText;
  int _errorCharCount = 0;
  bool _isErrorDeleting = false;

  @override
  void initState() {
    super.initState();
    _cursorTimer = Timer.periodic(const Duration(milliseconds: 520), (_) {
      if (mounted) setState(() => _cursorVisible = !_cursorVisible);
    });
    if (widget.errorText != null && widget.errorText!.trim().isNotEmpty) {
      _enterError(widget.errorText!.trim());
    } else {
      _startTyping();
    }
  }

  @override
  void didUpdateWidget(covariant _LogoTypewriterBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextErr = widget.errorText?.trim();
    final prevErr = oldWidget.errorText?.trim();

    if (nextErr != null && nextErr.isNotEmpty && nextErr != prevErr) {
      _enterError(nextErr);
    } else if ((nextErr == null || nextErr.isEmpty) &&
        _activeErrorText != null &&
        !_isErrorDeleting) {
      _startErrorDeleting();
    }
  }

  @override
  void dispose() {
    _typeTimer?.cancel();
    _pauseTimer?.cancel();
    _cursorTimer?.cancel();
    super.dispose();
  }

  void _resetCursor() {
    _cursorVisible = true;
  }

  Widget _buildCaret(Color color) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 120),
        opacity: _cursorVisible ? 1.0 : 0.0,
        child: Container(
          width: 1.6,
          height: 13.5,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(1),
          ),
        ),
      ),
    );
  }

  void _enterError(String message) {
    _typeTimer?.cancel();
    _pauseTimer?.cancel();
    _resetCursor();
    setState(() {
      _activeErrorText = message;
      _errorCharCount = message.characters.length;
      _isErrorDeleting = false;
      _charCount = 0;
      _isDeleting = false;
    });
  }

  void _startErrorDeleting() {
    final err = _activeErrorText;
    if (err == null || err.isEmpty) {
      _finishErrorExit();
      return;
    }
    _typeTimer?.cancel();
    _pauseTimer?.cancel();
    _resetCursor();
    setState(() => _isErrorDeleting = true);

    _typeTimer = Timer.periodic(const Duration(milliseconds: 45), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_errorCharCount > 0) {
        setState(() => _errorCharCount--);
      } else {
        timer.cancel();
        _finishErrorExit();
      }
    });
  }

  void _finishErrorExit() {
    setState(() {
      _activeErrorText = null;
      _errorCharCount = 0;
      _isErrorDeleting = false;
      _phraseIndex = 0;
      _charCount = 0;
      _isDeleting = false;
    });
    _pauseTimer = Timer(const Duration(milliseconds: 180), () {
      if (mounted) _startTyping();
    });
  }

  void _startTyping() {
    if (_activeErrorText != null) return;
    _typeTimer?.cancel();
    _pauseTimer?.cancel();
    _resetCursor();
    _isDeleting = false;
    final current = _phrases[_phraseIndex % _phrases.length];
    final totalChars = current.characters.length;

    _typeTimer = Timer.periodic(const Duration(milliseconds: 85), (timer) {
      if (!mounted || _activeErrorText != null) {
        timer.cancel();
        return;
      }
      if (_charCount < totalChars) {
        setState(() => _charCount++);
      } else {
        timer.cancel();
        _pauseTimer = Timer(const Duration(milliseconds: 2200), () {
          if (!mounted || _activeErrorText != null) return;
          _startDeleting();
        });
      }
    });
  }

  void _startDeleting() {
    if (_activeErrorText != null) return;
    _typeTimer?.cancel();
    _pauseTimer?.cancel();
    _resetCursor();
    _isDeleting = true;

    _typeTimer = Timer.periodic(const Duration(milliseconds: 42), (timer) {
      if (!mounted || _activeErrorText != null) {
        timer.cancel();
        return;
      }
      if (_charCount > 0) {
        setState(() => _charCount--);
      } else {
        timer.cancel();
        _phraseIndex = (_phraseIndex + 1) % _phrases.length;
        _pauseTimer = Timer(const Duration(milliseconds: 240), () {
          if (!mounted || _activeErrorText != null) return;
          _startTyping();
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasError = _activeErrorText != null;
    final shownError = hasError
        ? _activeErrorText!.characters.take(_errorCharCount).toString()
        : "";

    final current = _phrases[_phraseIndex % _phrases.length];
    final shownText = current.characters.take(_charCount).toString();
    final isTyping = !_isDeleting && _charCount < current.characters.length;
    final showNormalCaret = isTyping || (_isDeleting && _charCount > 0);

    final bubbleBg = widget.isDark
        ? const Color(0xFF111827).withValues(alpha: 0.92)
        : const Color(0xFFEAF0F9).withValues(alpha: 0.95);

    return AnimatedBuilder(
      animation: widget.moodAnimation,
      builder: (context, _) {
        final isSad = hasError || widget.moodAnimation.value > 0.45;
        final borderColor = (isSad ? const Color(0xFFF43F5E) : widget.accent)
            .withValues(alpha: widget.isDark ? 0.34 : 0.24);

        return GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            if (hasError) return;
            if (_charCount > 0) {
              _startDeleting();
            } else {
              _phraseIndex = (_phraseIndex + 1) % _phrases.length;
              _startTyping();
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            constraints: const BoxConstraints(maxWidth: 240, minHeight: 34),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            decoration: BoxDecoration(
              color: bubbleBg,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomRight: Radius.circular(16),
                bottomLeft: Radius.circular(5),
              ),
              border: Border.all(color: borderColor, width: 1.0),
              boxShadow: [
                BoxShadow(
                  color: Colors.black
                      .withValues(alpha: widget.isDark ? 0.18 : 0.04),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerLeft,
              child: hasError
                  ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (shownError.isNotEmpty)
                    Flexible(
                      child: Text(
                        shownError,
                        maxLines: 2,
                        softWrap: !_isErrorDeleting,
                        overflow: TextOverflow.clip,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFF43F5E),
                        ),
                      ),
                    ),
                  if (_isErrorDeleting)
                    _buildCaret(const Color(0xFFF43F5E)),
                ],
              )
                  : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (shownText.isNotEmpty)
                    Flexible(
                      child: Text(
                        shownText,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.clip,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: widget.isDark
                              ? Colors.white.withValues(alpha: 0.90)
                              : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  if (showNormalCaret) _buildCaret(widget.accent),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
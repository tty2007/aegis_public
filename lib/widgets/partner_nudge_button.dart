import 'dart:async';
import 'package:flutter/material.dart';
import '../core/space_relation_theme.dart';
import '../services/auth_space_service.dart';
import '../services/haptic_engine.dart';
import '../services/inbox_service.dart';
import 'golden_toast.dart';

class PartnerNudgeButton extends StatefulWidget {
  final String myRole;
  final Future<void> Function() onSendNudge;

  const PartnerNudgeButton({
    super.key,
    required this.myRole,
    required this.onSendNudge,
  });

  @override
  State<PartnerNudgeButton> createState() => _PartnerNudgeButtonState();
}

class _PartnerNudgeButtonState extends State<PartnerNudgeButton>
    with TickerProviderStateMixin {
  AnimationController? _pulseCtrl;
  DateTime _lastSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  AnimationController get _safePulseCtrl {
    return _pulseCtrl ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
  }

  @override
  void initState() {
    super.initState();
    _safePulseCtrl;
  }

  @override
  void dispose() {
    _pulseCtrl?.dispose();
    super.dispose();
  }

  void _handleTap(SpaceRelationTheme relTheme) {
    final now = DateTime.now();
    if (now.difference(_lastSentAt).inMilliseconds < 1200) return;
    _lastSentAt = now;

    // 1. 触觉反馈 + 按钮回弹动画 + 提醒弹窗零延迟同步触发
    unawaited(HapticEngine.instance.lightTap());
    final ctrl = _safePulseCtrl;
    unawaited(ctrl.forward(from: 0.0).then((_) {
      if (mounted) ctrl.reverse();
    }));

    final partnerName = AuthSpaceService.instance.partnerNickname ?? "搭档";
    final title = relTheme.formatSendTitle(partnerName);
    final body = relTheme.formatSendBody(partnerName);

    showGoldenToast(
      context,
      title,
      body,
      direction: ToastDirection.sent,
    );

    unawaited(InboxService.instance.addMessage(
      type: InboxType.nudge,
      title: title,
      body: body,
      isSent: true,
    ));
    // 2. 云端信号后台异步发送，不阻塞界面交互
    unawaited(() async {
      try {
        await widget.onSendNudge();
      } on StateError catch (e) {
        if (e.message == "session_expired") return;
        if (mounted) {
          showGoldenToast(context, "轻敲发送失败", "网络波动，请稍后再试");
        }
      } catch (_) {
        if (mounted) {
          showGoldenToast(context, "轻敲发送失败", "网络波动，请稍后再试");
        }
      }
    }());
  }

  @override
  Widget build(BuildContext context) {
    final pulseCtrl = _safePulseCtrl;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListenableBuilder(
      listenable: AuthSpaceService.instance,
      builder: (context, _) {
        final relTheme = SpaceRelationTheme.fromType(
          AuthSpaceService.instance.relationType,
        );
        final partnerName = AuthSpaceService.instance.partnerNickname ?? "搭档";
        final primary = relTheme.resolvePrimary(isDark);
        final secondary = relTheme.resolveSecondary(isDark);

        final baseSurface = isDark ? const Color(0xFF1E293B) : Colors.white;
        final bgStart = Color.alphaBlend(
          primary.withValues(alpha: isDark ? 0.24 : 0.13),
          baseSurface,
        );
        final bgEnd = Color.alphaBlend(
          secondary.withValues(alpha: isDark ? 0.14 : 0.06),
          baseSurface,
        );

        return Tooltip(
          message: "${relTheme.buttonLabel}$partnerName",
          child: AnimatedBuilder(
            animation: pulseCtrl,
            builder: (context, child) {
              final scale = 1.0 - (pulseCtrl.value * 0.12);
              return Transform.scale(scale: scale, child: child);
            },
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _handleTap(relTheme),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOutCubic,
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [bgStart, bgEnd],
                    ),
                    border: Border.all(
                      color: primary.withValues(alpha: isDark ? 0.65 : 0.45),
                      width: 1.25,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: primary.withValues(alpha: isDark ? 0.24 : 0.16),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Icon(
                      Icons.waving_hand_rounded,
                      size: 16.5,
                      color: primary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
import 'dart:async';
import 'package:flutter/material.dart';
import '../services/haptic_engine.dart';
import 'golden_toast.dart';
import '../services/auth_space_service.dart';

class PartnerNudgeButton extends StatefulWidget {
  final String myRole;
  final Future<void> Function()? onSendNudge;

  const PartnerNudgeButton({
    super.key,
    required this.myRole,
    this.onSendNudge,
  });

  @override
  State<PartnerNudgeButton> createState() => _PartnerNudgeButtonState();
}

class _PartnerNudgeButtonState extends State<PartnerNudgeButton>
    with SingleTickerProviderStateMixin {
  DateTime _lastSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  late final AnimationController _beatCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );

  String get _partnerName {
    final raw = (AuthSpaceService.instance.partnerNickname ?? "").trim();
    return raw.isNotEmpty ? raw : "搭档";
  }

  @override
  void dispose() {
    _beatCtrl.dispose();
    super.dispose();
  }

  void _sendNudge() {
    final now = DateTime.now();
    // 450ms 短节流：既允许快速连续轻敲，又避免单次双震波形打架
    if (now.difference(_lastSentAt).inMilliseconds < 450) return;
    _lastSentAt = now;

    // 1. 立即同步触发动画与天青蓝发出提示，零延迟反馈
    _beatCtrl.forward(from: 0.0).then((_) {
      if (mounted) _beatCtrl.reverse();
    });
    showGoldenToast(
      context,
      "已轻敲$_partnerName",
      "已向对方发送震动提醒",
      direction: ToastDirection.sent,
    );

    // 2. 后台并行触发马达震动与云端发送，不阻塞 UI
    unawaited(HapticEngine.instance.heartbeatNudge());
    if (widget.onSendNudge != null) {
      unawaited(widget.onSendNudge!());
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);

    return ListenableBuilder(
      listenable: AuthSpaceService.instance,
      builder: (context, _) {
        // 未绑定搭档时自动隐藏，不占用顶栏空间
        if (!AuthSpaceService.instance.hasPartner) {
          return const SizedBox.shrink();
        }

        return Tooltip(
          message: "轻敲$_partnerName",
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _sendNudge,
            child: AnimatedBuilder(
              animation: _beatCtrl,
              builder: (context, child) {
                final scale = 1.0 + _beatCtrl.value * 0.18;
                return Transform.scale(
                  scale: scale,
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: accent.withValues(alpha: isDark ? 0.16 : 0.09),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.36),
                        width: 0.9,
                      ),
                    ),
                    child: Icon(
                      Icons.waving_hand_rounded,
                      size: 16,
                      color: accent,
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}
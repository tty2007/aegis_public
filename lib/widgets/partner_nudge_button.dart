import 'dart:async';
import 'package:flutter/material.dart';
import '../services/haptic_engine.dart';
import 'golden_toast.dart';

class PartnerNudgeButton extends StatefulWidget {
  final String myRole; // "tong" 或 "ning"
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

  String get _partnerName => widget.myRole == "tong" ? "成员B" : "成员A";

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

    // 1. 立即同步触发动画与提示，零延迟反馈
    _beatCtrl.forward(from: 0.0).then((_) {
      if (mounted) _beatCtrl.reverse();
    });
    showGoldenToast(context, "已轻敲$_partnerName", "专属心跳震动已发送");

    // 2. 后台并行触发马达震动与云端发送，不阻塞 UI
    unawaited(HapticEngine.instance.heartbeatNudge());
    if (widget.onSendNudge != null) {
      unawaited(widget.onSendNudge!());
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const rose = Color(0xFFF43F5E);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _sendNudge,
      child: AnimatedBuilder(
        animation: _beatCtrl,
        builder: (context, child) {
          final scale = 1.0 + _beatCtrl.value * 0.16;
          return Transform.scale(
            scale: scale,
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                color: rose.withValues(alpha: isDark ? 0.14 : 0.08),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: rose.withValues(alpha: 0.34),
                  width: 0.9,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.favorite_rounded, size: 15, color: rose),
                  const SizedBox(width: 5),
                  Text(
                    "轻敲$_partnerName",
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? const Color(0xFFFDA4AF) : const Color(0xFFE11D48),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
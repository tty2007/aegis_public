import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/constants.dart';
import '../services/auth_space_service.dart';
import 'golden_toast.dart';
import 'space_relation_selector.dart';

Future<void> showSpacePairingSheet(
    BuildContext context, {
      Future<void> Function()? onSyncNow,
    }) {
  HapticFeedback.selectionClick();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _SpacePairingSheet(onSyncNow: onSyncNow),
  );
}

class _SpacePairingSheet extends StatefulWidget {
  final Future<void> Function()? onSyncNow;
  const _SpacePairingSheet({this.onSyncNow});

  @override
  State<_SpacePairingSheet> createState() => _SpacePairingSheetState();
}

class _SpacePairingSheetState extends State<_SpacePairingSheet> {
  final TextEditingController _codeCtrl = TextEditingController();
  bool _joining = false;
  bool _leaving = false;

  bool? _isPartnerOnline;
  DateTime? _partnerLastActiveAt;
  Timer? _presenceTimer;

  // 适配 60 秒心跳周期：2 个心跳周期（120s）+ 20s 网络/轮询容差
  static const int _onlineThresholdSeconds = 140;

  @override
  void initState() {
    super.initState();
    unawaited(_checkPartnerPresence());
    _presenceTimer = Timer.periodic(
      const Duration(seconds: 10),
          (_) => _checkPartnerPresence(),
    );
  }

  @override
  void dispose() {
    _presenceTimer?.cancel();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkPartnerPresence() async {
    final auth = AuthSpaceService.instance;
    if (!auth.hasPartner ||
        auth.spaceId == null ||
        auth.partnerId == null ||
        auth.accessToken == null) {
      if (mounted && _isPartnerOnline != null) {
        setState(() {
          _isPartnerOnline = null;
          _partnerLastActiveAt = null;
        });
      }
      return;
    }

    try {
      final dio = Dio(BaseOptions(
        baseUrl: "${AppConstants.supabaseUrl}/rest/v1",
        connectTimeout: const Duration(seconds: 6),
        headers: {
          "apikey": AppConstants.supabaseAnonKey,
          "Authorization": "Bearer ${auth.accessToken}",
        },
      ));

      final resp = await dio.get(
        "/items",
        queryParameters: {
          "space_id": "eq.${auth.spaceId}",
          "owner_id": "eq.${auth.partnerId}",
          "select": "updated_at",
          "order": "updated_at.desc",
          "limit": 1,
        },
      );

      final list = resp.data is List ? resp.data as List : const [];
      DateTime? latest;
      if (list.isNotEmpty && list.first is Map) {
        final raw = (list.first as Map)["updated_at"];
        if (raw is String) {
          latest = DateTime.tryParse(raw)?.toLocal();
        } else if (raw is num && raw > 0) {
          latest = DateTime.fromMillisecondsSinceEpoch((raw * 1000).round());
        }
      }

      final online = latest != null &&
          DateTime.now().difference(latest).inSeconds.abs() <=
              _onlineThresholdSeconds;

      if (mounted) {
        setState(() {
          _isPartnerOnline = online;
          _partnerLastActiveAt = latest;
        });
      }
    } catch (_) {}
  }

  String _formatLastSeen(DateTime? dt) {
    if (dt == null) return "离线 · 暂无近期活动";
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds.abs() <= _onlineThresholdSeconds) {
      return "在线 · 实时同步中";
    }
    final mins = diff.inMinutes < 3 ? 3 : diff.inMinutes;
    if (mins < 60) return "离线 · $mins 分钟前活跃";
    if (diff.inHours < 24) return "离线 · ${diff.inHours} 小时前活跃";
    return "离线 · ${diff.inDays} 天前活跃";
  }

  Future<void> _editPartnerRemark(AuthSpaceService auth) async {
    final ctrl = TextEditingController(text: auth.partnerRemark ?? "");
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("设置搭档专属备注"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 12,
              decoration: InputDecoration(
                hintText: "留空则显示对方原昵称（${auth.rawPartnerNickname ?? '搭档'}）",
                border: const OutlineInputBorder(),
                counterText: "",
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              "备注仅保存在你的本机，不会同步修改对方资料。",
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          if ((auth.partnerRemark ?? "").isNotEmpty)
            TextButton(
              onPressed: () {
                ctrl.clear();
                Navigator.pop(ctx, true);
              },
              child: const Text("清除备注",
                  style: TextStyle(color: Colors.redAccent)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("取消"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("确定"),
          ),
        ],
      ),
    );

    final remark = ctrl.text.trim();
    Future.delayed(const Duration(milliseconds: 250), ctrl.dispose);
    if (saved != true) return;

    await auth.setPartnerRemark(remark);
    if (mounted) {
      showGoldenToast(
        context,
        remark.isEmpty ? "已恢复原昵称" : "专属备注已保存",
        remark.isEmpty
            ? "当前显示为「${auth.rawPartnerNickname ?? '搭档'}」"
            : "仅对你显示为「$remark」",
      );
    }
  }

  Future<void> _copyPassphrase(AuthSpaceService auth) async {
    HapticFeedback.lightImpact();
    await Clipboard.setData(ClipboardData(text: auth.buildSharePassphrase()));
    if (mounted) {
      showGoldenToast(context, "配对口令已复制", "发送给搭档，对方复制后打开 App 即可自动识别");
    }
  }

  Future<void> _handleJoin(AuthSpaceService auth) async {
    final code = _codeCtrl.text.trim().toUpperCase();
    if (code.length != 6) {
      showGoldenToast(context, "邀请码格式有误", "请输入完整的 6 位字母或数字邀请码");
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _joining = true);
    try {
      await auth.joinSpaceByCode(code);
      _codeCtrl.clear();
      unawaited(_checkPartnerPresence());
      if (widget.onSyncNow != null) {
        unawaited(widget.onSyncNow!());
      }
      if (mounted) {
        showGoldenToast(
          context,
          "绑定二人空间成功",
          "已与「${auth.partnerNickname ?? '搭档'}」开启实时同步",
        );
      }
    } catch (e) {
      if (mounted) {
        showGoldenToast(
            context, "加入失败", e.toString().replaceFirst("Exception: ", ""));
      }
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  Future<void> _handleLeave(AuthSpaceService auth) async {
    final partnerName = auth.partnerNickname ?? "搭档";
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("退出二人空间"),
        content: Text(
          "退出后将与「$partnerName」解除双人同步，你的个人待办与日程会完整保留并迁入新的独立空间。",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("取消"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("确认退出"),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _leaving = true);
    try {
      await auth.leaveDualSpace();
      if (widget.onSyncNow != null) {
        unawaited(widget.onSyncNow!());
      }
      if (mounted) {
        setState(() {
          _isPartnerOnline = null;
          _partnerLastActiveAt = null;
        });
        showGoldenToast(context, "已退出二人空间", "已为你切换回独立个人空间");
      }
    } catch (e) {
      if (mounted) {
        showGoldenToast(
            context, "退出失败", e.toString().replaceFirst("Exception: ", ""));
      }
    } finally {
      if (mounted) setState(() => _leaving = false);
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
    final subTextColor =
    (isDark ? Colors.white : const Color(0xFF0F172A)).withValues(alpha: 0.55);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return ListenableBuilder(
      listenable: AuthSpaceService.instance,
      builder: (context, _) {
        final auth = AuthSpaceService.instance;
        final online = _isPartnerOnline == true;

        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.84,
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
              // 顶部拖拽指示条
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              // 弹窗标题栏
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                child: Row(
                  children: [
                    Icon(Icons.cloud_sync_rounded, color: accent, size: 21),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        "云端空间与配对",
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.bold,
                        ),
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
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (auth.hasPartner) ...[
                        // 已绑定搭档状态卡片
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(7),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(Icons.people_alt_rounded,
                                        size: 18, color: accent),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          "已绑定搭档：${auth.partnerNickname}",
                                          style: const TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if ((auth.partnerRemark ?? "")
                                            .isNotEmpty)
                                          Text(
                                            "对方云端昵称：${auth.rawPartnerNickname}",
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: subTextColor,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => _editPartnerRemark(auth),
                                    child: Text(
                                      (auth.partnerRemark ?? "").isEmpty
                                          ? "设备注"
                                          : "改备注",
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: accent,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 20),
                              // 搭档在线状态行（修正中文字体行高垂直居中）
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Text(
                                    "搭档状态",
                                    style: TextStyle(
                                      fontSize: 13,
                                      height: 1.1,
                                      leadingDistribution:
                                      TextLeadingDistribution.even,
                                      color: subTextColor,
                                    ),
                                  ),
                                  const Spacer(),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: (online
                                          ? const Color(0xFF10B981)
                                          : Colors.grey)
                                          .withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                      CrossAxisAlignment.center,
                                      children: [
                                        Icon(
                                          Icons.circle,
                                          size: 7.5,
                                          color: online
                                              ? const Color(0xFF10B981)
                                              : Colors.grey,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          _isPartnerOnline == null
                                              ? "检测中..."
                                              : _formatLastSeen(
                                              _partnerLastActiveAt),
                                          style: TextStyle(
                                            fontSize: 12,
                                            height: 1.1,
                                            leadingDistribution:
                                            TextLeadingDistribution.even,
                                            fontWeight: FontWeight.w600,
                                            color: online
                                                ? const Color(0xFF10B981)
                                                : subTextColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 20),
                              const SpaceRelationSelector(),
                              const Divider(height: 20),
                              Row(
                                children: [
                                  Text(
                                    "当前空间码",
                                    style: TextStyle(
                                      fontSize: 13,
                                      height: 1.1,
                                      leadingDistribution:
                                      TextLeadingDistribution.even,
                                      color: subTextColor,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    auth.inviteCode ?? "------",
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 2.0,
                                      color: accent,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  IconButton(
                                    tooltip: "复制空间口令",
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(Icons.copy_rounded,
                                        size: 16, color: accent),
                                    onPressed: () => _copyPassphrase(auth),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 44,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.redAccent,
                              side: BorderSide(
                                color: Colors.redAccent.withValues(alpha: 0.4),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed:
                            _leaving ? null : () => _handleLeave(auth),
                            icon: _leaving
                                ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.redAccent,
                              ),
                            )
                                : const Icon(Icons.link_off_rounded, size: 17),
                            label: Text(_leaving ? "正在退出..." : "退出二人空间"),
                          ),
                        ),
                      ] else ...[
                        // 未绑定状态 A：分享我的邀请码
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                "邀请搭档加入我的空间",
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                "复制口令发给对方，对方打开 App 即可一键绑定",
                                style: TextStyle(
                                    fontSize: 12, color: subTextColor),
                              ),
                              const SizedBox(height: 12),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: accent.withValues(alpha: 0.25),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        auth.inviteCode ?? "------",
                                        style: TextStyle(
                                          fontSize: 21,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 3.5,
                                          color: accent,
                                        ),
                                      ),
                                    ),
                                    FilledButton.icon(
                                      onPressed: () => _copyPassphrase(auth),
                                      icon: const Icon(Icons.copy_rounded,
                                          size: 15),
                                      label: const Text("复制口令"),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // 未绑定状态 B：输入对方邀请码加入
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                "输入对方的 8 位邀请码",
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _codeCtrl,
                                      maxLength: 6,
                                      textCapitalization:
                                      TextCapitalization.characters,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 2.5,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: "例如 ABCDEFGH",
                                        counterText: "",
                                        isDense: true,
                                        contentPadding:
                                        const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 11),
                                        border: OutlineInputBorder(
                                          borderRadius:
                                          BorderRadius.circular(10),
                                        ),
                                      ),
                                      onSubmitted: (_) => _handleJoin(auth),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  FilledButton(
                                    onPressed: _joining
                                        ? null
                                        : () => _handleJoin(auth),
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 18, vertical: 12),
                                      shape: RoundedRectangleBorder(
                                        borderRadius:
                                        BorderRadius.circular(10),
                                      ),
                                    ),
                                    child: _joining
                                        ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                        : const Text("绑定加入"),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
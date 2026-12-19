import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_settings.dart';

class StatusPreset {
  final String code;
  final String emoji;
  final String label;
  const StatusPreset(this.code, this.emoji, this.label);
}

class StatusCategory {
  final String title;
  final List<StatusPreset> items;
  const StatusCategory(this.title, this.items);
}

const List<StatusCategory> kWechatStatusCategories = [
  StatusCategory("心情想法", [
    StatusPreset("happy", "🥳", "美滋滋"),
    StatusPreset("crack", "🤯", "裂开"),
    StatusPreset("luck", "🍀", "求锦鲤"),
    StatusPreset("sun", "🌤️", "等天晴"),
    StatusPreset("tired", "😮‍💨", "疲惫"),
    StatusPreset("daze", "😶", "发呆"),
    StatusPreset("rush", "🔥", "冲"),
    StatusPreset("emo", "🌧️", "emo"),
    StatusPreset("think", "💭", "胡思乱想"),
    StatusPreset("energy", "⚡", "元气满满"),
  ]),
  StatusCategory("工作学习", [
    StatusPreset("move_brick", "🧱", "搬砖"),
    StatusPreset("study", "📚", "沉浸学习"),
    StatusPreset("busy", "💼", "忙"),
    StatusPreset("fish", "🐟", "摸鱼"),
    StatusPreset("ddl", "⏳", "赶DDL"),
    StatusPreset("go_home", "🏠", "飞奔回家"),
    StatusPreset("dnd", "🌙", "勿扰模式"),
    StatusPreset("focus", "💻", "专心中"),
  ]),
  StatusCategory("活动", [
    StatusPreset("hangout", "🎉", "浪"),
    StatusPreset("checkin", "✅", "打卡"),
    StatusPreset("sport", "🏃", "运动"),
    StatusPreset("coffee", "☕", "喝咖啡"),
    StatusPreset("milktea", "🧋", "喝奶茶"),
    StatusPreset("meal", "🍚", "干饭"),
    StatusPreset("miss", "💌", "想你了"),
    StatusPreset("selfie", "📷", "自拍"),
  ]),
  StatusCategory("休息", [
    StatusPreset("retreat", "🧘", "闭关"),
    StatusPreset("home", "🛋️", "宅"),
    StatusPreset("sleep", "😴", "睡觉"),
    StatusPreset("cat", "🐱", "吸猫"),
    StatusPreset("dog", "🐶", "遛狗"),
    StatusPreset("game", "🎮", "玩游戏"),
    StatusPreset("music", "🎧", "听歌"),
  ]),
];

StatusPreset _findPreset(String? code) {
  for (final cat in kWechatStatusCategories) {
    for (final item in cat.items) {
      if (item.code == code) return item;
    }
  }
  return kWechatStatusCategories.first.items.first;
}

int get _totalStatusCount =>
    kWechatStatusCategories.fold<int>(0, (sum, c) => sum + c.items.length);

/// 仿微信入口：全屏「设个状态」网格 -> 选中后滑入「说点什么」编辑页
Future<void> showWechatStatusFlow(
    BuildContext context,
    AppSettings settings, {
      bool startInComposer = false,
    }) {
  HapticFeedback.selectionClick();
  return Navigator.of(context).push<void>(
    PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 240),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (_, __, ___) => _WechatStatusPage(
        settings: settings,
        startInComposer: startInComposer,
      ),
      transitionsBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.05),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    ),
  );
}

/// 兼容旧调用名
Future<void> showStatusPickerSheet(
    BuildContext context,
    AppSettings settings,
    ) =>
    showWechatStatusFlow(context, settings);

/// 仿微信已设状态点击「···」弹出的操作菜单
Future<void> showStatusActionSheet(
    BuildContext context,
    AppSettings settings,
    ) {
  HapticFeedback.selectionClick();
  final cur = settings.myStatus;
  if (cur == null) {
    return showWechatStatusFlow(context, settings);
  }
  final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
  final remainHours =
  ((cur.expiresAt - nowSec) / 3600.0).ceil().clamp(1, 24);
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
  final dividerColor =
  (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08);

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => SafeArea(
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _actionItem(
              ctx,
              title: "设个新状态",
              onTap: () {
                Navigator.pop(ctx);
                showWechatStatusFlow(context, settings);
              },
            ),
            Divider(height: 1, thickness: 0.6, color: dividerColor),
            _actionItem(
              ctx,
              title: "修改状态",
              onTap: () {
                Navigator.pop(ctx);
                showWechatStatusFlow(
                  context,
                  settings,
                  startInComposer: true,
                );
              },
            ),
            Divider(height: 1, thickness: 0.6, color: dividerColor),
            _actionItem(
              ctx,
              title: "结束状态",
              subtitle: "$remainHours小时后将自动结束",
              onTap: () async {
                Navigator.pop(ctx);
                await settings.setMyStatus(null);
              },
            ),
            Container(height: 8, color: dividerColor),
            _actionItem(
              ctx,
              title: "取消",
              onTap: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    ),
  );
}

Widget _actionItem(
    BuildContext context, {
      required String title,
      String? subtitle,
      required VoidCallback onTap,
    }) {
  return InkWell(
    onTap: onTap,
    child: Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(vertical: subtitle != null ? 12 : 16),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 3),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey.withValues(alpha: 0.85),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class _WechatStatusPage extends StatefulWidget {
  final AppSettings settings;
  final bool startInComposer;
  const _WechatStatusPage({
    required this.settings,
    this.startInComposer = false,
  });

  @override
  State<_WechatStatusPage> createState() => _WechatStatusPageState();
}

class _WechatStatusPageState extends State<_WechatStatusPage>
    with SingleTickerProviderStateMixin {
  late bool _inComposer;
  late StatusPreset _selected;
  late final TextEditingController _textCtrl;
  late final AnimationController _gridAnimCtrl;
  int _durationHours = 24;

  // 单控制器总时长：控制所有 emoji 依次弹起并落下的波浪节奏
  static const Duration _gridAnimDuration = Duration(milliseconds: 1200);

  @override
  void initState() {
    super.initState();
    final cur = widget.settings.myStatus;
    _inComposer = widget.startInComposer && cur != null;
    _selected = _findPreset(cur?.code);
    _textCtrl = TextEditingController(text: cur?.text ?? "");

    _gridAnimCtrl = AnimationController(
      vsync: this,
      duration: _gridAnimDuration,
    );

    if (!_inComposer) {
      // 等页面过渡启动一帧后再触发，波浪弹起动画更完整可见
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _gridAnimCtrl.forward(from: 0.0);
      });
    } else {
      _gridAnimCtrl.value = 1.0;
    }
  }

  @override
  void dispose() {
    _gridAnimCtrl.dispose();
    _textCtrl.dispose();
    super.dispose();
  }

  void _backToPicker() {
    setState(() => _inComposer = false);
    _gridAnimCtrl.forward(from: 0.0);
  }

  Future<void> _submit() async {
    HapticFeedback.lightImpact();
    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final status = UserStatus(
      code: _selected.code,
      emoji: _selected.emoji,
      label: _selected.label,
      text: _textCtrl.text.trim(),
      updatedAt: nowSec,
      expiresAt: nowSec + _durationHours * 3600.0,
    );
    await widget.settings.setMyStatus(status);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF111216),
      resizeToAvoidBottomInset: true,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.85),
            radius: 1.1,
            colors: [
              const Color(0xFF0284C7).withValues(alpha: 0.14),
              const Color(0xFF111216),
            ],
          ),
        ),
        child: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 240),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: _inComposer ? _buildComposer() : _buildPicker(),
          ),
        ),
      ),
    );
  }

  /// 第一步：分类状态网格（带逐个弹起落位动画）
  Widget _buildPicker() {
    final cur = widget.settings.myStatus;
    final total = _totalStatusCount;
    int globalIdx = 0;

    return Column(
      key: const ValueKey("picker"),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
          child: Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(
                  Icons.close_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const Expanded(
                child: Column(
                  children: [
                    Text(
                      "设个状态",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      "搭档24小时内可见 · 静默更新不打扰",
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 48),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 30),
            children: [
              if (cur != null) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 14),
                  child: Row(
                    children: [
                      const Text(
                        "当前状态",
                        style: TextStyle(color: Colors.white54, fontSize: 12.5),
                      ),
                      const SizedBox(width: 10),
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _selected = _findPreset(cur.code);
                          _textCtrl.text = cur.text;
                          setState(() => _inComposer = true);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF38BDF8)
                                .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: const Color(0xFF38BDF8)
                                  .withValues(alpha: 0.38),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                "${cur.emoji} ${cur.label}",
                                style: const TextStyle(
                                  color: Color(0xFFE0F2FE),
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 2),
                              const Icon(
                                Icons.chevron_right_rounded,
                                size: 14,
                                color: Color(0xFF7DD3FC),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              for (final cat in kWechatStatusCategories) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 4, top: 8, bottom: 9),
                  child: Text(
                    cat.title,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(10, 14, 10, 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1C1E24).withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.07),
                      width: 0.8,
                    ),
                  ),
                  child: GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                    const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 5,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 4,
                      childAspectRatio: 0.82,
                    ),
                    itemCount: cat.items.length,
                    itemBuilder: (_, idx) {
                      final item = cat.items[idx];
                      final myGlobalIdx = globalIdx++;
                      final isCurrent = cur?.code == item.code;

                      return _PopEmojiTile(
                        item: item,
                        index: myGlobalIdx,
                        total: total,
                        isCurrent: isCurrent,
                        controller: _gridAnimCtrl,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _selected = item;
                            _inComposer = true;
                          });
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 第二步：微信风「说点什么…」编辑页
  Widget _buildComposer() {
    return Column(
      key: const ValueKey("composer"),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 16, 4),
          child: Row(
            children: [
              IconButton(
                onPressed: _backToPicker,
                icon: const Icon(
                  Icons.close_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 2),
              GestureDetector(
                onTap: _backToPicker,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _selected.emoji,
                        style: const TextStyle(fontSize: 16),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _selected.label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: Colors.white70,
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const Spacer(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: TextField(
            controller: _textCtrl,
            autofocus: true,
            maxLength: 20,
            maxLines: 2,
            minLines: 1,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 23,
              fontWeight: FontWeight.w600,
              height: 1.38,
            ),
            cursorColor: const Color(0xFF07C160),
            decoration: const InputDecoration(
              hintText: "说点什么...",
              hintStyle: TextStyle(color: Colors.white30, fontSize: 23),
              border: InputBorder.none,
              counterStyle: TextStyle(color: Colors.white38, fontSize: 12),
            ),
          ),
        ),
        const Spacer(flex: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
          child: Row(
            children: [
              for (final h in const [2, 8, 24])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _durationHours = h);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _durationHours == h
                            ? Colors.white.withValues(alpha: 0.22)
                            : Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: _durationHours == h
                              ? Colors.white.withValues(alpha: 0.3)
                              : Colors.transparent,
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        "$h小时",
                        style: TextStyle(
                          color: _durationHours == h
                              ? Colors.white
                              : Colors.white60,
                          fontSize: 12.5,
                          fontWeight: _durationHours == h
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                ),
              const Spacer(),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF07C160),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 11,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: _submit,
                child: const Text(
                  "就这样",
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 单个 emoji 瓷砖：依次快速弹起、微微倾斜放大、再回落轻盈落位
class _PopEmojiTile extends StatefulWidget {
  final StatusPreset item;
  final int index;
  final int total;
  final bool isCurrent;
  final AnimationController controller;
  final VoidCallback onTap;

  const _PopEmojiTile({
    required this.item,
    required this.index,
    required this.total,
    required this.isCurrent,
    required this.controller,
    required this.onTap,
  });

  @override
  State<_PopEmojiTile> createState() => _PopEmojiTileState();
}

class _PopEmojiTileState extends State<_PopEmojiTile> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    // 单个图标的动画区间占总时长的 28%，其余 72% 用于波浪式错峰
    const double window = 0.28;
    final double start =
        (widget.index / widget.total.clamp(1, 999)) * (1.0 - window);
    final double end = (start + window).clamp(0.0, 1.0);
    final double tiltDir = widget.index.isEven ? 1.0 : -1.0;

    final tileContent = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.84 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.isCurrent
                    ? const Color(0xFF38BDF8).withValues(alpha: 0.20)
                    : Colors.white.withValues(alpha: 0.06),
                border: widget.isCurrent
                    ? Border.all(
                  color: const Color(0xFF38BDF8).withValues(alpha: 0.65),
                  width: 1.2,
                )
                    : null,
              ),
              child: Text(
                widget.item.emoji,
                style: const TextStyle(fontSize: 23),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              widget.item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: widget.isCurrent
                    ? const Color(0xFF7DD3FC)
                    : Colors.white.withValues(alpha: 0.88),
                fontSize: 11,
                fontWeight:
                widget.isCurrent ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );

    return AnimatedBuilder(
      animation: widget.controller,
      child: tileContent,
      builder: (context, child) {
        final rawT = widget.controller.value;
        final double t = ((rawT - start) / (end - start)).clamp(0.0, 1.0);

        if (t == 0.0) {
          return Opacity(opacity: 0.0, child: child);
        }
        if (t == 1.0) {
          return child!;
        }

        // 1. 透明度迅速拉满
        final double opacity = (t / 0.32).clamp(0.0, 1.0);

        // 2. 纵向位移：从 +22 快速弹起到 -11，再回落至 +2.5，最后稳稳落回 0
        final double dy;
        if (t < 0.46) {
          final p = Curves.easeOutCubic.transform(t / 0.46);
          dy = 22.0 + (-11.0 - 22.0) * p;
        } else if (t < 0.78) {
          final p = Curves.easeInOut.transform((t - 0.46) / 0.32);
          dy = -11.0 + (2.5 - (-11.0)) * p;
        } else {
          final p = Curves.easeOut.transform((t - 0.78) / 0.22);
          dy = 2.5 * (1.0 - p);
        }

        // 3. 缩放：0.30 -> 1.24 -> 0.94 -> 1.0
        final double scale;
        if (t < 0.46) {
          final p = Curves.easeOutCubic.transform(t / 0.46);
          scale = 0.30 + (1.24 - 0.30) * p;
        } else if (t < 0.78) {
          final p = Curves.easeInOut.transform((t - 0.46) / 0.32);
          scale = 1.24 + (0.94 - 1.24) * p;
        } else {
          final p = Curves.easeOut.transform((t - 0.78) / 0.22);
          scale = 0.94 + (1.0 - 0.94) * p;
        }

        // 4. 轻微左右俏皮摆动，增强“活过来”的灵动感
        final double angle;
        if (t < 0.5) {
          angle = (0.14 * tiltDir) * (1.0 - t / 0.5) + (-0.06 * tiltDir) * (t / 0.5);
        } else {
          angle = (-0.06 * tiltDir) * (1.0 - (t - 0.5) / 0.5);
        }

        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform.rotate(
              angle: angle,
              child: Transform.scale(
                scale: scale,
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}
/// 点击搭档状态胶囊时弹出的轻量详情卡（完整展示自定义文案与时间）
Future<void> showPartnerStatusDetailSheet(
    BuildContext context,
    UserStatus status, {
      String partnerName = "搭档",
    }) {
  HapticFeedback.selectionClick();
  final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
  final elapsedMins = ((nowSec - status.updatedAt) / 60.0).floor();
  final updatedText = elapsedMins < 1
      ? "刚刚更新"
      : elapsedMins < 60
      ? "$elapsedMins分钟前更新"
      : "${(elapsedMins / 60).floor()}小时前更新";
  final remainHours =
  ((status.expiresAt - nowSec) / 3600.0).ceil().clamp(1, 24);
  final hasText = status.text.trim().isNotEmpty;

  final isDark = Theme.of(context).brightness == Brightness.dark;
  final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
  final subColor = isDark ? Colors.white60 : Colors.black54;

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => SafeArea(
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  "$partnerName的当前状态",
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: subColor,
                  ),
                ),
                const Spacer(),
                Text(
                  "$updatedText · 还剩$remainHours小时",
                  style: TextStyle(fontSize: 12, color: subColor),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDark
                        ? const Color(0xFF3B1D2A)
                        : const Color(0xFFFFF0F3),
                  ),
                  child: Text(
                    status.emoji,
                    style: const TextStyle(fontSize: 28),
                  ),
                ),
                const SizedBox(width: 14),
                Text(
                  status.label,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            if (hasText) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  status.text.trim(),
                  style: const TextStyle(
                    fontSize: 15.5,
                    height: 1.45,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
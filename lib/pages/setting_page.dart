import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_settings.dart';
import '../core/constants.dart';
import '../core/gitee_updater.dart';
import '../services/auth_space_service.dart';
import '../services/notification_service.dart';
import '../services/now_playing_service.dart';
import '../services/weather_service.dart';
import '../widgets/fluent_motion.dart';
import '../widgets/glass_card.dart';
import '../widgets/golden_toast.dart';
import '../widgets/aegis_bubble_dropdown.dart';
import '../widgets/aegis_date_time_picker.dart';
import 'package:permission_handler/permission_handler.dart';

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

  String _fmtTime(TimeOfDay t) =>
      "${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}";

  Future<void> _pickDndTime({required bool isStart}) async {
    HapticFeedback.selectionClick();
    final picked = await showAegisTimePicker(
      context,
      title: isStart ? "免打扰开始时间" : "免打扰结束时间",
      initialTime: isStart ? widget.settings.dndStart : widget.settings.dndEnd,
    );
    if (picked == null || !mounted) return;
    await widget.settings.setDndTime(isStart: isStart, time: picked);
    setState(() {});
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
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }

  Future<void> _openWeatherCityDialog() async {
    HapticFeedback.selectionClick();
    final ctrl = TextEditingController();
    List<WeatherCityOption> results = [];
    bool searching = false;
    bool hasSearched = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final accent =
              isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
          final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
          final subtleColor = textColor.withValues(alpha: 0.54);

          Future<void> doSearch() async {
            final q = ctrl.text.trim();
            if (q.isEmpty) return;
            FocusScope.of(ctx).unfocus();
            setDialogState(() {
              searching = true;
              hasSearched = true;
            });
            final list = await WeatherService.instance.searchCities(q);
            if (!ctx.mounted) return;
            setDialogState(() {
              results = list;
              searching = false;
            });
          }

          return Dialog(
            backgroundColor: isDark ? const Color(0xFF151F32) : Colors.white,
            surfaceTintColor: Colors.transparent,
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.11)
                    : Colors.black.withValues(alpha: 0.06),
              ),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 标题栏：圆角图标徽章 + 标题 + 关闭按钮
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: accent.withValues(
                              alpha: isDark ? 0.16 : 0.10,
                            ),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            Icons.location_on_rounded,
                            size: 19,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            "选择天气城市",
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: textColor,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: "关闭",
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.pop(ctx),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: subtleColor,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    // 圆角填充搜索框 + 内嵌清空按钮 + 搜索主按钮
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: ctrl,
                            textInputAction: TextInputAction.search,
                            onChanged: (_) => setDialogState(() {}),
                            onSubmitted: (_) => doSearch(),
                            style: TextStyle(fontSize: 14, color: textColor),
                            decoration: InputDecoration(
                              hintText: "输入城市名",
                              hintStyle: TextStyle(
                                fontSize: 14,
                                color: subtleColor.withValues(alpha: 0.72),
                              ),
                              isDense: true,
                              filled: true,
                              fillColor: isDark
                                  ? Colors.white.withValues(alpha: 0.06)
                                  : const Color(0xFFF1F5F9),
                              prefixIcon: Icon(
                                Icons.search_rounded,
                                size: 19,
                                color: subtleColor,
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 38,
                                minHeight: 38,
                              ),
                              suffixIcon: ctrl.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: "清空",
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 32,
                                        minHeight: 32,
                                      ),
                                      onPressed: () {
                                        ctrl.clear();
                                        setDialogState(() {
                                          results = [];
                                          hasSearched = false;
                                        });
                                      },
                                      icon: Icon(
                                        Icons.cancel_rounded,
                                        size: 16,
                                        color: subtleColor,
                                      ),
                                    ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 11,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.05),
                                  width: 0.8,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(
                                  color: accent.withValues(alpha: 0.75),
                                  width: 1.3,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 42,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor:
                                  isDark ? const Color(0xFF062033) : Colors.white,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: searching || ctrl.text.trim().isEmpty
                                ? null
                                : doSearch,
                            child: searching
                                ? SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: isDark
                                          ? const Color(0xFF062033)
                                          : Colors.white,
                                    ),
                                  )
                                : const Text(
                                    "搜索",
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (searching)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: accent,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                "正在搜索城市…",
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: subtleColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (results.isNotEmpty)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 230),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: results.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 6),
                          itemBuilder: (_, idx) {
                            final item = results[idx];
                            return Material(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.045)
                                  : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(14),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () async {
                                  Navigator.pop(ctx);
                                  final res = await WeatherService.instance
                                      .setManualCity(
                                    cityName: item.name,
                                    lat: item.lat,
                                    lon: item.lon,
                                  );
                                  if (!mounted) return;
                                  showGoldenToast(
                                    context,
                                    "已切换城市：${item.name}",
                                    res != null
                                        ? "${res.conditionText}${res.temperatureC != null ? ' · ${res.temperatureC!.round()}°C' : ''}"
                                        : "稍后将自动同步天气",
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: isDark
                                          ? Colors.white.withValues(alpha: 0.07)
                                          : Colors.black.withValues(alpha: 0.05),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 30,
                                        height: 30,
                                        decoration: BoxDecoration(
                                          color: accent.withValues(
                                            alpha: isDark ? 0.14 : 0.09,
                                          ),
                                          borderRadius:
                                              BorderRadius.circular(9),
                                        ),
                                        child: Icon(
                                          Icons.place_outlined,
                                          size: 16,
                                          color: accent,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              item.name,
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                                color: textColor,
                                              ),
                                            ),
                                            if (item.subtitle.isNotEmpty) ...[
                                              const SizedBox(height: 1),
                                              Text(
                                                item.subtitle,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: subtleColor,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        size: 18,
                                        color: subtleColor.withValues(
                                          alpha: 0.65,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      )
                    else
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.04)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.06)
                                : Colors.black.withValues(alpha: 0.04),
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              hasSearched
                                  ? Icons.search_off_rounded
                                  : Icons.info_outline_rounded,
                              size: 16,
                              color: subtleColor,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                hasSearched
                                    ? "未找到匹配城市，试试换个关键词搜索。"
                                    : "搜索并选择城市后，天气将固定使用该城市；也可以随时恢复「自动定位」。",
                                style: TextStyle(
                                  fontSize: 12,
                                  color: subtleColor,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (WeatherService.instance.hasManualCity) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: accent,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () async {
                            Navigator.pop(ctx);
                            await WeatherService.instance.clearManualCity();
                            if (!mounted) return;
                            showGoldenToast(
                              context,
                              "已恢复自动定位",
                              "将优先使用系统位置",
                            );
                          },
                          icon: const Icon(Icons.my_location_rounded, size: 15),
                          label: const Text(
                            "恢复自动定位",
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    Future.delayed(const Duration(milliseconds: 300), ctrl.dispose);
  }

  void _showPrivacyPolicySheet() {
    HapticFeedback.selectionClick();
    showAegisPrivacyPolicySheet(context);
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
        final alreadyDownloaded = await _updater.hasDownloadedApk(info);
        if (!mounted) return;
        _showUpdateDialog(info, alreadyDownloaded: alreadyDownloaded);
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

  void _showUpdateDialog(ReleaseInfo info, {bool alreadyDownloaded = false}) {
    int progress = alreadyDownloaded ? 100 : 0;
    bool downloading = false;
    bool readyToInstall = alreadyDownloaded;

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
              if (readyToInstall && !downloading) ...[
                const SizedBox(height: 12),
                Text(
                  "安装包已下载完成，点击即可直接安装",
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.grey.shade600,
                  ),
                ),
              ],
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
                child: const Text("暂不更新"),
              ),
            FilledButton(
              onPressed: downloading
                  ? null
                  : () async {
                setDlgState(() => downloading = true);
                try {
                  await _updater.downloadAndInstall(info, (p) {
                    if (ctx.mounted) {
                      setDlgState(() => progress = p);
                    }
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  if (ctx.mounted) {
                    setDlgState(() {
                      downloading = false;
                      readyToInstall = false;
                      progress = 0;
                    });
                  }
                  if (mounted) {
                    showGoldenToast(context, "更新失败", "$e");
                  }
                }
              },
              child: Text(
                downloading
                    ? (readyToInstall ? "正在启动..." : "下载中...")
                    : (readyToInstall ? "立即安装" : "立即更新"),
              ),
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
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final opened = await openAppSettings();
              if (!opened && mounted) {
                showGoldenToast(context, "无法打开系统设置", "请手动前往系统「应用信息」中配置");
              }
            },
            child: const Text("前往系统设置"),
          ),
        ],
      ),
    );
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
    double menuWidth = 148,
  }) {
    return AegisBubbleDropdown<T>(
      value: value,
      items: items,
      onChanged: onChanged,
      menuWidth: menuWidth,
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
    double menuWidth = 148,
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
            menuWidth: menuWidth,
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

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          "设置",
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([s, auth]),
        builder: (context, _) {
          final hasPartner = auth.hasPartner;
          final partnerName = (auth.partnerNickname ?? "").trim().isNotEmpty
              ? auth.partnerNickname!.trim()
              : "搭档";

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
            children: [
              // 一、待办与日程规则
              StaggeredEntrance(
                index: 0,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _groupHeader("待办与日程规则"),
                    GlassCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _dropdownRow<int>(
                            title: "待办截止提醒",
                            value: s.remindBeforeMinutes,
                            menuWidth: 162,
                            items: const [
                              DropdownMenuItem<int>(
                                  value: 0, child: Text("关闭")),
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
                            menuWidth: 162,
                            items: const [
                              DropdownMenuItem<int>(
                                  value: 0, child: Text("准时")),
                              DropdownMenuItem<int>(
                                  value: 5, child: Text("提前 5 分钟")),
                              DropdownMenuItem<int>(
                                  value: 10, child: Text("提前 10 分钟")),
                              DropdownMenuItem<int>(
                                  value: 15, child: Text("提前 15 分钟")),
                              DropdownMenuItem<int>(
                                  value: 30, child: Text("提前 30 分钟")),
                              DropdownMenuItem<int>(
                                  value: 60, child: Text("提前 1 小时")),
                              DropdownMenuItem<int>(
                                  value: 1440, child: Text("提前 1 天")),
                            ],
                            onChanged: (v) async {
                              if (v == null) return;
                              HapticFeedback.selectionClick();
                              final ok = await NotificationService.instance
                                  .requestPermissions();
                              if (!ok && context.mounted) {
                                showGoldenToast(
                                    context, "通知权限未开启", "请在系统设置中允许通知");
                              }
                              await s.setScheduleDefaultRemindMins(v);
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

              // 二、双人陪伴与互动
              StaggeredEntrance(
                index: 1,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _groupHeader("双人陪伴与互动"),
                    GlassCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _switchRow(
                            title: "顶部贴士与纪念日看板",
                            subtitle: "关闭后隐藏日常贴士，收到搭档新留言时仍会临时浮现",
                            value: s.showTipsBanner,
                            onChanged: s.setShowTipsBanner,
                          ),
                          if (hasPartner) ...[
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
                              title: "显示悬浮轻敲按钮",
                              subtitle: "关闭后隐藏页面边缘的轻敲悬浮球",
                              value: s.showNudgeFab,
                              onChanged: s.setShowNudgeFab,
                            ),
                            _StaggeredSubItems(
                              visible: s.showNudgeFab,
                              isDark: isDark,
                              items: [
                                _switchRow(
                                  title: "显示搭档状态胶囊",
                                  subtitle: "从轻敲按钮旁展开对方当前状态，点击可看详情",
                                  value: s.showPartnerStatusPill,
                                  onChanged: s.setShowPartnerStatusPill,
                                ),
                                _switchRow(
                                  title: "轻敲震动反馈",
                                  subtitle: "收到搭档轻敲时触发心跳震动",
                                  value: s.nudgeHapticEnabled,
                                  onChanged: s.setNudgeHapticEnabled,
                                ),
                              ],
                            ),
                          ],
                          ListenableBuilder(
                            listenable: NowPlayingService.instance,
                            builder: (context, _) {
                              final np = NowPlayingService.instance;
                              if (!np.isSupported) {
                                return const SizedBox.shrink();
                              }
                              final subtitle = (np.enabled && !np.hasPermission)
                                  ? "需要开启「通知使用权」"
                                  : "QQ音乐 / 网易云音乐 / 汽水音乐";
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _hairline(),
                                  Material(
                                    color: Colors.transparent,
                                    child: SwitchListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: const Text(
                                        "正在听的歌联动",
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      subtitle: Text(
                                        subtitle,
                                        style: TextStyle(
                                          fontSize: 12.2,
                                          color: Colors.grey.shade600,
                                        ),
                                      ),
                                      value: np.enabled && np.hasPermission,
                                      onChanged: (v) async {
                                        if (!v) {
                                          await np.setEnabled(false);
                                          return;
                                        }
                                        final ok = await np.setEnabled(true);
                                        if (!ok && mounted) {
                                          showGoldenToast(
                                            context,
                                            "请授予通知使用权",
                                            "仅读取 QQ音乐/网易云/汽水音乐 歌名",
                                          );
                                          await np.openPermissionSettings();
                                        }
                                      },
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

              // 三、外观与环境
              StaggeredEntrance(
                index: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _groupHeader("外观与环境"),
                    GlassCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _dropdownRow<String>(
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
                          _hairline(),
                          _switchRow(
                            title: "环境天气动效",
                            value: s.weatherEffectEnabled,
                            onChanged: (v) async {
                              await s.setWeatherEffectEnabled(v);
                              if (v) {
                                await WeatherService.instance
                                    .refreshIfNeeded();
                              }
                            },
                          ),
                          _StaggeredSubItems(
                            visible: s.weatherEffectEnabled,
                            isDark: isDark,
                            items: [
                              ListenableBuilder(
                                listenable: WeatherService.instance,
                                builder: (context, _) {
                                  final ws = WeatherService.instance;
                                  final modeText = ws.hasManualCity
                                      ? ws.manualCityName!
                                      : "自动定位";
                                  return InkWell(
                                    onTap: _openWeatherCityDialog,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 12),
                                      child: Row(
                                        children: [
                                          const Expanded(
                                            child: Text(
                                              "天气城市 / 定位",
                                              style: TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            modeText,
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              color: Colors.grey.shade600,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Icon(
                                            Icons.chevron_right_rounded,
                                            size: 18,
                                            color: Colors.grey.shade500,
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                              _dropdownRow<String>(
                                title: "动效强度",
                                value: s.weatherIntensity,
                                items: const [
                                  DropdownMenuItem(
                                      value: "soft", child: Text("轻柔")),
                                  DropdownMenuItem(
                                      value: "normal", child: Text("标准")),
                                ],
                                onChanged: (v) {
                                  if (v != null) s.setWeatherIntensity(v);
                                },
                              ),
                              ListenableBuilder(
                                listenable: WeatherService.instance,
                                builder: (context, _) {
                                  final ws = WeatherService.instance;
                                  final snap = ws.current;
                                  final info = snap == null
                                      ? "暂无缓存（点击右侧刷新）"
                                      : "${snap.cityName.isNotEmpty ? snap.cityName : '当前位置'} · ${snap.conditionText}${snap.temperatureC != null ? ' ${snap.temperatureC!.round()}°C' : ''}";
                                  return Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 8),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            "当前天气：$info",
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: Colors.grey.shade600,
                                            ),
                                          ),
                                        ),
                                        TextButton.icon(
                                          onPressed: ws.isLoading
                                              ? null
                                              : () async {
                                                  final res = await ws
                                                      .clearManualCity();
                                                  if (!mounted) return;
                                                  showGoldenToast(
                                                    context,
                                                    res != null
                                                        ? "天气已更新${res.cityName.isNotEmpty ? ' · ${res.cityName}' : ''}"
                                                        : "获取天气失败",
                                                    res != null
                                                        ? "${res.conditionText}${res.temperatureC != null ? ' · ${res.temperatureC!.round()}°C' : ''}"
                                                        : "请检查网络或定位权限后重试",
                                                  );
                                                },
                                          icon: ws.isLoading
                                              ? const SizedBox(
                                                  width: 14,
                                                  height: 14,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  ),
                                                )
                                              : const Icon(
                                                  Icons.refresh_rounded,
                                                  size: 16,
                                                ),
                                          label: const Text("刷新"),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 四、通知与保活
              StaggeredEntrance(
                index: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _groupHeader("通知与保活"),
                    GlassCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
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
                                            style:
                                            TextStyle(color: Colors.grey)),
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

              // 五、关于
              StaggeredEntrance(
                index: 4,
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
                              ValueListenableBuilder<bool>(
                                valueListenable: GiteeUpdater.hasUpdate,
                                builder: (context, hasUpdate, _) => Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    SpringPressWrapper(
                                      pressedScale: 0.95,
                                      child: SciFiButton(
                                        text: _checking ? "检测中" : "检查更新",
                                        icon: Icons.system_update_alt_rounded,
                                        isPrimary: true,
                                        onPressed: _handleCheckUpdate,
                                      ),
                                    ),
                                    if (hasUpdate && !_checking)
                                      const Positioned(
                                        right: -3,
                                        top: -3,
                                        child: PulsingDot(size: 9),
                                      ),
                                  ],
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
      ),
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

/// 带有左侧竖线引导线、且子条目按顺序一个接一个浮现的展开容器
class _StaggeredSubItems extends StatefulWidget {
  final bool visible;
  final bool isDark;
  final List<Widget> items;

  const _StaggeredSubItems({
    required this.visible,
    required this.isDark,
    required this.items,
  });

  @override
  State<_StaggeredSubItems> createState() => _StaggeredSubItemsState();
}

class _StaggeredSubItemsState extends State<_StaggeredSubItems>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      reverseDuration: const Duration(milliseconds: 280),
      value: widget.visible ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant _StaggeredSubItems oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) {
      if (widget.visible) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    final lineColor = (widget.isDark ? Colors.white : const Color(0xFF0F172A))
        .withValues(alpha: 0.12);
    final hairlineColor =
        (widget.isDark ? Colors.white : const Color(0xFF0F172A))
            .withValues(alpha: widget.isDark ? 0.08 : 0.06);

    return ClipRect(
      child: SizeTransition(
        sizeFactor: CurvedAnimation(
          parent: _ctrl,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ),
        axisAlignment: -1.0,
        child: Padding(
          padding: const EdgeInsets.only(left: 14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: lineColor, width: 1.5),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(count, (idx) {
                  final step = count <= 1 ? 0.0 : (0.44 / (count - 1)).clamp(0.08, 0.22);
                  final start = (0.04 + idx * step).clamp(0.0, 0.60);
                  final end = (start + 0.42).clamp(0.0, 1.0);
                  final itemAnim = CurvedAnimation(
                    parent: _ctrl,
                    curve: Interval(start, end, curve: Curves.easeOutCubic),
                    reverseCurve: Interval(
                      (start * 0.6).clamp(0.0, 0.5),
                      (end * 0.85).clamp(0.35, 1.0),
                      curve: Curves.easeInCubic,
                    ),
                  );
                  return ClipRect(
                    child: FadeTransition(
                      opacity: itemAnim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(-0.18, 0),
                          end: Offset.zero,
                        ).animate(itemAnim),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Divider(
                                height: 1, thickness: 0.6, color: hairlineColor),
                            widget.items[idx],
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ),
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

/// 公共弹窗：展示 Aegis 最新《用户协议与隐私政策》（供设置页与首次启动同意弹窗复用）
void showAegisPrivacyPolicySheet(BuildContext context) {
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
              "更新日期：2026年12月27日 · 生效日期：2026年12月27日",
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
                  _aegisPolicySection(
                    "一、我们收集的信息与用途",
                    "1. 账号信息：您注册或登录时提供的电子邮箱与自定义昵称，仅用于账号身份验证、个人资料展示及双人空间绑定。\n"
                        "2. 业务数据：您主动创建的待办事项、日程安排、纪念日、自定义贴士及番茄钟专注记录，通过加密通道同步至云端数据库，以实现多端与搭档实时同步。\n"
                        "3. 粗略位置与天气信息（可选）：仅当您在「设置 → 外观与主题 → 环境天气动效」中主动开启该功能后，我们才会优先请求系统粗略位置权限（ACCESS_COARSE_LOCATION，仅基站/Wi-Fi，不申请精确 GPS），在您拒绝权限或无定位服务时降级使用 IP 定位，亦支持手动选择城市。经纬度按约 0.1°（约 10 公里）取整脱敏后用于查询天气、日出日落时间、空气质量（AQI）、未来几小时降雨概率及共享缓存；向双人空间搭档同步的仅包含脱敏城市名、天气状态、温度、描述与日出日落时间，不包含精确经纬度。关闭开关后即停止获取。\n"
                        "4. 本机偏好数据：外观主题、动效开关、年度节假日缓存、收件箱记录（含互动提醒与节日祝福）及「搭档专属备注」仅保存在您的设备本地（SharedPreferences），其中专属备注不会上传至云端。\n"
                        "5. 音乐播放状态（可选，仅 Android）：仅当您在「设置 → 外观与主题 → 正在听的歌联动」中主动开启并授予系统「通知使用权」后，我们才会在本地严格白名单读取 QQ音乐（com.tencent.qqmusic）、网易云音乐（com.netease.cloudmusic）、汽水音乐（com.luna.music）的歌名、歌手与播放/暂停状态，用于个人页展示及同步给您已绑定的双人空间搭档。我们不会读取、存储、分析或上传微信、短信、银行等任何其他应用的通知内容；关闭开关或撤回权限后即刻停止，解除配对时自动清除。",
                    textColor,
                  ),
                  _aegisPolicySection(
                    "二、设备权限调用说明",
                    "1. 麦克风权限（RECORD_AUDIO）：仅在您主动使用语音录入功能时调用，录音在完成转文字后立即从本地删除，不会留存原始音频。\n"
                        "2. 粗略位置权限（ACCESS_COARSE_LOCATION，可选）：仅在您主动开启环境天气动效且未手动选择城市时申请，用于通过基站/Wi-Fi 获取城市级粗略位置以匹配当地天气，不申请精确 GPS 权限。\n"
                        "3. 通知与闹钟权限（POST_NOTIFICATIONS / SCHEDULE_EXACT_ALARM）：用于发送待办截止提醒、日程闹钟、搭档轻敲通知及本地收件箱提示，您可随时在系统设置或应用内关闭。\n"
                        "4. 前台服务与忽略电池优化（可选）：仅用于维持实时同步与定时提醒的稳定性，降低系统杀后台导致的通知延迟。\n"
                        "5. 剪贴板读取：仅在您打开空间配对页面时本地检测是否包含 8 位空间邀请码，不会上传剪贴板内容。\n"
                        "6. 相机权限（CAMERA，按需）：仅在您主动触发相关功能时调用，不会在后台静默开启。\n"
                        "7. 应用内安装权限（REQUEST_INSTALL_PACKAGES，按需）：仅在您主动确认下载并安装新版本安装包时调用。\n"
                        "8. 通知使用权（BIND_NOTIFICATION_LISTENER_SERVICE，可选，仅 Android）：因 Android 系统机制，读取第三方音乐 App 媒体会话曲目须申请此权限，授权时系统会弹出「可读取所有通知」的通用安全提示。本功能默认关闭，且代码层面通过严格包名白名单仅读取 QQ音乐 / 网易云音乐 / 汽水音乐 的正在播放曲目与状态，绝不读取、修改或清除其他应用的任何通知。您可随时在应用内关闭开关或在系统设置中撤回授权。",
                    textColor,
                  ),
                  _aegisPolicySection(
                    "三、数据存储、安全与第三方服务",
                    "1. 云端同步与安全：您的账号与协作数据存储于 Supabase，全程采用 HTTPS/TLS 加密传输并受行级安全策略（RLS）保护，仅您本人及您主动绑定的同空间搭档可访问共享事项。\n"
                        "2. 第三方天气与定位服务（仅开启环境天气动效或使用城市搜索时调用）：\n"
                        "   · 和风天气（经由 Supabase Edge Function 服务端代理）：用于获取当前实时天气与日出日落时间，以及当 Open-Meteo 未收录部分国内区县时作为城市搜索兜底（服务端对搜索词做短期内存缓存，鉴权私钥仅保存于服务端，不向第三方传递您的用户账号标识）；\n"
                        "   · Open-Meteo / BigDataCloud：用于免费城市搜索（优先）、粗略经纬度反查城市名、空气质量（AQI）与未来几小时降水概率查询，以及和风服务异常时的天气回退，不携带任何用户账号标识；\n"
                        "   · ipwho.is：仅在用户未授予粗略位置权限且未手动选择城市时作为 IP 定位兜底（本地缓存约 6 小时）。\n"
                        "3. 节假日与农历信息：打开日程表时，应用会按年份向 timor.tech 免费公开接口请求一次中国法定节假日与调休安排并缓存于本地（不含任何个人或账号信息）；农历、二十四节气与传统节日均由设备本地离线算法计算，不会联网上传数据。\n"
                        "4. 桌面小组件与系统提示：桌面小组件仅在本地读取并展示您的待办摘要；在特定节日（如圣诞、元旦期间），应用可能在本地收件箱内投递一次性节日祝福通知（每年仅一次）。\n"
                        "5. 音乐 App 跳转：当您点击「正在听」卡片时，仅通过系统 Intent 唤起您本机已安装的 QQ音乐 / 网易云音乐 / 汽水音乐，不会向其传递您的 Aegis 账号或隐私信息。",
                    textColor,
                  ),
                  _aegisPolicySection(
                    "四、用户行为规范",
                    "1. 您应对自己账号下创建的待办、日程、昵称及互动内容负责，不得利用双人空间或互动功能发布违法违规、骚扰或侵犯他人合法权益的内容。\n"
                        "2. 请妥善保管您的账号密码及 8 位空间邀请码，避免泄露给不信任的第三方。",
                    textColor,
                  ),
                  _aegisPolicySection(
                    "五、免责声明",
                    "1. 应用内的环境天气动效及温度信息源自第三方气象数据模型并存在缓存延迟，仅供界面氛围展示与参考，不构成气象预警、灾害防范或出行决策依据。\n"
                        "2. 因网络波动、系统省电策略、第三方服务故障或不可抗力导致的同步延迟、提醒未送达或服务中断，我们将尽力修复，但不承担由此产生的间接损失责任。",
                    textColor,
                  ),
                  _aegisPolicySection(
                    "六、您的权利与账号注销",
                    "1. 您可在应用内随时修改个人昵称、退出双人空间（个人数据保留），或关闭环境天气动效、通知提醒等个性化功能。\n"
                        "2. 您可通过「我的 → 点击顶部头像账号栏 → 永久注销账号」随时注销账号。注销完成后，我们将立即删除您名下的全部云端待办、日程、个人档案及登录凭证，且数据不可恢复。",
                    textColor,
                  ),
                  _aegisPolicySection(
                    "七、协议更新与生效",
                    "我们可能随功能迭代适时更新本协议与隐私政策，并在本页面标注最新更新日期。更新后继续使用 Aegis，即视为您已阅读并同意更新后的内容。",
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

Widget _aegisPolicySection(String title, String body, Color textColor) {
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
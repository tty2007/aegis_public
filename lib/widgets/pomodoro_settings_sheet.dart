import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_settings.dart';

/// 番茄钟专属设置底部弹窗
Future<void> showPomodoroSettingsSheet(
    BuildContext context,
    AppSettings settings,
    ) {
  HapticFeedback.selectionClick();
  final isDark = Theme.of(context).brightness == Brightness.dark;

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _PomodoroSettingsSheetContent(settings: settings),
  );
}

class _PomodoroSettingsSheetContent extends StatelessWidget {
  final AppSettings settings;

  const _PomodoroSettingsSheetContent({required this.settings});

  Widget _hairline(bool isDark) => Divider(
    height: 1,
    thickness: 0.5,
    color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08),
  );

  Widget _switchRow({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: const TextStyle(fontSize: 14.5)),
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
    );
  }

  Widget _dropdownRow<T>({
    required BuildContext context,
    required String title,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);

    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            child: Text(title, style: const TextStyle(fontSize: 14.5)),
          ),
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: isDark ? 0.12 : 0.06),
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
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  onChanged(v);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final s = settings;

    return SafeArea(
      child: ListenableBuilder(
        listenable: s,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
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
              const Row(
                children: [
                  Icon(Icons.tune_rounded, size: 20, color: Color(0xFF0284C7)),
                  SizedBox(width: 8),
                  Text(
                    "番茄专注设置",
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _switchRow(
                title: "翻转屏幕自动专注",
                value: s.flipToFocus,
                onChanged: s.setFlipToFocus,
              ),
              _hairline(isDark),
              _dropdownRow<String>(
                context: context,
                title: "屏幕常亮",
                value: s.keepScreenOnMode,
                items: const [
                  DropdownMenuItem(value: "fullscreen", child: Text("仅全屏时")),
                  DropdownMenuItem(value: "running", child: Text("计时期间")),
                  DropdownMenuItem(value: "system", child: Text("跟随系统")),
                ],
                onChanged: (v) {
                  if (v != null) s.setKeepScreenOnMode(v);
                },
              ),
              _hairline(isDark),
              _switchRow(
                title: "全屏默认黑夜模式",
                value: s.fullscreenAutoDark,
                onChanged: s.setFullscreenAutoDark,
              ),
              _hairline(isDark),
              _switchRow(
                title: "专注结束自动休息",
                value: s.autoStartRest,
                onChanged: s.setAutoStartRest,
              ),
              _hairline(isDark),
              _switchRow(
                title: "休息结束自动继续",
                value: s.autoStartNextFocus,
                onChanged: s.setAutoStartNextFocus,
              ),
              _hairline(isDark),
              _switchRow(
                title: "提示音",
                value: s.pomodoroSound,
                onChanged: s.setPomodoroSound,
              ),
              _hairline(isDark),
              _switchRow(
                title: "震动反馈",
                value: s.pomodoroVibrate,
                onChanged: s.setPomodoroVibrate,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
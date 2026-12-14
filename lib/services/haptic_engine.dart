import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vibration/vibration.dart';

class HapticEngine {
  HapticEngine._();
  static final HapticEngine instance = HapticEngine._();

  bool? _hasCustomVibrator;
  bool? _hasAmplitudeControl;

  Future<bool> _canVibrate({bool respectDnd = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool("aegis_pomodoro_vibrate") ?? true;
    if (!enabled) return false;

    if (respectDnd && (prefs.getBool("aegis_dnd_enabled") ?? true)) {
      final now = TimeOfDay.now();
      final startMins = (prefs.getInt("aegis_dnd_start_h") ?? 23) * 60 +
          (prefs.getInt("aegis_dnd_start_m") ?? 0);
      final endMins = (prefs.getInt("aegis_dnd_end_h") ?? 7) * 60 +
          (prefs.getInt("aegis_dnd_end_m") ?? 30);
      final curMins = now.hour * 60 + now.minute;

      final inDnd = startMins <= endMins
          ? (curMins >= startMins && curMins < endMins)
          : (curMins >= startMins || curMins < endMins);
      if (inDnd) return false;
    }

    _hasCustomVibrator ??= (await Vibration.hasVibrator()) == true;
    return _hasCustomVibrator!;
  }

  Future<bool> _supportsAmplitude() async {
    _hasAmplitudeControl ??= (await Vibration.hasAmplitudeControl()) == true;
    return _hasAmplitudeControl!;
  }

  /// 1. 机械刻度微阻尼
  Future<void> mechanicalTick() async {
    if (!await _canVibrate()) return;
    HapticFeedback.selectionClick();
  }

  /// 2. 轻触确认
  Future<void> lightTap() async {
    if (!await _canVibrate()) return;
    HapticFeedback.lightImpact();
  }

  /// 3. 完成双连震
  Future<void> completeDoubleTap() async {
    if (!await _canVibrate()) return;
    await Vibration.cancel();
    if (await _supportsAmplitude()) {
      await Vibration.vibrate(
        pattern: [0, 35, 85, 55],
        intensities: [0, 140, 0, 220],
      );
    } else {
      HapticFeedback.mediumImpact();
      await Future.delayed(const Duration(milliseconds: 110));
      HapticFeedback.heavyImpact();
    }
  }

  /// 4. 双人「心跳轻敲」专属波形（取消残留震动，确保连点跟手）
  Future<bool> heartbeatNudge() async {
    if (!await _canVibrate(respectDnd: true)) return false;
    await Vibration.cancel();
    if (await _supportsAmplitude()) {
      await Vibration.vibrate(
        pattern: [0, 80, 110, 130],
        intensities: [0, 135, 0, 235],
      );
    } else {
      HapticFeedback.mediumImpact();
      await Future.delayed(const Duration(milliseconds: 130));
      HapticFeedback.heavyImpact();
    }
    return true;
  }
}
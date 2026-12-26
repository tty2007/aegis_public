import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../core/app_settings.dart';
import '../services/notification_service.dart';
import '../widgets/glass_card.dart';
import '../widgets/golden_toast.dart';
import '../widgets/fluent_motion.dart';
import '../widgets/pomodoro_settings_sheet.dart';

class PomodoroPage extends StatefulWidget {
  final AppSettings settings;
  const PomodoroPage({super.key, required this.settings});

  @override
  State<PomodoroPage> createState() => _PomodoroPageState();
}

class _PomodoroPageState extends State<PomodoroPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const int _pomodoroNotifId = 990001;
  Timer? _timer;
  bool _isRunning = false;
  bool _isRestPhase = false;
  bool _isFullscreen = false;
  late int _totalSecs;
  late double _remainSecs;
  DateTime? _endTime;

  // 翻转感应状态与防抖计时器
  StreamSubscription<AccelerometerEvent>? _accelSub;
  Timer? _flipDebounceTimer;
  bool _isFaceDown = false;
  bool? _pendingFaceDown;

  final ValueNotifier<int> _tickNotifier = ValueNotifier<int>(0);

  late final AnimationController _pulseCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );
  late final Animation<double> _pulseAnim = CurvedAnimation(
    parent: _pulseCtrl,
    curve: Curves.easeInOutSine,
  );
  late final AnimationController _auroraCtrl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  );
  late final AnimationController _rippleCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  );
  late final AnimationController _handCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    reverseDuration: const Duration(milliseconds: 400),
  );
  late final Animation<double> _handAnim = CurvedAnimation(
    parent: _handCtrl,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );
  // 顶部双滚轮共享聚焦动画控制器：确保「专注」与「休息」缩放/渐隐严格同步
  late final AnimationController _wheelFocusCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
    reverseDuration: const Duration(milliseconds: 460),
  );
  late final Animation<double> _wheelFocusAnim = CurvedAnimation(
    parent: _wheelFocusCtrl,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );

  // 时光倒流重置动画控制器
  late final AnimationController _rewindCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );
  double _rewindFromSecs = 0;
  int _rewindTargetTotal = 0;
  bool _isRewinding = false;
  double _resetIconTurns = 0.0;
  bool _wheelTouching = false;
  bool _isAppForeground = true;
  bool _easterEggActive = false;
  DateTime? _lastEasterEggAt;
  Timer? _easterEggDelayTimer;
  OverlayEntry? _confettiEntry;
  UserStatus? _prevStatusBeforeFocus;
  bool _didSetAutoFocusStatus = false;

  @override
  void initState() {
    super.initState();
    _totalSecs = widget.settings.pomodoroFocusMins * 60;
    _remainSecs = _totalSecs.toDouble();
    widget.settings.addListener(_onSettingsChanged);
    WidgetsBinding.instance.addObserver(this);
    _startAccelerometerListener();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppForeground = true;
      if (_isRunning && _endTime != null && mounted) {
        final left =
            _endTime!.difference(DateTime.now()).inMilliseconds / 1000.0;
        if (left <= 0) {
          _onPhaseFinished();
        } else {
          setState(() => _remainSecs = left);
          _notifyStateChanged();
        }
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isAppForeground = false;
    }
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    _updateKeepScreenOn();
    setState(() {});
  }

  /// 关联「屏幕常亮」设置（"fullscreen" | "running" | "system"）
  Future<void> _updateKeepScreenOn() async {
    final mode = widget.settings.keepScreenOnMode;
    bool shouldKeepOn = false;
    if (mode == "fullscreen") {
      shouldKeepOn = _isFullscreen;
    } else if (mode == "running") {
      shouldKeepOn = _isRunning || _isFullscreen;
    }
    try {
      await SystemChannels.platform.invokeMethod(
        'SystemChrome.setEnabledSystemUIOverlays',
        SystemUiOverlay.values.map((e) => e.toString()).toList(),
      );
      const MethodChannel('aegis/wakelock')
          .invokeMethod('toggle', shouldKeepOn)
          .catchError((_) {});
    } catch (_) {}
  }

  void _startAccelerometerListener() {
    _accelSub?.cancel();
    _accelSub = accelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 120),
    ).listen(
          (event) {
        if (!mounted || !widget.settings.flipToFocus) return;

        final detectedDown =
            event.z < -8.0 && event.x.abs() < 3.8 && event.y.abs() < 3.8;
        final detectedUp = event.z > 2.5;

        if (!detectedDown && !detectedUp) {
          _pendingFaceDown = null;
          _flipDebounceTimer?.cancel();
          return;
        }

        final targetDown = detectedDown;
        if (targetDown == _isFaceDown) {
          _pendingFaceDown = null;
          _flipDebounceTimer?.cancel();
          return;
        }

        if (_pendingFaceDown == targetDown) return;
        _pendingFaceDown = targetDown;
        _flipDebounceTimer?.cancel();

        _flipDebounceTimer = Timer(
          Duration(milliseconds: targetDown ? 900 : 600),
              () {
            if (!mounted || !widget.settings.flipToFocus) return;
            _isFaceDown = targetDown;
            _pendingFaceDown = null;
            _onFlipStateChanged(targetDown);
          },
        );
      },
      onError: (_) {},
    );
  }

  void _onFlipStateChanged(bool faceDown) {
    if (faceDown && !_isRunning) {
      if (widget.settings.pomodoroVibrate) {
        HapticFeedback.mediumImpact();
      }
      _startTimer(fromFlip: true);
    } else if (!faceDown && _isRunning) {
      if (widget.settings.pomodoroVibrate) {
        HapticFeedback.lightImpact();
      }
      _pauseTimer(fromFlip: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.settings.removeListener(_onSettingsChanged);
    _timer?.cancel();
    _flipDebounceTimer?.cancel();
    _accelSub?.cancel();
    const MethodChannel('aegis/wakelock')
        .invokeMethod('toggle', false)
        .catchError((_) {});
    if (_isFullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _restoreFocusStatus();
    _easterEggDelayTimer?.cancel();
    _confettiEntry?.remove();
    _confettiEntry = null;
    _tickNotifier.dispose();
    _pulseCtrl.dispose();
    _auroraCtrl.dispose();
    _rippleCtrl.dispose();
    _handCtrl.dispose();
    _wheelFocusCtrl.dispose();
    _rewindCtrl.dispose();
    super.dispose();
  }

  void _notifyStateChanged() {
    _tickNotifier.value++;
  }

  Future<void> _toggleStartPause() async {
    if (_isRewinding) return;
    if (widget.settings.pomodoroVibrate) {
      HapticFeedback.lightImpact();
    }
    if (_isRunning) {
      _pauseTimer();
    } else {
      _startTimer();
    }
  }

  void _syncFocusStatus() {
    if (!widget.settings.pomodoroSyncStatus || _isRestPhase) return;
    if (!_didSetAutoFocusStatus) {
      final current = widget.settings.myStatus;
      _prevStatusBeforeFocus =
          current?.code == "pomodoro_focus" ? null : current;
      _didSetAutoFocusStatus = true;
    }
    final target = _endTime ??
        DateTime.now().add(Duration(seconds: _remainSecs.ceil()));
    final hh = target.hour.toString().padLeft(2, '0');
    final mm = target.minute.toString().padLeft(2, '0');
    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final expiresAt = target.millisecondsSinceEpoch / 1000.0 + 120.0;
    unawaited(
      widget.settings.setMyStatus(
        UserStatus(
          code: "pomodoro_focus",
          emoji: "🍅",
          label: "专注中",
          text: "预计 $hh:$mm 结束",
          updatedAt: nowSec,
          expiresAt: expiresAt,
        ),
      ),
    );
  }

  void _restoreFocusStatus() {
    if (!_didSetAutoFocusStatus) return;
    final prev = _prevStatusBeforeFocus;
    _prevStatusBeforeFocus = null;
    _didSetAutoFocusStatus = false;
    // 若用户中途手动改了其他状态，则不覆盖用户的最新状态
    if (widget.settings.myStatus?.code != "pomodoro_focus") return;
    final restore = (prev != null && !prev.isExpired) ? prev : null;
    unawaited(widget.settings.setMyStatus(restore));
  }

  void _schedulePhaseNotification() {
    final target = _endTime;
    if (target == null || !target.isAfter(DateTime.now())) return;
    final title = _isRestPhase ? "休息结束" : "专注时间到";
    final body = _isRestPhase
        ? "能量已恢复，随时可以开启下一轮专注"
        : "辛苦了，起来喝口水、远眺放松一下吧";
    unawaited(
      NotificationService.instance.scheduleReminder(
        id: _pomodoroNotifId,
        title: title,
        body: body,
        triggerTime: target,
        fullScreenIntent: false,
      ),
    );
  }

  void _cancelPhaseNotification() {
    unawaited(NotificationService.instance.cancel(_pomodoroNotifId));
  }

  void _startTimer({bool fromFlip = false}) {
    if (_isRunning || _isRewinding) return;
    _endTime =
        DateTime.now().add(Duration(milliseconds: (_remainSecs * 1000).round()));
    _pulseCtrl.repeat(reverse: true);
    _auroraCtrl.repeat();
    _handCtrl.forward();
    _wheelFocusCtrl.forward();
    setState(() => _isRunning = true);
    _notifyStateChanged();
    _syncFocusStatus();
    _schedulePhaseNotification();
    unawaited(_updateKeepScreenOn());

    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      final left = _endTime!.difference(DateTime.now()).inMilliseconds / 1000.0;
      if (left <= 0) {
        _onPhaseFinished();
      } else {
        setState(() => _remainSecs = left);
        _notifyStateChanged();
      }
    });
  }

  void _pauseTimer({bool fromFlip = false}) {
    if (!_isRunning) return;
    _timer?.cancel();
    _pulseCtrl.stop();
    _pulseCtrl.animateTo(0.0, duration: const Duration(milliseconds: 300));
    _auroraCtrl.stop();
    _handCtrl.reverse();
    _wheelFocusCtrl.reverse();
    setState(() {
      _remainSecs = (_endTime!.difference(DateTime.now()).inMilliseconds / 1000.0)
          .clamp(0, _totalSecs.toDouble());
      _isRunning = false;
    });
    _notifyStateChanged();
    _restoreFocusStatus();
    _cancelPhaseNotification();
    unawaited(_updateKeepScreenOn());

    if (fromFlip && mounted && !_isFullscreen) {
      showGoldenToast(context, "已自动暂停", "检测到拿起手机，翻扣桌面可继续专注");
    }
  }

  void _resetTimer() {
    if (_isRewinding) return;
    if (widget.settings.pomodoroVibrate) {
      HapticFeedback.selectionClick();
    }

    setState(() => _resetIconTurns -= 1.0);
    _restoreFocusStatus();
    _cancelPhaseNotification();

    _timer?.cancel();
    _pulseCtrl.stop();
    _pulseCtrl.animateTo(0.0, duration: const Duration(milliseconds: 300));
    _auroraCtrl.stop();
    _auroraCtrl.reset();

    final targetTotal = widget.settings.pomodoroFocusMins * 60;
    final currentRemain = _isRunning && _endTime != null
        ? (_endTime!.difference(DateTime.now()).inMilliseconds / 1000.0)
        .clamp(0.0, _totalSecs.toDouble())
        : _remainSecs;

    // 已经在初始满值状态，直接归位即可
    if (!_isRestPhase && (currentRemain - targetTotal).abs() < 0.05) {
      _handCtrl.reverse();
      _wheelFocusCtrl.reverse();
      setState(() {
        _isRunning = false;
        _endTime = null;
        _totalSecs = targetTotal;
        _remainSecs = targetTotal.toDouble();
      });
      _notifyStateChanged();
      unawaited(_updateKeepScreenOn());
      return;
    }

    _rewindFromSecs = currentRemain;
    _rewindTargetTotal = targetTotal;
    _isRewinding = true;

    // 倒流期间保持指针展开，让用户清晰看到指针逆时针退回起点
    _handCtrl.value = 1.0;
    _wheelFocusCtrl.reverse();

    setState(() {
      _isRunning = false;
      _endTime = null;
      _isRestPhase = false;
      _totalSecs = targetTotal;
      _remainSecs = currentRemain.clamp(0.0, targetTotal.toDouble());
    });
    _notifyStateChanged();
    unawaited(_updateKeepScreenOn());

    void onTick() {
      if (!mounted) return;
      final t = Curves.easeInOutCubic.transform(_rewindCtrl.value);
      setState(() {
        _remainSecs =
            _rewindFromSecs + (_rewindTargetTotal - _rewindFromSecs) * t;
      });
      _notifyStateChanged();
    }

    _rewindCtrl
      ..reset()
      ..addListener(onTick);

    _rewindCtrl.forward().whenComplete(() {
      _rewindCtrl.removeListener(onTick);
      if (!mounted) return;
      _isRewinding = false;
      _handCtrl.reverse();
      setState(() {
        _remainSecs = _rewindTargetTotal.toDouble();
      });
      _notifyStateChanged();
      if (widget.settings.pomodoroVibrate) {
        HapticFeedback.lightImpact();
      }
    });
  }

  Future<void> _onPhaseFinished() async {
    _timer?.cancel();
    _pulseCtrl.stop();
    _pulseCtrl.animateTo(0.0, duration: const Duration(milliseconds: 300));
    _auroraCtrl.stop();
    _handCtrl.reverse();
    _wheelFocusCtrl.reverse();

    if (widget.settings.pomodoroSound) {
      unawaited(SystemSound.play(SystemSoundType.alert));
    }
    if (widget.settings.pomodoroVibrate) {
      unawaited(() async {
        await HapticFeedback.mediumImpact();
        await Future.delayed(const Duration(milliseconds: 110));
        await HapticFeedback.lightImpact();
      }());
    }
    _rippleCtrl.forward(from: 0.0);

    setState(() {
      _isRunning = false;
      _remainSecs = 0;
    });
    _notifyStateChanged();
    _restoreFocusStatus();
    final finishedInBackground = !_isAppForeground;
    final finishedRest = _isRestPhase;
    if (finishedInBackground) {
      // 应用在后台时由 Timer 先触发到点，直接用同一 ID 弹出系统通知，避免提前 cancel 吞掉闹钟
      unawaited(
        NotificationService.instance.showInstant(
          id: _pomodoroNotifId,
          title: finishedRest ? "休息结束" : "专注时间到",
          body: finishedRest
              ? "能量已恢复，随时可以开启下一轮专注"
              : "辛苦了，起来喝口水、远眺放松一下吧",
        ),
      );
    } else {
      _cancelPhaseNotification();
    }
    unawaited(_updateKeepScreenOn());

    if (_isFullscreen && mounted) {
      Navigator.of(context, rootNavigator: true).maybePop();
    }

    if (!_isRestPhase) {
      final mins = widget.settings.pomodoroFocusMins;
      await widget.settings.recordFocusComplete(mins);
      if (mounted) {
        showGoldenToast(context, "完成 $mins 分钟专注！", "辛苦啦，起来喝口水、远眺放松一下眼睛吧~");
      }
      await Future.delayed(const Duration(milliseconds: 450));
      if (!mounted) return;
      setState(() {
        _isRestPhase = true;
        _endTime = null;
        _totalSecs = widget.settings.pomodoroRestMins * 60;
        _remainSecs = _totalSecs.toDouble();
      });
      _notifyStateChanged();

      if (widget.settings.autoStartRest) {
        _startTimer();
      }
    } else {
      if (mounted) {
        showGoldenToast(context, "休息结束", "能量已回满，随时开启下一轮专注！");
      }
      await Future.delayed(const Duration(milliseconds: 450));
      if (!mounted) return;
      _resetTimer();
      if (widget.settings.autoStartNextFocus) {
        _startTimer();
      }
    }
  }

  Future<void> _enterFullscreenZen() async {
    if (_isFullscreen) return;
    if (widget.settings.pomodoroVibrate) {
      HapticFeedback.mediumImpact();
    }
    final initialDark = widget.settings.fullscreenAutoDark ||
        (Theme.of(context).brightness == Brightness.dark);
    setState(() => _isFullscreen = true);
    unawaited(_updateKeepScreenOn());
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    if (!mounted) return;
    await Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 360),
        reverseTransitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (ctx, anim, secondAnim) {
          return FadeTransition(
            opacity: CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
            child: _ZenFullscreenOverlay(
              initialDark: initialDark,
              tickNotifier: _tickNotifier,
              rippleCtrl: _rippleCtrl,
              getRemainSecs: () => _remainSecs,
              getTotalSecs: () => _totalSecs,
              getIsRunning: () => _isRunning,
              getIsRewinding: () => _isRewinding,
              getIsRestPhase: () => _isRestPhase,
              getTargetTimeText: _formatTargetTime,
              onToggleStartPause: _toggleStartPause,
              onResetTimer: _resetTimer,
            ),
          );
        },
      ),
    );

    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (mounted) {
      setState(() => _isFullscreen = false);
      unawaited(_updateKeepScreenOn());
      if (_isRunning) {
        _pulseCtrl.repeat(reverse: true);
        _auroraCtrl.repeat();
        _handCtrl.value = 1.0;
      } else {
        _handCtrl.value = 0.0;
      }
    }
  }

  void _triggerReversePomodoroEasterEgg() {
    if (!mounted) return;
    final now = DateTime.now();
    // 冷却 6 秒且当前无正在飘落的彩带时才允许再次触发，防止反复滚动导致彩带重置悬空
    if (_confettiEntry != null ||
        (_lastEasterEggAt != null &&
            now.difference(_lastEasterEggAt!) < const Duration(seconds: 6))) {
      return;
    }
    _lastEasterEggAt = now;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    unawaited(() async {
      await HapticFeedback.lightImpact();
      await Future.delayed(const Duration(milliseconds: 90));
      await HapticFeedback.mediumImpact();
    }());

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _ConfettiRibbonOverlay(
        onComplete: () {
          if (_confettiEntry == entry) {
            entry.remove();
            _confettiEntry = null;
          }
        },
      ),
    );
    _confettiEntry = entry;
    overlay.insert(entry);
    showGoldenToast(context, "纪念日快乐", "要不先休息25分钟过个纪念日？");
  }

  void _applyDurations(int focusMins, int restMins) {
    final nf = focusMins.clamp(1, 180);
    final nr = restMins.clamp(1, 60);
    widget.settings.setPomodoroDurations(nf, nr);
    if (!_isRunning && !_isRewinding) {
      setState(() {
        _endTime = null;
        _totalSecs = (_isRestPhase ? nr : nf) * 60;
        _remainSecs = _totalSecs.toDouble();
      });
      _notifyStateChanged();
    } else {
      setState(() {});
    }

    // 彩蛋：专注 3 分钟 + 休息 25 分钟，停留满 2 秒后触发彩带，避免快速滑过误触
    final isEgg = nf == 3 && nr == 25;
    if (isEgg) {
      if (!_easterEggActive && _easterEggDelayTimer == null) {
        _easterEggDelayTimer = Timer(const Duration(seconds: 2), () {
          _easterEggDelayTimer = null;
          if (!mounted) return;
          if (widget.settings.pomodoroFocusMins == 3 &&
              widget.settings.pomodoroRestMins == 25) {
            _easterEggActive = true;
            _triggerReversePomodoroEasterEgg();
          }
        });
      }
    } else {
      _easterEggDelayTimer?.cancel();
      _easterEggDelayTimer = null;
      _easterEggActive = false;
    }
  }

  Future<void> _showDurationInputDialog({required bool isFocus}) async {
    HapticFeedback.selectionClick();
    final currentVal = isFocus
        ? widget.settings.pomodoroFocusMins
        : widget.settings.pomodoroRestMins;
    final maxVal = isFocus ? 180 : 60;
    final ctrl = TextEditingController(text: currentVal.toString());
    ctrl.selection =
        TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);

    final result = await showDialog<int>(
      context: context,
      builder: (ctx) {
        void submit() {
          final parsed = int.tryParse(ctrl.text.trim());
          if (parsed != null && parsed >= 1) {
            Navigator.pop(ctx, parsed.clamp(1, maxVal));
          } else {
            Navigator.pop(ctx);
          }
        }

        return AlertDialog(
          title: Text(isFocus ? "设置专注时长" : "设置休息时长"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(3),
                ],
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(
                  suffixText: "分钟",
                  hintText: "1 ~ $maxVal",
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                "支持输入 1 ~ $maxVal 分钟",
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(ctx)
                      .textTheme
                      .bodySmall
                      ?.color
                      ?.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("取消"),
            ),
            FilledButton(
              onPressed: submit,
              child: const Text("确定"),
            ),
          ],
        );
      },
    );

    if (result != null && mounted) {
      if (isFocus) {
        _applyDurations(result, widget.settings.pomodoroRestMins);
      } else {
        _applyDurations(widget.settings.pomodoroFocusMins, result);
      }
    }
  }

  String _formatTargetTime() {
    final target = _isRunning && _endTime != null
        ? _endTime!
        : DateTime.now().add(Duration(seconds: _remainSecs.ceil()));
    final hh = target.hour.toString().padLeft(2, '0');
    final mm = target.minute.toString().padLeft(2, '0');
    return "预计 $hh:$mm 结束";
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = _isRestPhase
        ? (isDark ? const Color(0xFF34D399) : const Color(0xFF059669))
        : (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7));

    return ListView(
      physics: _wheelTouching
          ? const NeverScrollableScrollPhysics()
          : const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: StaggeredEntrance(
            index: 0,
            child: Listener(
              onPointerDown: (_) {
                if (!_isRunning && !_wheelTouching) {
                  setState(() => _wheelTouching = true);
                }
              },
              onPointerUp: (_) {
                if (_wheelTouching) {
                  setState(() => _wheelTouching = false);
                }
              },
              onPointerCancel: (_) {
                if (_wheelTouching) {
                  setState(() => _wheelTouching = false);
                }
              },
              child: GlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: _DurationWheelPicker(
                      label: "专注",
                      val: widget.settings.pomodoroFocusMins,
                      minVal: 1,
                      maxVal: 180,
                      isRest: false,
                      isRunning: _isRunning,
                      focusAnim: _wheelFocusAnim,
                      onChanged: (mins) => _applyDurations(
                        mins,
                        widget.settings.pomodoroRestMins,
                      ),
                      onTapCenter: () => _showDurationInputDialog(isFocus: true),
                    ),
                  ),
                  AnimatedBuilder(
                    animation: _wheelFocusAnim,
                    builder: (context, _) {
                      final opacity = 1.0 - 0.65 * _wheelFocusAnim.value;
                      return Opacity(
                        opacity: opacity,
                        child: Container(
                          width: 1,
                          height: 36,
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          color: (isDark ? Colors.white : Colors.black)
                              .withValues(alpha: 0.10),
                        ),
                      );
                    },
                  ),
                  Expanded(
                    child: _DurationWheelPicker(
                      label: "休息",
                      val: widget.settings.pomodoroRestMins,
                      minVal: 1,
                      maxVal: 60,
                      isRest: true,
                      isRunning: _isRunning,
                      focusAnim: _wheelFocusAnim,
                      onChanged: (mins) => _applyDurations(
                        widget.settings.pomodoroFocusMins,
                        mins,
                      ),
                      onTapCenter: () =>
                          _showDurationInputDialog(isFocus: false),
                    ),
                  ),
                ],
              ),
            ),
            ),
          ),
        ),
        StaggeredEntrance(
          index: 1,
          child: AnimatedScale(
            scale: _isRunning ? 1.015 : 1.0,
            duration: const Duration(milliseconds: 480),
            curve: Curves.easeOutCubic,
            child: GlassCard(
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              child: Column(
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      // 专注/休息完成时绽放的柔和翡翠光晕涟漪
                      IgnorePointer(
                        child: AnimatedBuilder(
                          animation: _rippleCtrl,
                          builder: (context, _) {
                            final t = _rippleCtrl.value;
                            if (t <= 0.0 || t >= 1.0) {
                              return const SizedBox.shrink();
                            }
                            final eased = Curves.easeOutCubic.transform(t);
                            final fade = (1.0 - t).clamp(0.0, 1.0);
                            final size = 210.0 + eased * 130.0;
                            final ringColor = _isRestPhase
                                ? const Color(0xFF38BDF8)
                                : const Color(0xFF10B981);
                            return Container(
                              width: size,
                              height: size,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: ringColor.withValues(
                                    alpha: fade * 0.52,
                                  ),
                                  width: 2.0 + fade * 2.5,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: ringColor.withValues(
                                      alpha: fade * 0.24,
                                    ),
                                    blurRadius: 24 * fade + 4,
                                    spreadRadius: 2,
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      _ChronographDialView(
                        remainSecs: _remainSecs,
                        totalSecs: _totalSecs,
                        isRunning: _isRunning,
                        isRestPhase: _isRestPhase,
                        targetTimeText: _formatTargetTime(),
                        pulseAnim: _pulseAnim,
                        auroraCtrl: _auroraCtrl,
                        rippleCtrl: _rippleCtrl,
                        handAnim: _handAnim,
                        dialDiameter: 256,
                      ),
                    ],
                  ),
                const SizedBox(height: 20),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SpringPressWrapper(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 114),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 240),
                            transitionBuilder: (child, anim) => ScaleTransition(
                              scale: Tween<double>(begin: 0.96, end: 1.0)
                                  .animate(
                                CurvedAnimation(
                                  parent: anim,
                                  curve: Curves.easeOutCubic,
                                ),
                              ),
                              child: FadeTransition(opacity: anim, child: child),
                            ),
                            child: SizedBox(
                              key: ValueKey<String>(
                                "$_isRunning-$_isRestPhase",
                              ),
                              width: 114,
                              child: SciFiButton(
                                text: _isRunning
                                    ? "暂停"
                                    : (_isRestPhase ? "开始休息" : "开始专注"),
                                icon: _isRunning
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                isPrimary: true,
                                onPressed: _toggleStartPause,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SpringPressWrapper(
                        child: AnimatedRotation(
                          turns: _resetIconTurns,
                          duration: const Duration(milliseconds: 520),
                          curve: Curves.easeOutCubic,
                          child: SciFiButton(
                            text: "重置计时",
                            icon: Icons.refresh_rounded,
                            onPressed: _resetTimer,
                          ),
                        ),
                      ),
                      // 全屏按钮：与顶部滚轮共享 _wheelFocusAnim，水平平滑展开 + 淡入 + 轻微缩放
                      SizeTransition(
                        sizeFactor: _wheelFocusAnim,
                        axis: Axis.horizontal,
                        alignment: Alignment.centerLeft,
                        child: FadeTransition(
                          opacity: _wheelFocusAnim,
                          child: ScaleTransition(
                            scale: Tween<double>(begin: 0.86, end: 1.0).animate(
                              _wheelFocusAnim,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: IgnorePointer(
                                ignoring: !_isRunning,
                                child: SpringPressWrapper(
                                  onTap: _enterFullscreenZen,
                                  child: Container(
                                    height: 38,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(
                                        alpha: isDark ? 0.16 : 0.10,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: accent.withValues(alpha: 0.42),
                                        width: 1.0,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.fullscreen_rounded,
                                          size: 18,
                                          color: accent,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          "全屏",
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: accent,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  child: (!_isRunning && widget.settings.flipToFocus)
                      ? Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.screen_rotation_alt_rounded,
                          size: 13,
                          color: (isDark
                              ? Colors.white
                              : const Color(0xFF0F172A))
                              .withValues(alpha: 0.42),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          "屏幕朝下扣放桌面自动开始",
                          style: TextStyle(
                            fontSize: 11.5,
                            color: (isDark
                                ? Colors.white
                                : const Color(0xFF0F172A))
                                .withValues(alpha: 0.45),
                          ),
                        ),
                      ],
                    ),
                  )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        StaggeredEntrance(
          index: 2,
          child: Row(
            children: [
              // 极简今日专注轻统计微胶囊
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 360),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: (isDark ? Colors.white : const Color(0xFF0F172A))
                          .withValues(alpha: isDark ? 0.055 : 0.04),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: (isDark ? Colors.white : const Color(0xFF0F172A))
                            .withValues(alpha: isDark ? 0.09 : 0.07),
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.local_fire_department_rounded,
                          size: 14,
                          color: accent.withValues(alpha: 0.88),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 260),
                            child: Text(
                              "今日 ${widget.settings.todayFocusCount} 轮 · 累计 ${widget.settings.totalFocusMinutes} 分钟",
                              key: ValueKey<String>(
                                "${widget.settings.todayFocusCount}-${widget.settings.totalFocusMinutes}",
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: (isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A))
                                    .withValues(alpha: 0.68),
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SpringPressWrapper(
                pressedScale: 0.90,
                onTap: () => showPomodoroSettingsSheet(context, widget.settings),
                child: Tooltip(
                  message: "番茄专注设置",
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: (isDark ? Colors.white : const Color(0xFF0F172A))
                          .withValues(alpha: isDark ? 0.055 : 0.04),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: (isDark ? Colors.white : const Color(0xFF0F172A))
                            .withValues(alpha: isDark ? 0.09 : 0.07),
                        width: 0.8,
                      ),
                    ),
                    child: Icon(
                      Icons.tune_rounded,
                      size: 18,
                      color: (isDark ? Colors.white : const Color(0xFF0F172A))
                          .withValues(alpha: 0.68),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

}

/// 时间选择器风格的上下滚轮时长控件：
/// - 待机/暂停（t == 0）：原生上下滚轮，所见即所得，点击中央可自定义输入。
/// - 开始专注（t > 0）：滚轮上下候选项渐隐，中央选中数字缓慢放大并融入主题色。
/// 两个滚轮共享父级 [focusAnim]，确保缩放与渐隐严格同步。
class _DurationWheelPicker extends StatefulWidget {
  final String label;
  final int val;
  final int minVal;
  final int maxVal;
  final bool isRest;
  final bool isRunning;
  final Animation<double> focusAnim;
  final ValueChanged<int> onChanged;
  final VoidCallback onTapCenter;

  const _DurationWheelPicker({
    required this.label,
    required this.val,
    required this.minVal,
    required this.maxVal,
    required this.isRest,
    required this.isRunning,
    required this.focusAnim,
    required this.onChanged,
    required this.onTapCenter,
  });

  @override
  State<_DurationWheelPicker> createState() => _DurationWheelPickerState();
}

class _DurationWheelPickerState extends State<_DurationWheelPicker> {
  static const double _itemExtent = 30.0;
  static const double _wheelHeight = 92.0;

  late final FixedExtentScrollController _scrollCtrl;
  bool _isProgrammaticJump = false;

  int get _itemCount => widget.maxVal - widget.minVal + 1;

  int _indexForVal(int v) => (v - widget.minVal).clamp(0, _itemCount - 1);

  void _syncWheelNow() {
    if (!mounted || !_scrollCtrl.hasClients) return;
    final targetIndex = _indexForVal(widget.val);
    if (_scrollCtrl.selectedItem != targetIndex) {
      _isProgrammaticJump = true;
      _scrollCtrl.jumpToItem(targetIndex);
      _isProgrammaticJump = false;
    }
  }

  void _scheduleSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncWheelNow());
  }

  @override
  void initState() {
    super.initState();
    _scrollCtrl = FixedExtentScrollController(
      initialItem: _indexForVal(widget.val),
    );
    _scheduleSync();
  }

  @override
  void didUpdateWidget(covariant _DurationWheelPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isRunning != oldWidget.isRunning && !widget.isRunning) {
      _scheduleSync();
    } else if (widget.val != oldWidget.val) {
      // 仅当滚轮确实与外部新值不一致时同步（例如自定义弹窗改值）
      if (_scrollCtrl.hasClients &&
          _scrollCtrl.selectedItem != _indexForVal(widget.val)) {
        _scheduleSync();
      }
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = widget.isRest
        ? (isDark ? const Color(0xFF34D399) : const Color(0xFF059669))
        : (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7));
    final textColor = isDark ? Colors.white : const Color(0xFF0F172A);

    return AnimatedBuilder(
      animation: widget.focusAnim,
      builder: (context, _) {
        final t = widget.focusAnim.value;
        final wheelVisibleAlpha = (1.0 - t).clamp(0.0, 1.0);
        final selectedScale = 1.0 + 0.24 * t;
        final pillAlpha = (1.0 - t).clamp(0.0, 1.0);
        final labelColor = textColor.withValues(alpha: 0.90 - 0.22 * t);
        final numColor = Color.lerp(textColor, accent, 0.35 * t)!;
        final showHeroOverlay = t > 0.001;

        return SizedBox(
          height: _wheelHeight,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // 左侧类别标签
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 1.0 - 0.25 * t),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: labelColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 4),
              // 中间滚轮区域（加宽可拖动热区）
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: !widget.isRunning ? widget.onTapCenter : null,
                child: SizedBox(
                  width: 56,
                  height: _wheelHeight,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // 选中行淡色胶囊底（始终保持在 Stack 固定槽位，避免条件增删导致下方滚轮被 Flutter 重建）
                      IgnorePointer(
                        child: Opacity(
                          opacity: pillAlpha,
                          child: Container(
                            height: _itemExtent,
                            width: 48,
                            decoration: BoxDecoration(
                              color: accent.withValues(
                                alpha: isDark ? 0.14 : 0.10,
                              ),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: accent.withValues(
                                  alpha: isDark ? 0.30 : 0.22,
                                ),
                                width: 0.85,
                              ),
                            ),
                          ),
                        ),
                      ),
                      // 上下滚轮（固定槽位 + ValueKey，彻底杜绝动画过程中被重建重置到 initialItem）
                      IgnorePointer(
                        key: const ValueKey<String>('duration_wheel_layer'),
                        ignoring: widget.isRunning || t > 0.15,
                        child: Opacity(
                          opacity: wheelVisibleAlpha,
                          child: ShaderMask(
                            shaderCallback: (bounds) => LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: showHeroOverlay
                                  ? const [
                                      Colors.transparent,
                                      Colors.white,
                                      Colors.transparent,
                                      Colors.transparent,
                                      Colors.white,
                                      Colors.transparent,
                                    ]
                                  : const [
                                      Colors.transparent,
                                      Colors.white,
                                      Colors.white,
                                      Colors.transparent,
                                    ],
                              stops: showHeroOverlay
                                  ? const [0.0, 0.20, 0.34, 0.66, 0.80, 1.0]
                                  : const [0.0, 0.28, 0.72, 1.0],
                            ).createShader(bounds),
                            blendMode: BlendMode.dstIn,
                            child: ListWheelScrollView.useDelegate(
                              controller: _scrollCtrl,
                              itemExtent: _itemExtent,
                              perspective: 0.004,
                              diameterRatio: 1.5,
                              physics: const FixedExtentScrollPhysics(
                                parent: BouncingScrollPhysics(),
                              ),
                              onSelectedItemChanged: (idx) {
                                if (widget.isRunning || _isProgrammaticJump) {
                                  return;
                                }
                                final nextVal = widget.minVal + idx;
                                if (nextVal == widget.val) return;
                                HapticFeedback.selectionClick();
                                widget.onChanged(nextVal);
                              },
                              childDelegate: ListWheelChildBuilderDelegate(
                                childCount: _itemCount,
                                builder: (ctx, idx) {
                                  final numVal = widget.minVal + idx;
                                  final isSelected = numVal == widget.val;
                                  return Center(
                                    child: Text(
                                      "$numVal",
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: isSelected ? 17 : 13.5,
                                        fontWeight: isSelected
                                            ? FontWeight.w800
                                            : FontWeight.w500,
                                        color: textColor.withValues(
                                          alpha: isSelected ? 0.96 : 0.44,
                                        ),
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                      // 仅在专注动画期间显示上层放大数字（不拦截任何拖动）
                      if (showHeroOverlay)
                        IgnorePointer(
                          child: Container(
                            width: 48,
                            height: _itemExtent,
                            alignment: Alignment.center,
                            child: Transform.scale(
                              scale: selectedScale,
                              child: Text(
                                "${widget.val}",
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: numColor,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Text(
                "分钟",
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: textColor.withValues(alpha: 0.56 - 0.14 * t),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 真全屏沉浸清屏视图（支持暂停/继续、重置计时、黑夜模式切换与退出全屏）
class _ZenFullscreenOverlay extends StatefulWidget {
  final bool initialDark;
  final ValueNotifier<int> tickNotifier;
  final AnimationController rippleCtrl;
  final double Function() getRemainSecs;
  final int Function() getTotalSecs;
  final bool Function() getIsRunning;
  final bool Function() getIsRewinding;
  final bool Function() getIsRestPhase;
  final String Function() getTargetTimeText;
  final Future<void> Function() onToggleStartPause;
  final VoidCallback onResetTimer;

  const _ZenFullscreenOverlay({
    required this.initialDark,
    required this.tickNotifier,
    required this.rippleCtrl,
    required this.getRemainSecs,
    required this.getTotalSecs,
    required this.getIsRunning,
    required this.getIsRewinding,
    required this.getIsRestPhase,
    required this.getTargetTimeText,
    required this.onToggleStartPause,
    required this.onResetTimer,
  });

  @override
  State<_ZenFullscreenOverlay> createState() => _ZenFullscreenOverlayState();
}

class _ZenFullscreenOverlayState extends State<_ZenFullscreenOverlay>
    with TickerProviderStateMixin {
  late bool _isZenDark = widget.initialDark;
  bool _controlsBright = true;
  Timer? _dimTimer;
  double _dragOffsetY = 0.0;
  bool _isSwipingDown = false;

  late final AnimationController _zenPulseCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );
  late final Animation<double> _zenPulseAnim = CurvedAnimation(
    parent: _zenPulseCtrl,
    curve: Curves.easeInOutSine,
  );
  late final AnimationController _zenAuroraCtrl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  );
  late final AnimationController _zenHandCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    reverseDuration: const Duration(milliseconds: 400),
    value: widget.getIsRunning() ? 1.0 : 0.0,
  );
  late final Animation<double> _zenHandAnim = CurvedAnimation(
    parent: _zenHandCtrl,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );

  @override
  void initState() {
    super.initState();
    if (widget.getIsRunning()) {
      _zenPulseCtrl.repeat(reverse: true);
      _zenAuroraCtrl.repeat();
    }
    widget.tickNotifier.addListener(_syncZenAnimationState);
    _scheduleDim();
  }

  void _syncZenAnimationState() {
    if (!mounted) return;
    final running = widget.getIsRunning();
    final rewinding = widget.getIsRewinding();
    if (running) {
      if (!_zenPulseCtrl.isAnimating) {
        _zenPulseCtrl.repeat(reverse: true);
        _zenAuroraCtrl.repeat();
      }
      if (_zenHandCtrl.status != AnimationStatus.completed &&
          _zenHandCtrl.status != AnimationStatus.forward) {
        _zenHandCtrl.forward();
      }
    } else if (rewinding) {
      if (_zenPulseCtrl.isAnimating) {
        _zenPulseCtrl.stop();
        _zenPulseCtrl.animateTo(0.0,
            duration: const Duration(milliseconds: 300));
        _zenAuroraCtrl.stop();
      }
      // 倒流期间保持全屏指针可见
      _zenHandCtrl.value = 1.0;
    } else {
      if (_zenPulseCtrl.isAnimating) {
        _zenPulseCtrl.stop();
        _zenPulseCtrl.animateTo(0.0,
            duration: const Duration(milliseconds: 300));
        _zenAuroraCtrl.stop();
      }
      if (_zenHandCtrl.status != AnimationStatus.dismissed &&
          _zenHandCtrl.status != AnimationStatus.reverse) {
        _zenHandCtrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    widget.tickNotifier.removeListener(_syncZenAnimationState);
    _dimTimer?.cancel();
    _zenPulseCtrl.dispose();
    _zenAuroraCtrl.dispose();
    _zenHandCtrl.dispose();
    super.dispose();
  }

  void _scheduleDim() {
    _dimTimer?.cancel();
    _dimTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _controlsBright = false);
      }
    });
  }

  void _wakeControls() {
    if (!_controlsBright) {
      setState(() => _controlsBright = true);
    }
    _scheduleDim();
  }

  void _toggleZenDarkMode() {
    HapticFeedback.selectionClick();
    setState(() {
      _isZenDark = !_isZenDark;
      _controlsBright = true;
    });
    _scheduleDim();
  }

  Widget _buildPillButton({
    required bool isDark,
    required bool isRest,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? iconColor,
    bool emphasize = false,
  }) {
    final accent = isRest
        ? (isDark ? const Color(0xFF34D399) : const Color(0xFF059669))
        : (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7));
    final fgColor = emphasize
        ? accent
        : (isDark
        ? Colors.white.withValues(alpha: 0.86)
        : const Color(0xFF334155));

    return SpringPressWrapper(
      onTap: () {
        _wakeControls();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: emphasize
              ? accent.withValues(alpha: isDark ? 0.16 : 0.10)
              : (isDark ? Colors.white : const Color(0xFF0F172A))
              .withValues(alpha: isDark ? 0.09 : 0.06),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: emphasize
                ? accent.withValues(alpha: 0.42)
                : (isDark ? Colors.white : const Color(0xFF0F172A))
                .withValues(alpha: 0.16),
            width: 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: iconColor ?? fgColor),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: fgColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildActionButtons({
    required bool isDark,
    required bool isRunning,
    required bool isRest,
  }) {
    return [
      _buildPillButton(
        isDark: isDark,
        isRest: isRest,
        icon: isRunning ? Icons.pause_rounded : Icons.play_arrow_rounded,
        label: isRunning ? "暂停" : (isRest ? "开始休息" : "继续"),
        emphasize: !isRunning,
        onTap: () async {
          await widget.onToggleStartPause();
          if (mounted) setState(() {});
        },
      ),
      _buildPillButton(
        isDark: isDark,
        isRest: isRest,
        icon: Icons.refresh_rounded,
        label: "重置",
        onTap: () {
          widget.onResetTimer();
          if (mounted) setState(() {});
        },
      ),
      _buildPillButton(
        isDark: isDark,
        isRest: isRest,
        icon: isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
        iconColor: isDark ? const Color(0xFFFBBF24) : const Color(0xFF334155),
        label: isDark ? "日间" : "黑夜",
        onTap: _toggleZenDarkMode,
      ),
      _buildPillButton(
        isDark: isDark,
        isRest: isRest,
        icon: Icons.fullscreen_exit_rounded,
        label: "退出",
        onTap: () {
          HapticFeedback.selectionClick();
          Navigator.of(context).maybePop();
        },
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final isDark = _isZenDark;
    final screenSize = MediaQuery.sizeOf(context);
    final isLandscape = screenSize.width > screenSize.height;
    final isRest = widget.getIsRestPhase();
    final ambientColor = isRest
        ? (isDark ? const Color(0xFF34D399) : const Color(0xFF059669))
        : (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7));

    return PopScope(
      canPop: true,
      child: Theme(
        data: isDark
            ? ThemeData(brightness: Brightness.dark, useMaterial3: true)
            : ThemeData(brightness: Brightness.light, useMaterial3: true),
        child: Scaffold(
          backgroundColor:
          isDark ? const Color(0xFF04070F) : const Color(0xFFF1F7FF),
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _wakeControls,
            onVerticalDragStart: (_) {
              _isSwipingDown = true;
            },
            onVerticalDragUpdate: (details) {
              if (!_isSwipingDown) return;
              final next = (_dragOffsetY + details.delta.dy).clamp(0.0, 220.0);
              if (next != _dragOffsetY) {
                setState(() => _dragOffsetY = next);
              }
            },
            onVerticalDragEnd: (details) {
              _isSwipingDown = false;
              final velocity = details.primaryVelocity ?? 0.0;
              if (_dragOffsetY > 92 || velocity > 520) {
                HapticFeedback.selectionClick();
                Navigator.of(context).maybePop();
              } else if (_dragOffsetY != 0.0) {
                setState(() => _dragOffsetY = 0.0);
              }
            },
            onVerticalDragCancel: () {
              _isSwipingDown = false;
              if (_dragOffsetY != 0.0) {
                setState(() => _dragOffsetY = 0.0);
              }
            },
            child: AnimatedContainer(
              duration: _isSwipingDown
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(0.0, _dragOffsetY, 0.0),
              child: Opacity(
                opacity: (1.0 - _dragOffsetY / 420.0).clamp(0.45, 1.0),
                child: Stack(
              children: [
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _zenPulseAnim,
                    builder: (context, _) {
                      final isRunning = widget.getIsRunning();
                      final p = isRunning ? _zenPulseAnim.value : 0.0;
                      final centerAlpha = isRunning
                          ? ((isDark ? 0.14 : 0.09) +
                          p * (isDark ? 0.20 : 0.12))
                          : 0.0;
                      return DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: isLandscape
                                ? const Alignment(-0.12, 0.0)
                                : const Alignment(0.0, -0.06),
                            radius: 0.66 + p * 0.26,
                            colors: [
                              ambientColor.withValues(alpha: centerAlpha),
                              ambientColor.withValues(alpha: centerAlpha * 0.30),
                              Colors.transparent,
                            ],
                            stops: const [0.0, 0.52, 1.0],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                SafeArea(
                  child: Stack(
                    children: [
                      // 顶部轻盈下滑提示条（随控制栏自动淡暗）
                      Positioned(
                        top: 10,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 450),
                            opacity: _controlsBright ? 0.36 : 0.12,
                            child: Center(
                              child: Container(
                                width: 38,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      ValueListenableBuilder<int>(
                    valueListenable: widget.tickNotifier,
                    builder: (context, _, __) {
                      final isRunning = widget.getIsRunning();
                      final isRestPhase = widget.getIsRestPhase();
                      final buttons = _buildActionButtons(
                        isDark: isDark,
                        isRunning: isRunning,
                        isRest: isRestPhase,
                      );

                      if (isLandscape) {
                        return Row(
                          children: [
                            Expanded(
                              child: Center(
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final maxDial = math.min(
                                      constraints.maxHeight - 64.0,
                                      constraints.maxWidth - 64.0,
                                    );
                                    final dialDiameter =
                                    maxDial.clamp(210.0, 326.0);
                                    return GestureDetector(
                                      behavior: HitTestBehavior.translucent,
                                      onDoubleTap: () async {
                                        _wakeControls();
                                        await widget.onToggleStartPause();
                                        if (mounted) setState(() {});
                                      },
                                      child: _ChronographDialView(
                                        remainSecs: widget.getRemainSecs(),
                                        totalSecs: widget.getTotalSecs(),
                                        isRunning: isRunning,
                                        isRestPhase: isRestPhase,
                                        targetTimeText:
                                            widget.getTargetTimeText(),
                                        pulseAnim: _zenPulseAnim,
                                        auroraCtrl: _zenAuroraCtrl,
                                        rippleCtrl: widget.rippleCtrl,
                                        handAnim: _zenHandAnim,
                                        dialDiameter: dialDiameter,
                                        overrideDark: isDark,
                                        isZenFullscreen: true,
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(right: 22),
                              child: AnimatedOpacity(
                                duration: const Duration(milliseconds: 450),
                                opacity: _controlsBright ? 0.94 : 0.26,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (int i = 0; i < buttons.length; i++) ...[
                                      if (i > 0) const SizedBox(height: 11),
                                      buttons[i],
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );
                      }

                      return Column(
                        children: [
                          Expanded(
                            child: Center(
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final maxDial = math.min(
                                    constraints.maxWidth * 0.74,
                                    constraints.maxHeight - 64.0,
                                  );
                                  final dialDiameter =
                                  maxDial.clamp(236.0, 326.0);
                                  return GestureDetector(
                                    behavior: HitTestBehavior.translucent,
                                    onDoubleTap: () async {
                                      _wakeControls();
                                      await widget.onToggleStartPause();
                                      if (mounted) setState(() {});
                                    },
                                    child: _ChronographDialView(
                                      remainSecs: widget.getRemainSecs(),
                                      totalSecs: widget.getTotalSecs(),
                                      isRunning: isRunning,
                                      isRestPhase: isRestPhase,
                                      targetTimeText:
                                          widget.getTargetTimeText(),
                                      pulseAnim: _zenPulseAnim,
                                      auroraCtrl: _zenAuroraCtrl,
                                      rippleCtrl: widget.rippleCtrl,
                                      handAnim: _zenHandAnim,
                                      dialDiameter: dialDiameter,
                                      overrideDark: isDark,
                                      isZenFullscreen: true,
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                            child: AnimatedOpacity(
                              duration: const Duration(milliseconds: 450),
                              opacity: _controlsBright ? 0.94 : 0.26,
                              child: Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 10,
                                runSpacing: 10,
                                children: buttons,
                              ),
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
            ),
          ),
        ),
      ),
    );
  }
}

/// 复用的高精密天文台计时表盘组件
class _ChronographDialView extends StatelessWidget {
  final double remainSecs;
  final int totalSecs;
  final bool isRunning;
  final bool isRestPhase;
  final String targetTimeText;
  final Animation<double> pulseAnim;
  final AnimationController auroraCtrl;
  final AnimationController rippleCtrl;
  final Animation<double> handAnim;
  final double dialDiameter;
  final bool? overrideDark;
  final bool isZenFullscreen;

  const _ChronographDialView({
    required this.remainSecs,
    required this.totalSecs,
    required this.isRunning,
    required this.isRestPhase,
    required this.targetTimeText,
    required this.pulseAnim,
    required this.auroraCtrl,
    required this.rippleCtrl,
    required this.handAnim,
    required this.dialDiameter,
    this.overrideDark,
    this.isZenFullscreen = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark =
        overrideDark ?? (Theme.of(context).brightness == Brightness.dark);
    final scaleFactor = dialDiameter / 256.0;
    final outerBoxSize = dialDiameter + (isZenFullscreen ? 64.0 : 28.0);

    final secsInt = remainSecs.ceil().clamp(0, 99999);
    final mm = (secsInt ~/ 60).toString().padLeft(2, '0');
    final ss = (secsInt % 60).toString().padLeft(2, '0');
    final progress = (remainSecs / math.max(1, totalSecs)).clamp(0.0, 1.0);
    final sweepDeg = ((totalSecs - remainSecs) % 60.0) * 6.0;
    final accentColor = isRestPhase
        ? (isDark ? const Color(0xFF34D399) : const Color(0xFF059669))
        : (isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7));

    final targetFontSize = (mm.length >= 3 ? 31.0 : 38.0) * scaleFactor;

    return AnimatedBuilder(
      animation: Listenable.merge([pulseAnim, auroraCtrl, rippleCtrl, handAnim]),
      builder: (context, child) {
        final p = isRunning ? pulseAnim.value : 0.0;
        final scaleAmp = isZenFullscreen ? 0.048 : 0.024;
        final breatheScale = 1.0 + p * scaleAmp;
        final glowAlpha = isRunning
            ? ((isZenFullscreen ? 0.24 : 0.15) +
            p * (isZenFullscreen ? 0.28 : 0.16))
            : 0.0;
        final rippleVal = rippleCtrl.value;
        final handProgress = handAnim.value;
        final inertiaOffset = !isRunning && handProgress > 0
            ? (1.0 - handProgress) * 10.0
            : 0.0;

        return SizedBox(
          width: outerBoxSize,
          height: outerBoxSize,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (rippleCtrl.isAnimating || (rippleVal > 0 && rippleVal < 1))
                Transform.scale(
                  scale: 0.90 + rippleVal * 0.24,
                  child: Container(
                    width: dialDiameter,
                    height: dialDiameter,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFFF59E0B)
                            .withValues(alpha: (1.0 - rippleVal) * 0.65),
                        width: 3.0 * (1.0 - rippleVal) + 0.6,
                      ),
                    ),
                  ),
                ),
              if (isRunning && isZenFullscreen)
                Transform.scale(
                  scale: 1.02 + p * 0.11,
                  child: Container(
                    width: dialDiameter + 4.0,
                    height: dialDiameter + 4.0,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color:
                        accentColor.withValues(alpha: (1.0 - p * 0.72) * 0.26),
                        width: 1.2,
                      ),
                    ),
                  ),
                ),
              if (isRunning)
                Transform.scale(
                  scale: 1.0 + p * (isZenFullscreen ? 0.075 : 0.052),
                  child: Container(
                    width: dialDiameter + 4.0,
                    height: dialDiameter + 4.0,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: accentColor.withValues(
                          alpha: (1.0 - p * 0.55) *
                              (isZenFullscreen ? 0.42 : 0.24),
                        ),
                        width: isZenFullscreen ? 1.6 : 1.3,
                      ),
                    ),
                  ),
                ),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 420),
                opacity: isRunning ? 1.0 : 0.0,
                child: Transform.rotate(
                  angle: auroraCtrl.value * math.pi * 2,
                  child: Container(
                    width: dialDiameter + 12.0,
                    height: dialDiameter + 12.0,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: SweepGradient(
                        colors: isRestPhase
                            ? [
                          const Color(0xFF34D399).withValues(alpha: 0.0),
                          const Color(0xFF34D399)
                              .withValues(alpha: 0.28 + p * 0.14),
                          const Color(0xFF2DD4BF).withValues(alpha: 0.18),
                          const Color(0xFF34D399).withValues(alpha: 0.0),
                        ]
                            : [
                          accentColor.withValues(alpha: 0.0),
                          accentColor.withValues(alpha: 0.28 + p * 0.14),
                          const Color(0xFF38BDF8).withValues(alpha: 0.18),
                          accentColor.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Transform.scale(
                scale: breatheScale,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      if (isRunning)
                        BoxShadow(
                          color: accentColor.withValues(alpha: glowAlpha),
                          blurRadius: isZenFullscreen ? (36 + p * 16) : 28,
                          spreadRadius: isZenFullscreen ? (5 + p * 5) : 4,
                        ),
                      BoxShadow(
                        color: (isDark ? Colors.black : const Color(0xFF0F172A))
                            .withValues(alpha: isDark ? 0.45 : 0.08),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: SizedBox(
                    width: dialDiameter,
                    height: dialDiameter,
                    child: CustomPaint(
                      painter: _ChronographPainter(
                        progress: progress,
                        sweepDeg: sweepDeg + inertiaOffset,
                        handProgress: handProgress,
                        pulseValue: p,
                        isRest: isRestPhase,
                        isRunning: isRunning,
                        dark: isDark,
                      ),
                      child: child,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 46.0 * scaleFactor,
              child: Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: targetFontSize),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  builder: (context, animFontSize, _) {
                    final digitStyle = TextStyle(
                      fontSize: animFontSize,
                      fontWeight: FontWeight.bold,
                      fontFamily: "sans-serif",
                      height: 1.12,
                      letterSpacing: -0.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    );
                    final slotWidth = animFontSize * 0.68;
                    return AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final ch in mm.split(''))
                            _RollingDigit(
                              digit: ch,
                              style: digitStyle,
                              slotWidth: slotWidth,
                            ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Text(":", style: digitStyle),
                          ),
                          for (final ch in ss.split(''))
                            _RollingDigit(
                              digit: ch,
                              style: digitStyle,
                              slotWidth: slotWidth,
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
            SizedBox(height: 5.0 * scaleFactor),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              child: Text(
                isRestPhase
                    ? (isRunning ? "小憩恢复中" : "准备休息")
                    : (isRunning ? "深度心流中" : "准备专注"),
                key: ValueKey<String>("$isRestPhase-$isRunning"),
                style: TextStyle(
                  fontSize: 12.5 * math.sqrt(scaleFactor),
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: accentColor,
                ),
              ),
            ),
            SizedBox(height: 6.0 * scaleFactor),
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: 9.5 * math.sqrt(scaleFactor),
                vertical: 2.5 * math.sqrt(scaleFactor),
              ),
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: isDark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: accentColor.withValues(alpha: 0.28),
                  width: 0.8,
                ),
              ),
              child: Text(
                targetTimeText,
                style: TextStyle(
                  fontSize: 10.8 * math.sqrt(scaleFactor),
                  fontWeight: FontWeight.w600,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.84)
                      : const Color(0xFF334155),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RollingDigit extends StatelessWidget {
  final String digit;
  final TextStyle style;
  final double slotWidth;

  const _RollingDigit({
    required this.digit,
    required this.style,
    required this.slotWidth,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: slotWidth,
      child: ClipRect(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, anim) {
            final isIncoming = child.key == ValueKey<String>(digit);
            final offsetTween = isIncoming
                ? Tween<Offset>(begin: const Offset(0, 0.55), end: Offset.zero)
                : Tween<Offset>(
                begin: const Offset(0, -0.55), end: Offset.zero);
            return FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: offsetTween.animate(anim),
                child: child,
              ),
            );
          },
          child: Center(
            key: ValueKey<String>(digit),
            child: Text(
              digit,
              maxLines: 1,
              softWrap: false,
              style: style,
            ),
          ),
        ),
      ),
    );
  }
}

class _ChronographPainter extends CustomPainter {
  final double progress;
  final double sweepDeg;
  final double handProgress;
  final double pulseValue;
  final bool isRest;
  final bool isRunning;
  final bool dark;

  _ChronographPainter({
    required this.progress,
    required this.sweepDeg,
    required this.handProgress,
    required this.pulseValue,
    required this.isRest,
    required this.isRunning,
    required this.dark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final rOuter = size.width / 2 - 4;
    final rBezelInner = rOuter - 5;
    final rTrack = rOuter - 20;
    final rInner = rOuter - 35;

    final primaryColor = isRest
        ? (dark ? const Color(0xFF10B981) : const Color(0xFF059669))
        : const Color(0xFF0284C7);
    final brightColor = isRest
        ? (dark ? const Color(0xFF6EE7B7) : const Color(0xFF34D399))
        : const Color(0xFF38BDF8);
    final outerRect = Rect.fromCircle(center: center, radius: rOuter);

    final dialBgShader = RadialGradient(
      colors: dark
          ? [
        const Color(0xFF1E293B),
        const Color(0xFF131C2E),
        const Color(0xFF0B1120),
      ]
          : [
        Colors.white,
        const Color(0xFFF8FBFF),
        const Color(0xFFEAF3FF),
      ],
      stops: const [0.0, 0.72, 1.0],
    ).createShader(outerRect);

    canvas.drawCircle(
      center,
      rOuter,
      Paint()
        ..shader = dialBgShader
        ..style = PaintingStyle.fill,
    );

    final bezelShader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: dark
          ? [
        Colors.white.withValues(alpha: 0.34 + pulseValue * 0.16),
        brightColor.withValues(alpha: 0.28 + pulseValue * 0.12),
        Colors.white.withValues(alpha: 0.06),
        brightColor.withValues(alpha: 0.24 + pulseValue * 0.14),
      ]
          : [
        Colors.white,
        brightColor.withValues(alpha: 0.45 + pulseValue * 0.15),
        const Color(0xFF0284C7).withValues(alpha: 0.18),
        Colors.white.withValues(alpha: 0.9),
      ],
      stops: const [0.0, 0.35, 0.72, 1.0],
    ).createShader(outerRect);

    canvas.drawCircle(
      center,
      rOuter,
      Paint()
        ..shader = bezelShader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    canvas.drawCircle(
      center,
      rBezelInner,
      Paint()
        ..color = (dark ? Colors.white : const Color(0xFF0F172A))
            .withValues(alpha: 0.06)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );

    final elapsedFraction = 1.0 - progress;
    for (int i = 0; i < 60; i++) {
      final tickFraction = i / 60.0;
      final isPassed = tickFraction < elapsedFraction;
      final isQuarter = i % 15 == 0;
      final isMajor = i % 5 == 0;
      final ang = (i * 6.0 - 90.0) * math.pi / 180.0;

      if (isQuarter) {
        final dir = Offset(math.cos(ang), math.sin(ang));
        final perp = Offset(-math.sin(ang), math.cos(ang));
        final tipOuter = center + dir * (rBezelInner - 1.5);
        final tipInner = center + dir * (rBezelInner - 11.5);
        final mid = center + dir * (rBezelInner - 6.5);
        final markerPath = Path()
          ..moveTo(tipOuter.dx, tipOuter.dy)
          ..lineTo(mid.dx + perp.dx * 2.3, mid.dy + perp.dy * 2.3)
          ..lineTo(tipInner.dx, tipInner.dy)
          ..lineTo(mid.dx - perp.dx * 2.3, mid.dy - perp.dy * 2.3)
          ..close();

        canvas.drawPath(
          markerPath,
          Paint()
            ..color = isPassed
                ? (dark ? Colors.white : Colors.black).withValues(alpha: 0.22)
                : brightColor.withValues(alpha: 0.88 + pulseValue * 0.12),
        );
      } else {
        final len = isMajor ? 8.5 : 4.8;
        final p1 = Offset(
          center.dx + math.cos(ang) * (rBezelInner - len),
          center.dy + math.sin(ang) * (rBezelInner - len),
        );
        final p2 = Offset(
          center.dx + math.cos(ang) * (rBezelInner - 1.5),
          center.dy + math.sin(ang) * (rBezelInner - 1.5),
        );

        final tickColor = isPassed
            ? (dark ? Colors.white : Colors.black)
            .withValues(alpha: isMajor ? 0.16 : 0.07)
            : (dark ? Colors.white : Colors.black)
            .withValues(alpha: isMajor ? 0.52 : 0.22);

        canvas.drawLine(
          p1,
          p2,
          Paint()
            ..color = tickColor
            ..strokeCap = StrokeCap.round
            ..strokeWidth = isMajor ? 1.35 : 0.85,
        );
      }
    }

    _drawCardinalNumerals(canvas, center, rInner - 9);

    final trackRect = Rect.fromCircle(center: center, radius: rTrack);
    canvas.drawCircle(
      center,
      rTrack,
      Paint()
        ..color = primaryColor.withValues(alpha: dark ? 0.15 : 0.10)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.5,
    );

    if (progress > 0.001) {
      final sweepAngle = math.pi * 2 * progress;

      if (isRunning) {
        canvas.drawArc(
          trackRect,
          -math.pi / 2,
          sweepAngle,
          false,
          Paint()
            ..color = brightColor.withValues(alpha: 0.20 + pulseValue * 0.16)
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 11.0
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
        );
      }

      final gradientShader = SweepGradient(
        colors: [
          primaryColor.withValues(alpha: 0.42),
          primaryColor,
          brightColor,
        ],
        stops: const [0.0, 0.62, 1.0],
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(trackRect);

      canvas.drawArc(
        trackRect,
        -math.pi / 2,
        sweepAngle,
        false,
        Paint()
          ..shader = gradientShader
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 5.5,
      );

      final headAng = -math.pi / 2 + sweepAngle;
      final headPos = Offset(
        center.dx + math.cos(headAng) * rTrack,
        center.dy + math.sin(headAng) * rTrack,
      );
      canvas.drawCircle(
        headPos,
        isRunning ? (7.2 + pulseValue * 2.0) : 5.2,
        Paint()
          ..color = brightColor.withValues(
              alpha: isRunning ? (0.36 + pulseValue * 0.18) : 0.20),
      );
      canvas.drawCircle(
        headPos,
        3.2,
        Paint()..color = Colors.white,
      );
    }

    canvas.drawCircle(
      center,
      rInner,
      Paint()
        ..color = (dark ? Colors.white : const Color(0xFF0F172A))
            .withValues(alpha: 0.08)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    canvas.drawCircle(
      center,
      rInner - 3.5,
      Paint()
        ..color = (dark ? Colors.white : const Color(0xFF0F172A))
            .withValues(alpha: 0.04)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7,
    );

    if (handProgress > 0.001) {
      _drawOrbitalBezelPointer(canvas, center, rInner, handProgress);
    }
  }

  void _drawCardinalNumerals(Canvas canvas, Offset center, double radius) {
    const labels = ["60", "15", "30", "45"];
    for (int i = 0; i < 4; i++) {
      final ang = (i * 90.0 - 90.0) * math.pi / 180.0;
      final pos = Offset(
        center.dx + math.cos(ang) * radius,
        center.dy + math.sin(ang) * radius,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: labels[i],
          style: TextStyle(
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: (dark ? Colors.white : const Color(0xFF334155))
                .withValues(alpha: i == 0 ? 0.48 : 0.30),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
    }
  }

  Path _buildTaperedRibbonPath({
    required Offset center,
    required double radius,
    required double headRad,
    required double sweepRad,
    required double maxHalfWidth,
    int segments = 32,
  }) {
    final outerPts = <Offset>[];
    final innerPts = <Offset>[];
    final startRad = headRad - sweepRad;

    for (int i = 0; i <= segments; i++) {
      final u = i / segments;
      final ang = startRad + sweepRad * u;
      final hw = maxHalfWidth * math.pow(u, 1.75);
      final cosA = math.cos(ang);
      final sinA = math.sin(ang);
      outerPts.add(Offset(
        center.dx + cosA * (radius + hw),
        center.dy + sinA * (radius + hw),
      ));
      innerPts.add(Offset(
        center.dx + cosA * (radius - hw),
        center.dy + sinA * (radius - hw),
      ));
    }

    final path = Path()..moveTo(outerPts.first.dx, outerPts.first.dy);
    for (int i = 1; i < outerPts.length; i++) {
      path.lineTo(outerPts[i].dx, outerPts[i].dy);
    }
    for (int i = innerPts.length - 1; i >= 0; i--) {
      path.lineTo(innerPts[i].dx, innerPts[i].dy);
    }
    path.close();
    return path;
  }

  void _drawOrbitalBezelPointer(
      Canvas canvas, Offset center, double rInner, double t) {
    final rad = (sweepDeg - 90.0) * math.pi / 180.0;
    final dir = Offset(math.cos(rad), math.sin(rad));
    final perp = Offset(-math.sin(rad), math.cos(rad));
    final alpha = t.clamp(0.0, 1.0);

    final pointerColor = isRest
        ? (dark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488))
        : (dark ? const Color(0xFFFBBF24) : const Color(0xFFF59E0B));
    final tipGlowColor = isRest
        ? (dark ? const Color(0xFFCCFBF1) : const Color(0xFFA7F3D0))
        : (dark ? const Color(0xFFFEF08A) : const Color(0xFFFDE68A));

    final breatheArc = 60.0 + pulseValue * 12.0;
    final trailSweep = (breatheArc * t) * math.pi / 180.0;
    if (trailSweep > 0.015) {
      final trailRadius = rInner + 2.0 * t;
      final startAng = rad - trailSweep;
      final boundingRect =
      Rect.fromCircle(center: center, radius: trailRadius + 6);

      final bloomPath = _buildTaperedRibbonPath(
        center: center,
        radius: trailRadius,
        headRad: rad,
        sweepRad: trailSweep,
        maxHalfWidth: 4.5 * t,
      );
      final bloomShader = SweepGradient(
        startAngle: 0.0,
        endAngle: trailSweep,
        colors: [
          pointerColor.withValues(alpha: 0.0),
          pointerColor.withValues(alpha: 0.03 * alpha),
          pointerColor.withValues(alpha: (dark ? 0.22 : 0.16) * alpha),
        ],
        stops: const [0.0, 0.45, 1.0],
        transform: GradientRotation(startAng),
      ).createShader(boundingRect);
      canvas.drawPath(bloomPath, Paint()..shader = bloomShader);

      final corePath = _buildTaperedRibbonPath(
        center: center,
        radius: trailRadius,
        headRad: rad,
        sweepRad: trailSweep,
        maxHalfWidth: 1.85 * t,
      );
      final coreShader = SweepGradient(
        startAngle: 0.0,
        endAngle: trailSweep,
        colors: [
          pointerColor.withValues(alpha: 0.0),
          pointerColor.withValues(alpha: (dark ? 0.16 : 0.11) * alpha),
          pointerColor.withValues(alpha: (dark ? 0.48 : 0.40) * alpha),
          tipGlowColor.withValues(alpha: (dark ? 0.84 : 0.72) * alpha),
        ],
        stops: const [0.0, 0.40, 0.82, 1.0],
        transform: GradientRotation(startAng),
      ).createShader(boundingRect);
      canvas.drawPath(corePath, Paint()..shader = coreShader);
    }

    final baseCenter = center + dir * (rInner - 1.2 * t);
    final midCenter = center + dir * (rInner + 2.4 * t);
    final outerTip = center + dir * (rInner + 9.8 * t);
    final halfWidth = 3.0 * t;
    final leftWing = midCenter + perp * halfWidth;
    final rightWing = midCenter - perp * halfWidth;

    final leftFacet = Path()
      ..moveTo(baseCenter.dx, baseCenter.dy)
      ..lineTo(leftWing.dx, leftWing.dy)
      ..lineTo(outerTip.dx, outerTip.dy)
      ..close();

    final rightFacet = Path()
      ..moveTo(baseCenter.dx, baseCenter.dy)
      ..lineTo(rightWing.dx, rightWing.dy)
      ..lineTo(outerTip.dx, outerTip.dy)
      ..close();

    canvas.drawPath(
      leftFacet,
      Paint()..color = tipGlowColor.withValues(alpha: 0.96 * alpha),
    );
    canvas.drawPath(
      rightFacet,
      Paint()..color = pointerColor.withValues(alpha: 0.94 * alpha),
    );

    canvas.drawCircle(
      midCenter,
      (6.5 + pulseValue * 1.6) * t,
      Paint()
        ..color =
        tipGlowColor.withValues(alpha: (0.32 + pulseValue * 0.16) * alpha),
    );
    canvas.drawCircle(
      midCenter,
      1.5 * t,
      Paint()..color = Colors.white.withValues(alpha: 0.98 * alpha),
    );
  }

  @override
  bool shouldRepaint(covariant _ChronographPainter old) =>
      old.progress != progress ||
          old.sweepDeg != sweepDeg ||
          old.handProgress != handProgress ||
          old.pulseValue != pulseValue ||
          old.isRest != isRest ||
          old.isRunning != isRunning ||
          old.dark != dark;
}

/// 隐藏彩蛋：从屏幕顶部柔和飘落的彩色丝带纸屑（3.8 秒自动清理，零后台开销）
class _ConfettiRibbonOverlay extends StatefulWidget {
  final VoidCallback onComplete;

  const _ConfettiRibbonOverlay({required this.onComplete});

  @override
  State<_ConfettiRibbonOverlay> createState() => _ConfettiRibbonOverlayState();
}

class _ConfettiRibbonOverlayState extends State<_ConfettiRibbonOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3800),
  );
  late final List<_RibbonParticle> _particles;

  @override
  void initState() {
    super.initState();
    final rng = math.Random();
    const palette = [
      Color(0xFF38BDF8), // 天青蓝
      Color(0xFF34D399), // 翡翠绿
      Color(0xFFFB7185), // 珊瑚粉
      Color(0xFFFBBF24), // 暖琥珀
      Color(0xFFA78BFA), // 淡紫罗兰
      Color(0xFFF8FAFC), // 珍珠白
    ];
    _particles = List.generate(52, (i) {
      return _RibbonParticle(
        xFrac: rng.nextDouble(),
        delay: rng.nextDouble() * 0.28,
        speed: 0.72 + rng.nextDouble() * 0.62,
        width: 5.5 + rng.nextDouble() * 5.0,
        height: 14.0 + rng.nextDouble() * 14.0,
        swayAmp: 14.0 + rng.nextDouble() * 28.0,
        swayFreq: 2.0 + rng.nextDouble() * 3.0,
        phase: rng.nextDouble() * math.pi * 2,
        spinSpeed: (rng.nextBool() ? 1 : -1) * (4.0 + rng.nextDouble() * 6.0),
        tiltAngle: (rng.nextDouble() - 0.5) * 0.9,
        color: palette[i % palette.length],
        isDiamond: i % 5 == 0,
      );
    });
    _ctrl.forward().whenComplete(() {
      if (mounted) widget.onComplete();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) => CustomPaint(
            painter: _ConfettiRibbonPainter(
              progress: _ctrl.value,
              particles: _particles,
            ),
          ),
        ),
      ),
    );
  }
}

class _RibbonParticle {
  final double xFrac;
  final double delay;
  final double speed;
  final double width;
  final double height;
  final double swayAmp;
  final double swayFreq;
  final double phase;
  final double spinSpeed;
  final double tiltAngle;
  final Color color;
  final bool isDiamond;

  const _RibbonParticle({
    required this.xFrac,
    required this.delay,
    required this.speed,
    required this.width,
    required this.height,
    required this.swayAmp,
    required this.swayFreq,
    required this.phase,
    required this.spinSpeed,
    required this.tiltAngle,
    required this.color,
    required this.isDiamond,
  });
}

class _ConfettiRibbonPainter extends CustomPainter {
  final double progress;
  final List<_RibbonParticle> particles;

  _ConfettiRibbonPainter({
    required this.progress,
    required this.particles,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final globalFade = progress > 0.78
        ? ((1.0 - progress) / 0.22).clamp(0.0, 1.0)
        : 1.0;
    if (globalFade <= 0.01) return;

    final paint = Paint()..style = PaintingStyle.fill;

    for (final p in particles) {
      final localT = ((progress - p.delay) / (1.0 - p.delay)).clamp(0.0, 1.0);
      if (localT <= 0.0) continue;

      final easeT = localT * (1.0 + 0.12 * math.sin(localT * math.pi));
      final y = -36.0 + easeT * (size.height * 0.92 + 72.0) * p.speed;
      if (y > size.height + 40.0) continue;

      final sway = math.sin(localT * math.pi * p.swayFreq + p.phase) * p.swayAmp;
      final x = p.xFrac * size.width + sway;
      final flip = math.cos(localT * math.pi * p.spinSpeed + p.phase);
      final fadeIn = (localT * 6.0).clamp(0.0, 1.0);
      final alpha = (fadeIn * globalFade * 0.90).clamp(0.0, 1.0);

      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(
        p.tiltAngle + math.sin(localT * math.pi * 2.5 + p.phase) * 0.65,
      );

      paint.color = p.color.withValues(alpha: alpha);

      if (p.isDiamond) {
        final r = p.width * 0.95;
        final path = Path()
          ..moveTo(0, -r)
          ..lineTo(r * flip.abs().clamp(0.2, 1.0), 0)
          ..lineTo(0, r)
          ..lineTo(-r * flip.abs().clamp(0.2, 1.0), 0)
          ..close();
        canvas.drawPath(path, paint);
      } else {
        // 微微弯曲飘动的彩色丝带
        final w = (p.width * flip.abs()).clamp(1.6, p.width);
        final h = p.height;
        final curve = math.sin(localT * math.pi * 5.0 + p.phase) * 3.2;
        final ribbon = Path()
          ..moveTo(-w / 2, -h / 2)
          ..quadraticBezierTo(curve, 0, -w / 2 + curve * 0.4, h / 2)
          ..lineTo(w / 2 + curve * 0.4, h / 2)
          ..quadraticBezierTo(w + curve, 0, w / 2, -h / 2)
          ..close();
        canvas.drawPath(ribbon, paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiRibbonPainter old) =>
      old.progress != progress;
}
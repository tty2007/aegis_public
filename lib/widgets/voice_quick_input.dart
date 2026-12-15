import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import '../services/auth_space_service.dart';
import '../services/haptic_engine.dart';
import 'golden_toast.dart';
import 'romantic_heart_overlay.dart';

class ParsedVoiceCommand {
  final String cleanTitle;
  final bool isSchedule;
  final DateTime date;
  final String timeRange;
  final String? deadlineText;

  const ParsedVoiceCommand({
    required this.cleanTitle,
    required this.isSchedule,
    required this.date,
    required this.timeRange,
    this.deadlineText,
  });
}

/// 本地极速解析器（同步支持 DDL 截止词与强制规则，作为断网或超时的兜底）
class ChineseVoiceParser {
  static ParsedVoiceCommand parse(String rawText) {
    var text = rawText.trim();
    final now = DateTime.now();
    var targetDate = DateTime(now.year, now.month, now.day);
    bool hasDate = false;
    bool hasTime = false;
    int hour = 9;
    int minute = 0;

    final forceTodoReg = RegExp(r'(?:加到待办|记为待办|添加待办|放到待办|存入待办|待办事项)');
    final forceScheduleReg = RegExp(r'(?:记为日程|加到日程|加到日历|添加日程|放到日程|安排日程)');
    final ddlCueReg = RegExp(r'(?:之前|以前|前|截止|最晚|ddl|DDL)');

    final bool forceTodo = forceTodoReg.hasMatch(text);
    final bool forceSchedule = !forceTodo && forceScheduleReg.hasMatch(text);
    final bool hasDdlCue = !forceSchedule && ddlCueReg.hasMatch(text);

    text = text
        .replaceAll(forceTodoReg, "")
        .replaceAll(forceScheduleReg, "")
        .replaceAll(RegExp(r'^[，,。：:\s]+'), '')
        .trim();

    if (forceTodo || hasDdlCue) {
      final cleanDdlTitle = text
          .replaceAll(RegExp(r'^(?:帮我|请)?(?:提醒我|记一下|记录|安排|记得)\s*'), '')
          .replaceAll(RegExp(r'^[，,。、：:\s]+|[，,。、：:\s]+$'), '')
          .trim();

      return ParsedVoiceCommand(
        cleanTitle: cleanDdlTitle.isEmpty ? rawText.trim() : cleanDdlTitle,
        isSchedule: false,
        date: targetDate,
        timeRange: "全天",
        deadlineText: hasDdlCue ? "含截止时间" : null,
      );
    }

    final mdMatch = RegExp(r'(\d{1,2})月(\d{1,2})[日号]?').firstMatch(text);
    if (mdMatch != null) {
      final m = int.tryParse(mdMatch.group(1) ?? '') ?? now.month;
      final d = int.tryParse(mdMatch.group(2) ?? '') ?? now.day;
      var year = now.year;
      final candidate = DateTime(year, m.clamp(1, 12), d.clamp(1, 31));
      if (candidate.isBefore(DateTime(now.year, now.month, now.day))) {
        year += 1;
      }
      targetDate = DateTime(year, m.clamp(1, 12), d.clamp(1, 31));
      hasDate = true;
      text = text.replaceFirst(mdMatch.group(0)!, "");
    }

    if (text.contains("大后天")) {
      targetDate = targetDate.add(const Duration(days: 3));
      hasDate = true;
      text = text.replaceAll("大后天", "");
    } else if (text.contains("后天")) {
      targetDate = targetDate.add(const Duration(days: 2));
      hasDate = true;
      text = text.replaceAll("后天", "");
    } else if (text.contains("明天")) {
      targetDate = targetDate.add(const Duration(days: 1));
      hasDate = true;
      text = text.replaceAll("明天", "");
    } else if (text.contains("今天") || text.contains("今晚")) {
      hasDate = true;
      text = text.replaceAll("今天", "");
    }

    final weekMatch = RegExp(r'(下)?(?:周|星期)([一二三四五六日天])').firstMatch(text);
    if (weekMatch != null) {
      final isNextWeek = weekMatch.group(1) != null;
      const map = {"一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "日": 7, "天": 7};
      final targetWd = map[weekMatch.group(2)] ?? now.weekday;
      int diff = targetWd - now.weekday;
      if (diff <= 0 || isNextWeek) diff += 7;
      targetDate = DateTime(now.year, now.month, now.day).add(Duration(days: diff));
      hasDate = true;
      text = text.replaceFirst(weekMatch.group(0)!, "");
    }

    final timeMatch = RegExp(
      r'(凌晨|早上|上午|中午|下午|晚上|今晚)?\s*([0-9]{1,2}|[一二两三四五六七八九十]{1,3})\s*[点时:：]\s*(半|[0-9]{1,2}|[一二三四五六七八九十]{1,3})?\s*分?',
    ).firstMatch(text);

    if (timeMatch != null) {
      final period = timeMatch.group(1) ?? "";
      final rawH = timeMatch.group(2) ?? "9";
      final rawM = timeMatch.group(3) ?? "";

      int parsedH = _cnOrDigitToInt(rawH);
      if ((period == "下午" || period == "晚上" || period == "今晚") && parsedH < 12) {
        parsedH += 12;
      } else if (period == "中午" && parsedH < 11) {
        parsedH += 12;
      }
      hour = parsedH.clamp(0, 23);

      if (rawM == "半") {
        minute = 30;
      } else if (rawM.isNotEmpty) {
        minute = _cnOrDigitToInt(rawM).clamp(0, 59);
      }

      hasTime = true;
      text = text.replaceFirst(timeMatch.group(0)!, "");
    }

    text = text
        .replaceAll(RegExp(r'^[，,。、：:\s]+'), '')
        .replaceAll(RegExp(r'^(?:帮我|请)?(?:提醒我|记一下|记录|安排|记得)\s*'), '')
        .replaceAll(RegExp(r'^[，,。、：:\s]+|[，,。、：:\s]+$'), '')
        .trim();

    if (text.isEmpty) text = rawText.trim();

    String timeRange = "全天";
    if (hasTime) {
      final endH = (hour + 1).clamp(0, 23);
      final sH = hour.toString().padLeft(2, '0');
      final sM = minute.toString().padLeft(2, '0');
      final eH = endH.toString().padLeft(2, '0');
      timeRange = "$sH:$sM - $eH:$sM";
    }

    return ParsedVoiceCommand(
      cleanTitle: text,
      isSchedule: forceSchedule ? true : (hasDate || hasTime),
      date: targetDate,
      timeRange: timeRange,
    );
  }

  static int _cnOrDigitToInt(String s) {
    final direct = int.tryParse(s);
    if (direct != null) return direct;
    const digits = {"零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9};
    if (s == "十") return 10;
    if (s.startsWith("十")) return 10 + (digits[s.substring(1)] ?? 0);
    if (s.endsWith("十")) return (digits[s.substring(0, 1)] ?? 1) * 10;
    if (s.contains("十")) {
      final parts = s.split("十");
      return (digits[parts[0]] ?? 1) * 10 + (digits[parts[1]] ?? 0);
    }
    return digits[s] ?? 9;
  }
}

/// 高精度语音转写 + 支持 DDL 待办与强制规则的 LLM 语义提取服务
class CloudSpeechService {
  static const String apiKey = "pk-fvlnngjtsdpuaqubzlhrnlyciozltltzttpjvlvuqurpqgjy";
  static const String baseUrl = "https://api.siliconflow.cn/v1";
  static const String asrModel = "TeleAI/TeleSpeechASR";
  static const String llmModel = "Qwen/Qwen3-32B";

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 15),
    ),
  );

  static Future<void> warmUpConnection() async {
    try {
      await _dio
          .get(
        "$baseUrl/models",
        options: Options(
          headers: {"Authorization": "Bearer ${apiKey.trim()}"},
          validateStatus: (_) => true,
        ),
      )
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  static Future<String> transcribe(String filePath) async {
    final file = File(filePath);
    if (!await file.exists() || await file.length() < 150) {
      throw Exception("录音时间过短或文件为空");
    }

    final cleanKey = apiKey.trim();
    final formData = FormData.fromMap({
      "file": await MultipartFile.fromFile(filePath, filename: "voice.m4a"),
      "model": asrModel,
    });

    try {
      final resp = await _dio.post(
        "$baseUrl/audio/transcriptions",
        data: formData,
        options: Options(
          headers: {"Authorization": "Bearer $cleanKey"},
        ),
      );

      final data = resp.data;
      String raw = "";
      if (data is Map) {
        raw = (data["text"] ?? "").toString().trim();
      } else if (data != null) {
        raw = data.toString().trim();
      }
      return raw.replaceAll(RegExp(r'<\|[^|]+\|>'), '').trim();
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      final body = e.response?.data;
      String serverDetail = "";
      if (body is Map) {
        serverDetail = (body["message"] ?? body["error"] ?? body).toString();
      } else if (body != null) {
        serverDetail = body.toString();
      }
      throw Exception("HTTP ${code ?? e.type.name}: $serverDetail");
    }
  }

  static Future<ParsedVoiceCommand> understandCommand(String rawTranscript) async {
    final now = DateTime.now();
    const weekdays = ["", "周一", "周二", "周三", "周四", "周五", "周六", "周日"];
    final todayStr =
        "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} (${weekdays[now.weekday]})";
    final currentTimeStr =
        "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";

    final systemPrompt = '''
你是中文语音助手的语义纠错与任务提取引擎。当前日期：$todayStr，当前时间：$currentTimeStr。
输入是一段中文语音识别（ASR）原始文本，可能存在同音错别字或口语冗余（如“去快地”->“取快递”，“交宝告”->“交报告”，“买三乃”->“买酸奶”）。

请先还原说话人原本想表达的正确中文句子，再严格按以下优先级规则提取为 JSON：

【最高优先级：显式指令与 DDL 截止待办规则】
- 规则 A（强制待办）：若用户明确说出“加到待办”、“记为待办”、“添加待办”、“放到待办”或“待办事项”，is_schedule 必须设为 false。若句中包含截止时间，提取到 deadline 字段（如 "12月11日 17:00 截止"），否则 deadline 为 ""。
- 规则 B（DDL 截止待办）：若用户未要求“记为日程”，但使用了截止语气词（如“...前”、“...之前”、“截止到”、“最晚...”、“DDL是...”），例如“周五下午五点前交实验报告”或“明天晚上八点之前报名”，这属于带 DDL 的待办事项！此时 is_schedule 必须设为 false，title 只保留事项核心动作（如“交实验报告”），deadline 填写标准化截止时间（如“12月11日 17:00 截止”）。
- 规则 C（强制日程）：若用户明确说出“记为日程”、“加到日程”、“加到日历”、“添加日程”或“安排日程”，即使未提时间也必须设 is_schedule = true（未指定日期填今天，未指定时刻填 "全天"），deadline 填 ""。

【默认时间判断规则（未触发规则 A、B、C 时生效）】
1. is_schedule：明确在某个时间点/时间段发生的事件（如“明天下午三点开组会”、“周六去体检”），设为 true；没有任何时间线索的纯任务（如“买牛奶”），设为 false。
2. date：格式 YYYY-MM-DD（非日程时填今天日期）。
3. time_range：未指定具体时刻填 "全天"；只说了开始时间（如“下午三点”）默认加1小时输出 "15:00 - 16:00"；说了起止时间（如“两点到四点半”）输出 "14:00 - 16:30"。
4. title：纠错后的干净事项描述（去掉时间词、DDL 词和“提醒我/帮我记一下”等指令词）。
5. deadline：仅在规则 A 或 B 且存在截止时间时输出格式化截止时间（如 "12月11日 17:00 截止"），其他情况输出 ""。

严格只输出合法 JSON，不要输出任何额外解释或代码块：
{"title":"纠错后的事项","is_schedule":false,"date":"YYYY-MM-DD","time_range":"全天","deadline":""}
''';

    try {
      final resp = await _dio
          .post(
        "$baseUrl/chat/completions",
        data: {
          "model": llmModel,
          "temperature": 0.1,
          "max_tokens": 180,
          "enable_thinking": false,
          "messages": [
            {"role": "system", "content": systemPrompt},
            {"role": "user", "content": rawTranscript},
          ],
        },
        options: Options(
          headers: {
            "Authorization": "Bearer ${apiKey.trim()}",
            "Content-Type": "application/json",
          },
        ),
      )
          .timeout(const Duration(seconds: 6));

      final data = resp.data;
      if (data is Map && data["choices"] is List && (data["choices"] as List).isNotEmpty) {
        final content = (data["choices"][0]["message"]["content"] ?? "").toString().trim();
        final cleanedJson = content
            .replaceAll(RegExp(r'^```json\s*|^```\s*|```$'), '')
            .trim();
        final parsedMap = jsonDecode(cleanedJson);
        if (parsedMap is Map) {
          final title = (parsedMap["title"] ?? "").toString().trim();
          final isSchedule = parsedMap["is_schedule"] == true;
          final dateStr = (parsedMap["date"] ?? "").toString().trim();
          final timeRange = (parsedMap["time_range"] ?? "全天").toString().trim();
          final deadline = (parsedMap["deadline"] ?? "").toString().trim();

          final parts = dateStr.split("-");
          DateTime parsedDate = DateTime(now.year, now.month, now.day);
          if (parts.length == 3) {
            final y = int.tryParse(parts[0]) ?? now.year;
            final m = int.tryParse(parts[1]) ?? now.month;
            final d = int.tryParse(parts[2]) ?? now.day;
            parsedDate = DateTime(y, m.clamp(1, 12), d.clamp(1, 31));
          }

          if (title.isNotEmpty) {
            return ParsedVoiceCommand(
              cleanTitle: title,
              isSchedule: isSchedule,
              date: parsedDate,
              timeRange: timeRange.isEmpty ? "全天" : timeRange,
              deadlineText: deadline.isEmpty ? null : deadline,
            );
          }
        }
      }
    } catch (_) {}

    return ChineseVoiceParser.parse(rawTranscript);
  }
}

/// 独立的语音状态悬浮气泡组件（由外层 Stack 独立定位，绝不撑宽挤压按钮坐标）
class VoiceStatusBubble extends StatelessWidget {
  final String text;
  final bool isRecording;
  final bool cancelOnRelease;

  const VoiceStatusBubble({
    super.key,
    required this.text,
    required this.isRecording,
    this.cancelOnRelease = false,
  });

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    final Color activeColor = cancelOnRelease
        ? const Color(0xFFEF4444)
        : (isRecording ? const Color(0xFFF43F5E) : accent);

    return Container(
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cancelOnRelease
            ? const Color(0xFFEF4444)
            : (isDark ? const Color(0xFF1E293B) : Colors.white),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: activeColor.withValues(alpha: 0.55),
        ),
        boxShadow: [
          BoxShadow(
            color: activeColor.withValues(alpha: 0.24),
            blurRadius: 16,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isRecording) ...[
            Icon(
              cancelOnRelease ? Icons.undo_rounded : Icons.graphic_eq_rounded,
              size: 16,
              color: cancelOnRelease ? Colors.white : activeColor,
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: cancelOnRelease ? Colors.white : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 纯粹的 52×52 圆形可拖动语音悬浮球
class VoiceMicFab extends StatefulWidget {
  final String userRole;
  final Future<void> Function(ParsedVoiceCommand cmd) onParsedCommand;
  final Future<void> Function()? onLoveEasterEggTriggered;
  final void Function(Offset delta)? onDragUpdate;
  final VoidCallback? onDragEnd;
  final void Function(String tip, bool isRecording, bool cancelOnRelease)?
  onStatusChanged;

  const VoiceMicFab({
    super.key,
    required this.userRole,
    required this.onParsedCommand,
    this.onLoveEasterEggTriggered,
    this.onDragUpdate,
    this.onDragEnd,
    this.onStatusChanged,
  });

  @override
  State<VoiceMicFab> createState() => _VoiceMicFabState();
}

class _VoiceMicFabState extends State<VoiceMicFab>
    with SingleTickerProviderStateMixin {
  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Amplitude>? _ampSub;
  Timer? _maxDurationTimer;

  bool _isStarting = false;
  bool _isRecording = false;
  bool _isTranscribing = false;
  bool _isHoldMode = false;
  bool _cancelOnRelease = false;

  Offset? _pointerDownPos;
  bool _isDragging = false;

  bool _hasDetectedSpeech = false;
  DateTime? _silenceStartTime;

  late final AnimationController _waveCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void dispose() {
    _cleanupMonitors();
    _recorder.dispose();
    _waveCtrl.dispose();
    super.dispose();
  }

  void _updateStatus(String tip) {
    widget.onStatusChanged?.call(tip, _isRecording, _cancelOnRelease);
  }

  void _cleanupMonitors() {
    _ampSub?.cancel();
    _ampSub = null;
    _maxDurationTimer?.cancel();
    _maxDurationTimer = null;
  }

  Future<void> _onTap() async {
    if (_isDragging || _isStarting || _isTranscribing) return;
    if (_isRecording) {
      await _stopAndTranscribe();
    } else {
      await _startRecording(holdMode: false);
    }
  }

  Future<void> _onLongPressStart(LongPressStartDetails details) async {
    if (_isDragging || _isStarting || _isTranscribing || _isRecording) return;
    await _startRecording(holdMode: true);
  }

  void _onLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (!_isRecording || !_isHoldMode) return;
    final shouldCancel = details.offsetFromOrigin.dy < -55.0;
    if (shouldCancel != _cancelOnRelease) {
      unawaited(HapticEngine.instance.lightTap());
      setState(() => _cancelOnRelease = shouldCancel);
      _updateStatus(
        shouldCancel ? "松开手指，取消发送" : "正在聆听... 松开发送，上滑取消",
      );
    }
  }

  Future<void> _onLongPressEnd(LongPressEndDetails details) async {
    if (!_isHoldMode) return;
    if (_isStarting) {
      _cancelOnRelease = true;
      return;
    }
    if (!_isRecording) return;

    if (_cancelOnRelease) {
      await _cancelRecording();
    } else {
      await _stopAndTranscribe();
    }
  }

  Future<void> _startRecording({required bool holdMode}) async {
    unawaited(HapticEngine.instance.lightTap());
    unawaited(CloudSpeechService.warmUpConnection());

    setState(() {
      _isStarting = true;
      _isHoldMode = holdMode;
      _cancelOnRelease = false;
      _hasDetectedSpeech = false;
      _silenceStartTime = null;
    });
    _updateStatus("正在启动麦克风...");

    try {
      final hasPerm = await _recorder.hasPermission();
      if (!hasPerm) {
        if (mounted) {
          showGoldenToast(context, "缺少麦克风权限", "请在手机设置中允许 Aegis 使用麦克风");
        }
        return;
      }

      final dir = await getTemporaryDirectory();
      final path =
          "${dir.path}/aegis_voice_${DateTime.now().millisecondsSinceEpoch}.m4a";

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          sampleRate: 16000,
          bitRate: 64000,
          numChannels: 1,
        ),
        path: path,
      );

      if (_isHoldMode && _cancelOnRelease) {
        final tempPath = await _recorder.stop();
        if (tempPath != null && tempPath.isNotEmpty) {
          unawaited(File(tempPath).delete().catchError((_) => File(tempPath)));
        }
        return;
      }

      if (!mounted) return;
      setState(() => _isRecording = true);
      _updateStatus(
        holdMode ? "正在聆听... 松开发送，上滑取消" : "正在聆听，说完停顿 2 秒自动发送...",
      );
      _waveCtrl.repeat(reverse: true);

      _startSilenceDetector();

      _maxDurationTimer = Timer(const Duration(seconds: 30), () {
        if (_isRecording && !_isTranscribing) {
          unawaited(_stopAndTranscribe());
        }
      });
    } catch (e) {
      if (mounted) {
        showGoldenToast(
            context, "启动录音失败", e.toString().replaceFirst("Exception: ", ""));
      }
    } finally {
      if (mounted) {
        setState(() => _isStarting = false);
        if (!_isRecording && !_isTranscribing) {
          _updateStatus("");
        }
      }
    }
  }

  void _startSilenceDetector() {
    _cleanupMonitors();
    _ampSub = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 200))
        .listen((amp) {
      if (!_isRecording || _isTranscribing || _cancelOnRelease) return;

      const double speechThresholdDb = -38.0;
      const Duration autoStopSilenceDuration = Duration(milliseconds: 2200);

      if (amp.current > speechThresholdDb) {
        _hasDetectedSpeech = true;
        _silenceStartTime = null;
      } else if (_hasDetectedSpeech) {
        _silenceStartTime ??= DateTime.now();
        final silentFor = DateTime.now().difference(_silenceStartTime!);
        if (silentFor >= autoStopSilenceDuration) {
          _cleanupMonitors();
          unawaited(_stopAndTranscribe());
        }
      }
    });
  }

  Future<void> _cancelRecording() async {
    _cleanupMonitors();
    _waveCtrl.stop();
    _waveCtrl.reset();

    setState(() {
      _isRecording = false;
      _isHoldMode = false;
      _cancelOnRelease = false;
    });
    _updateStatus("");

    try {
      final audioPath = await _recorder.stop();
      if (audioPath != null && audioPath.isNotEmpty) {
        unawaited(File(audioPath).delete().catchError((_) => File(audioPath)));
      }
    } catch (_) {}
  }

  Future<void> _stopAndTranscribe() async {
    if (!_isRecording) return;
    _cleanupMonitors();
    _waveCtrl.stop();
    _waveCtrl.reset();

    final wasHoldMode = _isHoldMode;
    setState(() {
      _isRecording = false;
      _isHoldMode = false;
      _cancelOnRelease = false;
      _isTranscribing = true;
    });
    _updateStatus("正在收尾并识别...");

    try {
      if (wasHoldMode) {
        await Future.delayed(const Duration(milliseconds: 250));
      }
      final audioPath = await _recorder.stop();
      if (audioPath == null || audioPath.isEmpty) {
        if (mounted) {
          showGoldenToast(context, "未获取到录音文件", "请重试一次");
        }
        return;
      }

      final rawText = await CloudSpeechService.transcribe(audioPath);
      unawaited(File(audioPath).delete().catchError((_) => File(audioPath)));

      if (!mounted) return;
      if (rawText.isEmpty) {
        showGoldenToast(context, "未识别到有效语音", "请靠近麦克风说话并保持 1 秒以上");
        return;
      }

      // 仅专属白名单账号且已绑定搭档时触发爱心雨彩蛋，普通用户直接走正常待办解析
      if (AuthSpaceService.instance.isLoveEasterEggAllowed &&
          RomanticHeartOverlay.isLoveEasterEgg(rawText)) {
        RomanticHeartOverlay.show(context, userRole: widget.userRole);
        if (widget.onLoveEasterEggTriggered != null) {
          unawaited(widget.onLoveEasterEggTriggered!());
        }
        return;
      }

      _updateStatus("听到：「$rawText」，正在纠错整理...");

      final parsed = await CloudSpeechService.understandCommand(rawText);
      if (!mounted) return;

      await HapticEngine.instance.completeDoubleTap();
      await widget.onParsedCommand(parsed);
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst("Exception: ", "");
        showGoldenToast(context, "语音转文字失败", msg);
      }
    } finally {
      if (mounted) {
        setState(() => _isTranscribing = false);
        _updateStatus("");
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    final busy = _isStarting || _isTranscribing;

    final Color activeColor = _cancelOnRelease
        ? const Color(0xFFEF4444)
        : (_isRecording ? const Color(0xFFF43F5E) : accent);

    return SizedBox(
      width: 52,
      height: 52,
      child: Listener(
        onPointerDown: (event) {
          _pointerDownPos = event.position;
          _isDragging = false;
        },
        onPointerMove: (event) {
          if (_isRecording || _isStarting || _isTranscribing) return;
          if (_pointerDownPos != null) {
            final dist = (event.position - _pointerDownPos!).distance;
            if (dist > 6.0 && !_isDragging) {
              setState(() => _isDragging = true);
            }
          }
          if (_isDragging) {
            widget.onDragUpdate?.call(event.delta);
          }
        },
        onPointerUp: (_) {
          if (_isDragging) {
            setState(() => _isDragging = false);
            widget.onDragEnd?.call();
          }
          _pointerDownPos = null;
        },
        onPointerCancel: (_) {
          if (_isDragging) {
            setState(() => _isDragging = false);
            widget.onDragEnd?.call();
          }
          _pointerDownPos = null;
        },
        child: GestureDetector(
          onTap: _onTap,
          onLongPressStart: _onLongPressStart,
          onLongPressMoveUpdate: _onLongPressMoveUpdate,
          onLongPressEnd: _onLongPressEnd,
          child: AnimatedBuilder(
            animation: _waveCtrl,
            builder: (context, child) {
              final scale = _isRecording
                  ? (_cancelOnRelease ? 0.92 : (1.06 + _waveCtrl.value * 0.12))
                  : (_isDragging ? 1.08 : 1.0);
              return Transform.scale(
                scale: scale,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      colors: _cancelOnRelease
                          ? [const Color(0xFFDC2626), const Color(0xFFEF4444)]
                          : (_isRecording
                          ? [const Color(0xFFF43F5E), const Color(0xFFFB7185)]
                          : [const Color(0xFF0284C7), const Color(0xFF38BDF8)]),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: activeColor.withValues(alpha: 0.42),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Center(
                    child: busy
                        ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                        : Icon(
                      _cancelOnRelease
                          ? Icons.close_rounded
                          : (_isRecording
                          ? Icons.mic_rounded
                          : Icons.mic_none_rounded),
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
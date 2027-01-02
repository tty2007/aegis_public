import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 正在播放的音乐曲目快照（白名单适配：QQ音乐 / 网易云音乐 / 汽水音乐）
class NowPlayingTrack {
  final String title;
  final String artist;
  final String appName;
  final String packageName;
  final bool isPlaying;
  final DateTime updatedAt;

  const NowPlayingTrack({
    required this.title,
    required this.artist,
    required this.appName,
    required this.packageName,
    required this.isPlaying,
    required this.updatedAt,
  });

  String get displayLabel => artist.isNotEmpty ? "$title · $artist" : title;

  String get shortAppName {
    if (appName.contains("网易云")) return "网易云";
    if (appName.contains("汽水")) return "汽水";
    if (appName.contains("QQ")) return "QQ音乐";
    return appName;
  }

  factory NowPlayingTrack.fromMap(Map<dynamic, dynamic> map) {
    final ts = (map["updatedAt"] as num?)?.toInt();
    return NowPlayingTrack(
      title: (map["title"] ?? "").toString().trim(),
      artist: (map["artist"] ?? "").toString().trim(),
      appName: (map["appName"] ?? "").toString().trim(),
      packageName: (map["packageName"] ?? "").toString().trim(),
      isPlaying: map["isPlaying"] == true,
      updatedAt: ts != null
          ? DateTime.fromMillisecondsSinceEpoch(ts)
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        "title": title,
        "artist": artist,
        "appName": appName,
        "packageName": packageName,
        "isPlaying": isPlaying,
        "updatedAt": updatedAt.millisecondsSinceEpoch,
      };
}

/// 本机「正在听」服务（Android 通过白名单 NotificationListenerService / MediaSession 监听）
class NowPlayingService extends ChangeNotifier with WidgetsBindingObserver {
  NowPlayingService._();
  static final NowPlayingService instance = NowPlayingService._();

  static const MethodChannel _channel = MethodChannel("aegis/now_playing");
  static const String _kEnabledKey = "aegis_now_playing_enabled_v1";

  bool _initialized = false;
  bool _enabled = false;
  bool _hasPermission = false;
  NowPlayingTrack? _current;
  NowPlayingTrack? _partnerTrack;
  double _lastPartnerTrackSyncTs = 0.0;

  /// 当本机播放曲目变化后触发（预留给双人空间实时同步）
  Future<void> Function(NowPlayingTrack? track)? onSyncMyTrack;

  bool get isSupported => !kIsWeb && Platform.isAndroid;
  bool get enabled => _enabled;
  bool get hasPermission => _hasPermission;
  NowPlayingTrack? get current => (_enabled && _hasPermission) ? _current : null;
  NowPlayingTrack? get partnerTrack {
    final t = _partnerTrack;
    if (t == null) return null;
    if (DateTime.now().difference(t.updatedAt).inMinutes >= 30) return null;
    return t;
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_kEnabledKey) ?? false;
    } catch (_) {}

    if (!isSupported) return;

    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler((call) async {
      if (call.method == "onTrackChanged") {
        final raw = call.arguments;
        _updateTrack(raw is Map ? NowPlayingTrack.fromMap(raw) : null);
      }
    });

    await refreshState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && isSupported) {
      refreshState();
    }
  }

  /// 检查权限并主动拉取一次当前播放状态
  Future<void> refreshState() async {
    if (!isSupported) return;
    try {
      final granted = await _channel.invokeMethod<bool>("hasPermission") ?? false;
      final permChanged = granted != _hasPermission;
      _hasPermission = granted;
      if (_enabled && _hasPermission) {
        final raw = await _channel.invokeMethod<dynamic>("getCurrentTrack");
        _updateTrack(raw is Map ? NowPlayingTrack.fromMap(raw) : null,
            forceNotify: permChanged);
      } else {
        if (_current != null) {
          _current = null;
          onSyncMyTrack?.call(null);
        }
        if (permChanged) notifyListeners();
      }
    } catch (_) {}
  }

  /// 开启/关闭音乐联动（开启且未授权时会返回 false，由 UI 引导前往系统授权）
  Future<bool> setEnabled(bool value) async {
    _enabled = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kEnabledKey, value);
    } catch (_) {}
    if (!isSupported) {
      notifyListeners();
      return false;
    }
    if (value) {
      await refreshState();
      notifyListeners();
      return _hasPermission;
    } else {
      _current = null;
      onSyncMyTrack?.call(null);
      notifyListeners();
      return true;
    }
  }

  /// 跳转系统「通知使用权」授权页
  Future<bool> openPermissionSettings() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>("openPermissionSettings") ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 点击卡片一键唤起对应的 QQ音乐 / 网易云音乐 / 汽水音乐
  Future<bool> openMusicApp(String packageName) async {
    if (!isSupported || packageName.isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>(
            "openMusicApp",
            {"packageName": packageName},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  void replacePartnerTrack(NowPlayingTrack? remote, {double remoteTs = 0.0}) {
    if (remote == null && remoteTs == 0.0) {
      final had = _partnerTrack != null;
      _partnerTrack = null;
      _lastPartnerTrackSyncTs = 0.0;
      if (had) notifyListeners();
      return;
    }
    if (remoteTs < _lastPartnerTrackSyncTs && _partnerTrack != null) return;
    _lastPartnerTrackSyncTs = remoteTs;
    _partnerTrack = remote;
    notifyListeners();
  }

  void _updateTrack(NowPlayingTrack? next, {bool forceNotify = false}) {
    final normalized = (next != null && next.title.isNotEmpty) ? next : null;
    final oldSig = _current == null
        ? ""
        : "${_current!.packageName}|${_current!.title}|${_current!.artist}|${_current!.isPlaying}";
    final newSig = normalized == null
        ? ""
        : "${normalized.packageName}|${normalized.title}|${normalized.artist}|${normalized.isPlaying}";
    if (oldSig == newSig) {
      if (forceNotify) notifyListeners();
      return;
    }
    _current = normalized;
    if (_enabled && _hasPermission) {
      onSyncMyTrack?.call(_current);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    if (isSupported) {
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }
}

import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'constants.dart';

typedef ReleaseInfo = UpdateInfo;

class UpdateInfo {
  final String version;
  final String downloadUrl;
  final String changelog;
  final bool isForce;

  const UpdateInfo({
    required this.version,
    required this.downloadUrl,
    required this.changelog,
    this.isForce = false,
  });

  // 兼容旧版 setting_page.dart 可能使用的字段名
  String get body => changelog;
  String get notes => changelog;
  String get apkUrl => downloadUrl;
}

class GiteeUpdater {
  /// 编译期自更新总开关：上架应用商店时传入 --dart-define=ENABLE_SELF_UPDATE=false 可禁用自更新
  static const bool enableSelfUpdate = bool.fromEnvironment(
    'ENABLE_SELF_UPDATE',
    defaultValue: true,
  );

  /// 全局新版本小红点状态（任意页面可用 ValueListenableBuilder 监听）
  static final ValueNotifier<bool> hasUpdate = ValueNotifier<bool>(false);

  /// 最近一次检测到的新版本详情（无更新时为 null）
  static final ValueNotifier<UpdateInfo?> latestUpdate =
  ValueNotifier<UpdateInfo?>(null);

  /// 手动清除小红点（例如用户选择忽略当前版本时调用）
  static void clearUpdateBadge() {
    hasUpdate.value = false;
  }

  Dio _buildDio() {
    return Dio(BaseOptions(
      baseUrl: "${AppConstants.supabaseUrl}/rest/v1/app_config",
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 8),
      headers: {
        "apikey": AppConstants.supabaseAnonKey,
        if (AppConstants.supabaseAnonKey.startsWith("eyJ"))
          "Authorization": "Bearer ${AppConstants.supabaseAnonKey}",
        "Accept": "application/json",
      },
    ));
  }

  String get _currentPlatform {
    if (kIsWeb) return "web";
    if (Platform.isAndroid) return "android";
    if (Platform.isIOS) return "ios";
    if (Platform.isWindows) return "windows";
    return "android";
  }

  /// 从 Supabase app_config 表检测新版本（支持主版本号、预发布后缀及 +构建号比对）
  Future<UpdateInfo?> checkForUpdate() async {
    if (!enableSelfUpdate) {
      latestUpdate.value = null;
      hasUpdate.value = false;
      return null;
    }
    if (AppConstants.supabaseUrl.isEmpty ||
        AppConstants.supabaseAnonKey.isEmpty) {
      return null;
    }

    try {
      final pkg = await PackageInfo.fromPlatform();
      final buildNum = pkg.buildNumber.trim();
      final currentVersion = buildNum.isNotEmpty
          ? "${pkg.version.trim()}+$buildNum"
          : pkg.version.trim();

      final resp = await _buildDio().get(
        "",
        queryParameters: {
          "platform": "eq.$_currentPlatform",
          "select":
          "latest_version,min_supported_version,download_url,release_notes,force_update,enable_cloud_update",
          "limit": "1",
        },
      );

      final list = resp.data is List ? resp.data as List : const [];
      if (list.isEmpty || list.first is! Map) {
        latestUpdate.value = null;
        hasUpdate.value = false;
        return null;
      }

      final row = Map<String, dynamic>.from(list.first as Map);
      if (row["enable_cloud_update"] == false) {
        latestUpdate.value = null;
        hasUpdate.value = false;
        return null;
      }

      final latestVersion = (row["latest_version"] ?? "")
          .toString()
          .trim()
          .replaceFirst(RegExp(r'^[vV]'), '');
      final minVersion = (row["min_supported_version"] ?? "")
          .toString()
          .trim()
          .replaceFirst(RegExp(r'^[vV]'), '');
      final downloadUrl = (row["download_url"] ?? "").toString().trim();
      final changelog =
      (row["release_notes"] ?? "修复已知问题并优化同步体验").toString();
      final forceFlag = row["force_update"] == true;

      if (latestVersion.isEmpty || downloadUrl.isEmpty) {
        latestUpdate.value = null;
        hasUpdate.value = false;
        return null;
      }

      if (_isNewerVersion(latestVersion, currentVersion)) {
        final mustForce = forceFlag ||
            (minVersion.isNotEmpty &&
                _isNewerVersion(minVersion, currentVersion));
        final info = UpdateInfo(
          // 弹窗标题展示干净的主版本号，不暴露 +构建号
          version: latestVersion.split('+')[0],
          downloadUrl: downloadUrl,
          changelog: changelog,
          isForce: mustForce,
        );
        latestUpdate.value = info;
        hasUpdate.value = true;
        return info;
      }

      latestUpdate.value = null;
      hasUpdate.value = false;
      return null;
    } catch (_) {
      // 网络波动时不改动现有红点状态，避免误清已发现的更新提示
      return null;
    }
  }

  /// 下载 APK 安装包并调起系统安装器（同时兼容传入 String 下载链接或 UpdateInfo 对象）
  Future<void> downloadAndInstall(
      dynamic target, [
        void Function(int progress)? onProgress,
      ]) async {
    final String url = target is UpdateInfo
        ? target.downloadUrl
        : target.toString().trim();
    final String verTag = target is UpdateInfo
        ? target.version.replaceAll('+', '_b')
        : DateTime.now().millisecondsSinceEpoch.toString();

    if (!enableSelfUpdate || url.isEmpty) return;

    final dir = await getTemporaryDirectory();
    final savePath = "${dir.path}/aegis_v$verTag.apk";
    final file = File(savePath);
    if (await file.exists()) {
      await file.delete();
    }

    await Dio().download(
      url,
      savePath,
      onReceiveProgress: (received, total) {
        if (total > 0 && onProgress != null) {
          onProgress(((received / total) * 100).round().clamp(0, 100));
        }
      },
    );

    await OpenFilex.open(savePath);
  }

  /// 支持主版本号、预发布后缀（-beta.1 / -beta.2 / 正式版）及 +构建号 的语义化版本比对
  bool _isNewerVersion(String remote, String local) {
    final rParts = remote.split('+');
    final lParts = local.split('+');
    final rSplit = rParts[0].split('-');
    final lSplit = lParts[0].split('-');

    final rCore = rSplit[0]
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final lCore = lSplit[0]
        .split('.')
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();

    final maxLen = rCore.length > lCore.length ? rCore.length : lCore.length;
    for (int i = 0; i < maxLen; i++) {
      final r = i < rCore.length ? rCore[i] : 0;
      final l = i < lCore.length ? lCore[i] : 0;
      if (r > l) return true;
      if (r < l) return false;
    }

    final rPre = rSplit.length > 1 ? rSplit.sublist(1).join('-') : '';
    final lPre = lSplit.length > 1 ? lSplit.sublist(1).join('-') : '';

    if (rPre.isEmpty && lPre.isNotEmpty) return true;
    if (rPre.isNotEmpty && lPre.isEmpty) return false;

    if (rPre != lPre) {
      final rPreNum =
          int.tryParse(rPre.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      final lPreNum =
          int.tryParse(lPre.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      if (rPreNum != lPreNum) return rPreNum > lPreNum;
    }

    // 主版本号与预发布后缀均相同时，比较 + 后面的构建号
    final rBuild = rParts.length > 1 ? (int.tryParse(rParts[1]) ?? 0) : 0;
    final lBuild = lParts.length > 1 ? (int.tryParse(lParts[1]) ?? 0) : 0;
    return rBuild > lBuild;
  }
}
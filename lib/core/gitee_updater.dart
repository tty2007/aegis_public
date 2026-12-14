import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:open_filex/open_filex.dart';
import 'constants.dart';

class ReleaseInfo {
  final String version;
  final String changelog;
  final String apkUrl;
  ReleaseInfo({required this.version, required this.changelog, required this.apkUrl});
}

class GiteeUpdater {
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    headers: {
      "User-Agent": "Mozilla/5.0 (Linux; Android 14; Xiaomi) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36",
      "Referer": "https://gitee.com/",
    },
  ));

  List<int> _parseVer(String v) =>
      v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('.').map((e) => int.tryParse(e) ?? 0).toList();

  bool _isNewer(String remote, String local) {
    final r = _parseVer(remote);
    final l = _parseVer(local);
    for (int i = 0; i < 3; i++) {
      final rv = i < r.length ? r[i] : 0;
      final lv = i < l.length ? l[i] : 0;
      if (rv > lv) return true;
      if (rv < lv) return false;
    }
    return false;
  }

  Future<ReleaseInfo?> checkForUpdate() async {
    final resp = await _dio.get("${AppConstants.releaseApiUrl}?_t=${DateTime.now().millisecondsSinceEpoch}");
    final data = resp.data as Map<String, dynamic>;
    final remoteVer = (data["tag_name"] ?? "").toString().trim();
    final changelog = (data["body"] ?? "优化了部分体验与细节修复").toString().trim();
    final assets = (data["assets"] as List?) ?? [];

    String apkUrl = "";
    for (final item in assets) {
      final url = (item["browser_download_url"] ?? "").toString();
      if (url.toLowerCase().endsWith(".apk")) {
        apkUrl = url;
        break;
      }
    }

    if (remoteVer.isNotEmpty && apkUrl.isNotEmpty && _isNewer(remoteVer, AppConstants.appVersion)) {
      return ReleaseInfo(version: remoteVer, changelog: changelog, apkUrl: apkUrl);
    }
    return null;
  }

  Future<void> downloadAndInstall(String apkUrl, void Function(int percent) onProgress) async {
    final dir = await getTemporaryDirectory();
    final savePath = "${dir.path}/Aegis_update.apk";
    final file = File(savePath);
    if (await file.exists()) await file.delete();

    await _dio.download(
      apkUrl,
      savePath,
      onReceiveProgress: (received, total) {
        if (total > 0) {
          onProgress(((received / total) * 100).clamp(0, 99).toInt());
        }
      },
    );
    onProgress(100);
    await OpenFilex.open(savePath);
  }
}

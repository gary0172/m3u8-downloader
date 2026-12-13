import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import 'settings.dart';

const githubRepo = 'gary0172/m3u8-downloader';

/// 打包時以 --dart-define=FLAVOR=lj 產生「LJ 相容版」
const isLjFlavor = String.fromEnvironment('FLAVOR') == 'lj';

class UpdateException implements Exception {
  UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

class UpdateInfo {
  UpdateInfo(this.tag, this.notes, this.apkUrl, this.pageUrl);
  final String tag;
  final String notes;
  final String? apkUrl;
  final String pageUrl;
}

/// "1.2.0" / "v1.2" -> "1.2"
String shortVersion(String v) {
  final p = v.replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[.+]'));
  return p.take(2).join('.');
}

List<int> _nums(String v) =>
    RegExp(r'\d+').allMatches(v).map((m) => int.parse(m.group(0)!)).toList();

bool isNewer(String remote, String local) {
  final a = _nums(remote);
  final b = _nums(local);
  final n = math.max(a.length, b.length);
  for (var i = 0; i < n; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

Future<UpdateInfo> fetchLatestRelease() async {
  final res = await http
      .get(
        Uri.parse('https://api.github.com/repos/$githubRepo/releases/latest'),
        headers: {'Accept': 'application/vnd.github+json'},
      )
      .timeout(const Duration(seconds: 15));
  if (res.statusCode == 404) {
    throw UpdateException('找不到 Release（若 repo 為 Private，App 無法檢查更新，請改為 Public）');
  }
  if (res.statusCode != 200) {
    throw UpdateException('GitHub 回應 HTTP ${res.statusCode}');
  }
  final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  String? apk;
  for (final a in (j['assets'] as List? ?? const [])) {
    final m = a as Map<String, dynamic>;
    final name = (m['name'] as String? ?? '').toLowerCase();
    // 一般版下載一般 APK，LJ 相容版下載 -LJ.apk，避免裝錯版本
    if (name.endsWith('.apk') && name.contains('-lj') == isLjFlavor) {
      apk = m['browser_download_url'] as String?;
      break;
    }
  }
  return UpdateInfo(
    (j['tag_name'] as String?) ?? '',
    ((j['body'] as String?) ?? '').trim(),
    apk,
    (j['html_url'] as String?) ?? 'https://github.com/$githubRepo/releases',
  );
}

/// 檢查更新。manual=true 時會顯示「已是最新版 / 失敗」訊息；false 時只在有新版才跳視窗。
Future<void> checkForUpdate(BuildContext context,
    {required bool manual}) async {
  void toast(String m) {
    if (manual && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(m)));
    }
  }

  try {
    final local = (await PackageInfo.fromPlatform()).version;
    final info = await fetchLatestRelease();
    if (!isNewer(info.tag, local)) {
      toast('已是最新版本（v${shortVersion(local)}）');
      return;
    }
    if (!context.mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('發現新版本 v${shortVersion(info.tag)}'),
        content: SingleChildScrollView(
          child: Text(
            '目前版本：v${shortVersion(local)}'
            '${info.notes.isEmpty ? '' : '\n\n${info.notes}'}',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('稍後')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('下載更新')),
        ],
      ),
    );
    if (go == true) {
      try {
        await nativeChannel
            .invokeMethod('openUrl', {'url': info.apkUrl ?? info.pageUrl});
      } on PlatformException catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(e.message ?? '無法開啟下載連結')));
        }
      }
    }
  } catch (e) {
    toast('檢查更新失敗：$e');
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 與 Android 原生端溝通的 channel
const nativeChannel = MethodChannel('m3u8dl/native');

class Settings extends ChangeNotifier {
  late SharedPreferences _p;
  ThemeMode themeMode = ThemeMode.system;

  /// 使用者選的儲存資料夾（SAF tree URI）；null = 預設 Download/M3U8
  String? saveTree;

  /// 啟動時自動檢查 GitHub 更新
  bool autoCheckUpdate = true;

  /// TS 串流下載後自動轉成 MP4（快轉不會出現馬賽克）
  bool outputMp4 = true;

  /// 外部 App 呼叫紀錄（最新在前，最多 20 筆），用於確認對方傳了什麼
  List<String> intentLogs = [];

  /// 已從清單移除的 Rapidgator 下載 ID（檔案保留）
  Set<String> hiddenDownloads = {};

  void hideDownload(int id) {
    hiddenDownloads.add('$id');
    _p.setStringList('hiddenDownloads', hiddenDownloads.toList());
  }

  Future<void> addIntentLog(Map<String, dynamic> m) async {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final b = StringBuffer(
        '${n.year}-${two(n.month)}-${two(n.day)} ${two(n.hour)}:${two(n.minute)}:${two(n.second)}\n');
    for (final k in ['from', 'action', 'type', 'data', 'component', 'url', 'title']) {
      if (m[k] != null) b.writeln('$k: ${m[k]}');
    }
    final h = m['headers'] as Map? ?? {};
    if (h.isNotEmpty) {
      b.writeln('headers:');
      h.forEach((k, v) => b.writeln('  $k: $v'));
    }
    final ex = m['extras'] as Map? ?? {};
    if (ex.isNotEmpty) {
      b.writeln('extras:');
      ex.forEach((k, v) => b.writeln('  $k = $v'));
    }
    intentLogs = [b.toString().trimRight(), ...intentLogs].take(20).toList();
    await _p.setStringList('intentLogs', intentLogs);
    notifyListeners();
  }

  void clearIntentLogs() {
    intentLogs = [];
    _p.remove('intentLogs');
    notifyListeners();
  }

  void setOutputMp4(bool v) {
    outputMp4 = v;
    _p.setBool('outputMp4', v);
    notifyListeners();
  }

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    final i = (_p.getInt('theme') ?? 0).clamp(0, 2).toInt();
    themeMode = ThemeMode.values[i]; // system, light, dark
    saveTree = _p.getString('saveTree');
    autoCheckUpdate = _p.getBool('autoUpdate') ?? true;
    outputMp4 = _p.getBool('outputMp4') ?? true;
    intentLogs = _p.getStringList('intentLogs') ?? [];
    hiddenDownloads = (_p.getStringList('hiddenDownloads') ?? []).toSet();
  }

  void setAutoCheck(bool v) {
    autoCheckUpdate = v;
    _p.setBool('autoUpdate', v);
    notifyListeners();
  }

  void setTheme(ThemeMode m) {
    themeMode = m;
    _p.setInt('theme', m.index);
    notifyListeners();
  }

  void setSaveTree(String? t) {
    saveTree = t;
    if (t == null) {
      _p.remove('saveTree');
    } else {
      _p.setString('saveTree', t);
    }
    notifyListeners();
  }
}

/// 把 SAF tree URI 轉成人看得懂的路徑
String folderLabel(String? tree) {
  if (tree == null) return 'Download/M3U8（預設）';
  final id = Uri.decodeComponent(
      tree.split('/tree/').last.split('/document/').first);
  final i = id.indexOf(':');
  if (i < 0) return id;
  final vol = id.substring(0, i);
  final path = id.substring(i + 1);
  final root = vol == 'primary' ? '內部儲存空間' : '外接儲存($vol)';
  return path.isEmpty ? root : '$root/$path';
}

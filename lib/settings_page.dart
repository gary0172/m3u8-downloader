import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:package_info_plus/package_info_plus.dart';

import 'intent_log_page.dart';
import 'settings.dart';
import 'updater.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.settings});
  final Settings settings;

  Future<void> _pickFolder(BuildContext context) async {
    try {
      final uri = await nativeChannel.invokeMethod<String>('pickFolder');
      if (uri != null) settings.setSaveTree(uri);
    } on PlatformException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message ?? '無法選擇資料夾')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final title = Theme.of(context).textTheme.titleMedium;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('主題', style: title),
              const SizedBox(height: 8),
              SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(
                    value: ThemeMode.system,
                    icon: Icon(Icons.brightness_auto),
                    label: Text('跟隨系統'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: Icon(Icons.light_mode),
                    label: Text('淺色'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: Icon(Icons.dark_mode),
                    label: Text('深色'),
                  ),
                ],
                selected: {settings.themeMode},
                onSelectionChanged: (s) => settings.setTheme(s.first),
              ),
              const SizedBox(height: 24),
              Text('輸出格式', style: title),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.movie),
                    label: Text('MP4（建議）'),
                  ),
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.video_file_outlined),
                    label: Text('保留原始 TS'),
                  ),
                ],
                selected: {settings.outputMp4},
                onSelectionChanged: (s) => settings.setOutputMp4(s.first),
              ),
              const SizedBox(height: 6),
              Text(
                settings.outputMp4
                    ? '下載完自動轉成 MP4（不重新編碼、畫質不變），快轉不會出現灰畫面 / 馬賽克；轉檔失敗會自動改存 TS。'
                    : '直接儲存合併後的 TS，速度最快，但快轉時可能短暫出現灰畫面 / 馬賽克。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 24),
              Text('儲存位置', style: title),
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.folder_open),
                  title: Text(folderLabel(settings.saveTree)),
                  subtitle: const Text('下載完成的檔案會存到這裡'),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => _pickFolder(context),
                    icon: const Icon(Icons.create_new_folder_outlined),
                    label: const Text('選擇資料夾'),
                  ),
                  const SizedBox(width: 12),
                  if (settings.saveTree != null)
                    TextButton(
                      onPressed: () => settings.setSaveTree(null),
                      child: const Text('恢復預設'),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              Text('背景下載', style: title),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.battery_saver),
                title: const Text('允許背景執行'),
                subtitle: const Text('關閉電池最佳化，鎖屏長時間下載更穩定'),
                trailing: FilledButton.tonal(
                  onPressed: () async {
                    final ok = await nativeChannel
                            .invokeMethod<bool>('requestIgnoreBattery') ??
                        false;
                    if (ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已允許背景執行')));
                    }
                  },
                  child: const Text('設定'),
                ),
              ),
              const SizedBox(height: 24),
              Text('外部 App 連動', style: title),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.receipt_long),
                title: const Text('接收紀錄'),
                subtitle: Text(settings.intentLogs.isEmpty
                    ? '查看其他 App 傳入的連結與標頭'
                    : '共 ${settings.intentLogs.length} 筆'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => IntentLogPage(settings: settings),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text('更新', style: title),
              const SizedBox(height: 8),
              FutureBuilder<PackageInfo>(
                future: PackageInfo.fromPlatform(),
                builder: (context, snap) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.system_update),
                  title: Text(
                      '目前版本 v${snap.hasData ? shortVersion(snap.data!.version) : '…'}'
                      '${isLjFlavor ? '（LJ 相容版）' : ''}'),
                  trailing: FilledButton.tonal(
                    onPressed: () => checkForUpdate(context, manual: true),
                    child: const Text('檢查更新'),
                  ),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('啟動時自動檢查更新'),
                subtitle: const Text('從 GitHub Releases 取得最新版'),
                value: settings.autoCheckUpdate,
                onChanged: settings.setAutoCheck,
              ),
            ],
          );
        },
      ),
    );
  }
}

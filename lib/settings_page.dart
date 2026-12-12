import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'settings.dart';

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
            ],
          );
        },
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'settings.dart';

/// 顯示其他 App 呼叫本 App 時實際傳入的內容，用來判斷如何連動
class IntentLogPage extends StatelessWidget {
  const IntentLogPage({super.key, required this.settings});
  final Settings settings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final logs = settings.intentLogs;
        return Scaffold(
          appBar: AppBar(
            title: const Text('接收紀錄'),
            actions: [
              IconButton(
                tooltip: '全部複製',
                icon: const Icon(Icons.copy_all),
                onPressed: logs.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(
                            ClipboardData(text: logs.join('\n\n----\n\n')));
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已複製全部紀錄')));
                      },
              ),
              IconButton(
                tooltip: '清除',
                icon: const Icon(Icons.delete_sweep_outlined),
                onPressed: logs.isEmpty ? null : settings.clearIntentLogs,
              ),
            ],
          ),
          body: logs.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      '尚無紀錄。\n從其他 App 把連結交給本 App 後，這裡會顯示對方傳了哪些資料。',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: logs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) => Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: SelectableText(
                        logs[i],
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 12),
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

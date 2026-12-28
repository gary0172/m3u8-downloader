import 'dart:async';

import 'package:flutter/material.dart';

import 'settings.dart';

/// 是否為 Rapidgator 網址
bool isRapidgatorUrl(Uri u) {
  final h = u.host.toLowerCase();
  return ['rapidgator.net', 'rapidgator.asia', 'rg.to']
      .any((d) => h == d || h.endsWith('.$d'));
}

/// 顯示系統 DownloadManager 中由本 App 建立的下載（App 重開後仍看得到）
class RapidgatorDownloads extends StatefulWidget {
  const RapidgatorDownloads({super.key, required this.settings});
  final Settings settings;

  @override
  State<RapidgatorDownloads> createState() => _RapidgatorDownloadsState();
}

class _RapidgatorDownloadsState extends State<RapidgatorDownloads> {
  List<Map<String, dynamic>> _items = [];
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final list = await nativeChannel.invokeListMethod<dynamic>('listDownloads');
      if (!mounted || list == null) return;
      setState(() => _items =
          list.map((e) => Map<String, dynamic>.from(e as Map)).toList());
    } catch (_) {}
  }

  String _size(int b) {
    if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)} GB';
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MB';
    return '${(b / 1024).toStringAsFixed(0)} KB';
  }

  Widget _card(Map<String, dynamic> m) {
    final id = m['id'] as int;
    final status = m['status'] as String;
    final done = m['done'] as int;
    final total = m['total'] as int;
    final finished = status == 'done';
    final text = switch (status) {
      'done' => '完成 · ${_size(done)}\n已儲存：Download/M3U8',
      'failed' => '失敗（代碼 ${m['reason']}）：連結可能已失效，請重新取得',
      'paused' => '暫停中（等待網路或伺服器）· ${_size(done)}',
      'pending' => '等待開始…',
      _ => '下載中 ${_size(done)}${total > 0 ? ' / ${_size(total)}' : ''}',
    };
    return Card(
      child: ListTile(
        title: Text('${m['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (status != 'failed')
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: LinearProgressIndicator(
                    value: finished ? 1 : (total > 0 ? done / total : null)),
              ),
            Text(text),
          ],
        ),
        trailing: IconButton(
          // 已完成的只從清單隱藏；DownloadManager.remove 會連檔案一起刪掉
          tooltip: finished ? '從清單移除（保留檔案）' : '取消並刪除',
          icon: Icon(finished ? Icons.delete_outline : Icons.close),
          onPressed: () async {
            if (finished) {
              widget.settings.hideDownload(id);
              setState(() {});
              return;
            }
            try {
              await nativeChannel.invokeMethod('removeDownload', {'id': id});
            } catch (_) {}
            await _refresh();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = _items
        .where((m) => !widget.settings.hiddenDownloads.contains('${m['id']}'))
        .toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 8, bottom: 4),
          child: Text('Rapidgator 下載', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
        for (final m in shown) _card(m),
      ],
    );
  }
}

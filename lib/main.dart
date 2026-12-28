import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'hls.dart';
import 'rapidgator.dart';
import 'settings.dart';
import 'settings_page.dart';
import 'updater.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = Settings();
  await settings.load();
  runApp(App(settings: settings));
}

class App extends StatelessWidget {
  const App({super.key, required this.settings});
  final Settings settings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => MaterialApp(
        title: 'M3U8 下載器',
        themeMode: settings.themeMode,
        theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
        darkTheme: ThemeData(
          colorSchemeSeed: Colors.indigo,
          brightness: Brightness.dark,
          useMaterial3: true,
        ),
        home: HomePage(settings: settings),
      ),
    );
  }
}

enum TaskState { downloading, merging, converting, saving, done, error, cancelled }

class DownloadTask {
  DownloadTask(this.name, this.total);
  final String name;
  final int total;
  final CancelFlag cancel = CancelFlag();
  TaskState state = TaskState.downloading;
  int done = 0;
  int bytes = 0;
  String? message;

  /// 附加說明（例如 MP4 轉檔失敗改存 TS）
  String? note;

  bool get active =>
      state == TaskState.downloading ||
      state == TaskState.merging ||
      state == TaskState.converting ||
      state == TaskState.saving;

  double? get progress {
    if (state == TaskState.done) return 1;
    if (state == TaskState.downloading) return total > 0 ? done / total : 0;
    return null;
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.settings});
  final Settings settings;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _url = TextEditingController();
  final _name = TextEditingController();
  final _referer = TextEditingController();
  final _extra = TextEditingController();
  final List<DownloadTask> _tasks = [];
  bool _parsing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkIncoming();
    if (widget.settings.autoCheckUpdate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) checkForUpdate(context, manual: false);
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _url.dispose();
    _name.dispose();
    _referer.dispose();
    _extra.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkIncoming();
  }

  String? _extractUrl(String s) =>
      RegExp(r'https?://[^\s<>"]+').firstMatch(s)?.group(0);

  /// 檢查其他 App 傳進來的連結（分享 / 外部下載器呼叫），或剪貼簿裡的 m3u8 網址
  Future<void> _checkIncoming() async {
    try {
      final m = await nativeChannel
          .invokeMapMethod<String, dynamic>('getIncoming');
      if (m != null) {
        await widget.settings.addIntentLog(m);
        if (_applyIncoming(m)) return;
      }
    } catch (_) {}
    if (_url.text.isNotEmpty) return;
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final u = _extractUrl(clip?.text ?? '');
      if (u != null && (u.contains('.m3u8') ||
              isRapidgatorUrl(Uri.tryParse(u) ?? Uri())) &&
          mounted) {
        setState(() => _url.text = u);
      }
    } catch (_) {}
  }

  /// 把外部 App 傳來的網址、標題、標頭帶入欄位；回傳是否有取得網址
  bool _applyIncoming(Map<String, dynamic> m) {
    final u = (m['url'] as String?) ??
        _extractUrl('${m['data'] ?? ''}') ??
        _extractUrl('${m['extras'] ?? ''}');
    if (u == null || !mounted) return false;
    final headers = Map<String, dynamic>.from(m['headers'] as Map? ?? {});
    String? referer;
    final extra = <String>[];
    headers.forEach((k, v) {
      if (k.toLowerCase() == 'referer') {
        referer = '$v';
      } else {
        extra.add('$k: $v');
      }
    });
    final title = (m['title'] as String?)?.trim();
    setState(() {
      _url.text = u;
      if (referer != null) _referer.text = referer!;
      if (extra.isNotEmpty) _extra.text = extra.join('\n');
      if (title != null && title.isNotEmpty) _name.text = _safeName(title);
    });
    final from = (m['from'] as String?)?.replaceFirst('android-app://', '');
    final hint = u.toLowerCase().contains('.mpd') ? '（MPD 目前不支援）' : '';
    _toast('已接收連結${from != null ? '（來自 $from）' : ''}$hint'
        '${headers.isNotEmpty ? '，含 ${headers.length} 個標頭' : ''}');
    return true;
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  void _update(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  Map<String, String> _buildHeaders() {
    final h = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36',
    };
    final ref = _referer.text.trim();
    if (ref.isNotEmpty) {
      h['Referer'] = ref;
      final u = Uri.tryParse(ref);
      if (u != null && u.hasScheme && u.host.isNotEmpty) {
        h['Origin'] = '${u.scheme}://${u.host}';
      }
    }
    for (final line in _extra.text.split('\n')) {
      final i = line.indexOf(':');
      if (i > 0) h[line.substring(0, i).trim()] = line.substring(i + 1).trim();
    }
    return h;
  }

  String _safeName(String s) =>
      s.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');

  String _deriveName(Uri uri) {
    var base = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
    final dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    const generic = {'index', 'playlist', 'master', 'video', 'stream', ''};
    if (generic.contains(base.toLowerCase())) base = uri.host;
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${n.year}${two(n.month)}${two(n.day)}_${two(n.hour)}${two(n.minute)}${two(n.second)}';
    return '${base}_$stamp';
  }

  Future<Variant?> _pickVariant(List<Variant> vs) {
    return showModalBottomSheet<Variant>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('選擇畫質',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            for (final v in vs)
              ListTile(
                leading: const Icon(Icons.high_quality),
                title: Text(v.label),
                onTap: () => Navigator.pop(ctx, v),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _start() async {
    final text = _url.text.trim();
    final uri = Uri.tryParse(_extractUrl(text) ?? text);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      _toast('請輸入有效的 http(s) 網址');
      return;
    }
    FocusScope.of(context).unfocus();
    unawaited(_native('requestNotificationPermission'));
    if (isRapidgatorUrl(uri)) {
      // 開啟內建瀏覽器，由使用者完成免費下載流程
      try {
        await nativeChannel.invokeMethod('openRapidgator', {'url': '$uri'});
      } on PlatformException catch (e) {
        _toast(e.message ?? '無法開啟 Rapidgator');
      }
      return;
    }
    setState(() => _parsing = true);
    final dl = HlsDownloader(_buildHeaders());
    var started = false;
    try {
      var pl = await dl.fetchPlaylist(uri);
      if (pl.isMaster) {
        final vs = [...pl.variants]
          ..sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
        final picked = vs.length == 1 ? vs.first : await _pickVariant(vs);
        if (picked == null) return;
        pl = await dl.fetchPlaylist(picked.uri);
        if (pl.isMaster) throw HlsException('播放清單巢狀層數過多');
      }
      if (pl.segments.isEmpty) throw HlsException('播放清單內沒有任何分段');
      if (pl.isLive) {
        throw HlsException('這是直播串流（沒有 #EXT-X-ENDLIST），無法完整下載');
      }
      final custom = _safeName(_name.text.trim());
      final name = custom.isNotEmpty ? custom : _safeName(_deriveName(uri));
      final task = DownloadTask(name, pl.segments.length);
      setState(() => _tasks.insert(0, task));
      started = true;
      unawaited(_run(task, dl, pl));
    } catch (e) {
      _toast('$e');
    } finally {
      if (!started) dl.close();
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _run(DownloadTask t, HlsDownloader dl, ParsedPlaylist pl) async {
    final cache = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final work = Directory('${cache.path}/m3u8_$stamp');
    var isMp4 = pl.init != null;
    final out = File('${cache.path}/out_$stamp.${isMp4 ? 'mp4' : 'ts'}');
    final converted = File('${cache.path}/out_${stamp}_remux.mp4');
    var saveFile = out;
    try {
      await dl.download(
        segments: pl.segments,
        init: pl.init,
        output: out,
        tmp: work,
        cancel: t.cancel,
        onProgress: (d, total, b) {
          _update(() {
            t.done = d;
            t.bytes = b;
          });
          _syncService();
        },
        onMerging: () {
          _update(() => t.state = TaskState.merging);
          _syncService(force: true);
        },
      );

      // TS → MP4 重新封裝（寫入關鍵影格索引，解決快轉灰畫面）
      if (!isMp4 && widget.settings.outputMp4 && !t.cancel.cancelled) {
        _update(() => t.state = TaskState.converting);
        _syncService(force: true);
        try {
          await nativeChannel.invokeMethod('remuxToMp4', {
            'src': out.path,
            'dst': converted.path,
          });
          saveFile = converted;
          isMp4 = true;
          try {
            out.deleteSync(); // 釋放空間
          } catch (_) {}
        } on PlatformException catch (e) {
          t.note = 'MP4 轉檔失敗（${e.message}），已改存 TS';
        }
      }
      if (t.cancel.cancelled) throw HlsException('已取消');

      _update(() => t.state = TaskState.saving);
      _syncService(force: true);
      final tree = widget.settings.saveTree;
      final fileName = '${t.name}.${isMp4 ? 'mp4' : 'ts'}';
      final created =
          await nativeChannel.invokeMethod<String>('saveToDownloads', {
        'path': saveFile.path,
        'name': fileName,
        'mime': isMp4 ? 'video/mp4' : 'video/mp2t',
        'treeUri': tree,
      });
      _update(() {
        t.message = tree != null
            ? '${folderLabel(tree)}/${created ?? fileName}'
            : created;
        t.state = TaskState.done;
      });
      unawaited(_native('notifyDone', {'title': '下載完成', 'text': t.name}));
    } catch (e) {
      _update(() {
        if (t.cancel.cancelled) {
          t.state = TaskState.cancelled;
        } else {
          t.state = TaskState.error;
          t.message = e is PlatformException ? (e.message ?? '$e') : '$e';
        }
      });
      if (t.state == TaskState.error) {
        unawaited(_native('notifyDone', {
          'title': '下載失敗',
          'text': '${t.name}：${t.message}',
        }));
      }
    } finally {
      dl.close();
      try {
        if (work.existsSync()) work.deleteSync(recursive: true);
        if (out.existsSync()) out.deleteSync();
        if (converted.existsSync()) converted.deleteSync();
      } catch (_) {}
      _syncService(force: true);
    }
  }

  Future<void> _native(String method, [Object? args]) async {
    try {
      await nativeChannel.invokeMethod(method, args);
    } catch (_) {}
  }

  bool _svcRunning = false;
  DateTime _lastSvc = DateTime.fromMillisecondsSinceEpoch(0);

  /// 依目前任務狀態啟動 / 更新 / 停止前景服務，讓下載在背景與鎖定螢幕時持續
  void _syncService({bool force = false}) {
    final active = _tasks.where((x) => x.active).toList();
    if (active.isEmpty) {
      if (_svcRunning) {
        _svcRunning = false;
        unawaited(_native('stopService'));
      }
      return;
    }
    final now = DateTime.now();
    if (!force && now.difference(_lastSvc).inMilliseconds < 800) return;
    _lastSvc = now;
    final done = active.fold<int>(0, (s, x) => s + x.done);
    final total = active.fold<int>(0, (s, x) => s + x.total);
    final pct = total > 0 ? (done * 100 ~/ total) : -1;
    final working = active.any((x) => x.state != TaskState.downloading);
    final bytes = active.fold<int>(0, (s, x) => s + x.bytes);
    // 展開通知時顯示每個任務的進度
    final detail = active.map((x) {
      switch (x.state) {
        case TaskState.downloading:
          final p = x.total > 0 ? x.done * 100 ~/ x.total : 0;
          return '${x.name}：$p%（${x.done}/${x.total} 段 · ${_fmtBytes(x.bytes)}）';
        case TaskState.merging:
          return '${x.name}：合併分段中…';
        case TaskState.converting:
          return '${x.name}：轉換為 MP4…';
        default:
          return '${x.name}：儲存中…';
      }
    }).join('\n');
    unawaited(_native(_svcRunning ? 'updateService' : 'startService', {
      'title': active.length == 1 ? active.first.name : '${active.length} 個下載任務',
      'text': working ? '合併 / 轉檔 / 儲存中…' : '下載中 $pct% · ${_fmtBytes(bytes)}',
      'progress': working ? -1 : pct,
      'detail': detail,
    }));
    _svcRunning = true;
  }

  String _fmtBytes(int b) {
    if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)} GB';
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MB';
    return '${(b / 1024).toStringAsFixed(0)} KB';
  }

  String _status(DownloadTask t) {
    switch (t.state) {
      case TaskState.downloading:
        return t.cancel.cancelled
            ? '取消中…'
            : '下載中 ${t.done}/${t.total} · ${_fmtBytes(t.bytes)}';
      case TaskState.merging:
        return '合併分段中…';
      case TaskState.converting:
        return '轉換為 MP4…';
      case TaskState.saving:
        return '儲存中…';
      case TaskState.done:
        return '完成 · ${_fmtBytes(t.bytes)}\n已儲存：${t.message ?? 'Download/M3U8'}'
            '${t.note != null ? '\n⚠ ${t.note}' : ''}';
      case TaskState.error:
        return '失敗：${t.message}';
      case TaskState.cancelled:
        return '已取消';
    }
  }

  Widget _taskCard(DownloadTask t) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  if (t.active || t.state == TaskState.done)
                    LinearProgressIndicator(value: t.progress),
                  const SizedBox(height: 6),
                  Text(_status(t), style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            if (t.active)
              IconButton(
                tooltip: '取消',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => t.cancel.cancelled = true),
              )
            else
              IconButton(
                tooltip: '移除',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => setState(() => _tasks.remove(t)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('M3U8 下載器'),
        actions: [
          IconButton(
            tooltip: '設定',
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SettingsPage(settings: widget.settings),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: 'm3u8 或 Rapidgator 網址',
              border: const OutlineInputBorder(),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '貼上',
                    icon: const Icon(Icons.content_paste),
                    onPressed: () async {
                      final c = await Clipboard.getData(Clipboard.kTextPlain);
                      final t = c?.text;
                      if (t != null) {
                        setState(() => _url.text = _extractUrl(t) ?? t.trim());
                      }
                    },
                  ),
                  IconButton(
                    tooltip: '清除',
                    icon: const Icon(Icons.clear),
                    onPressed: () => setState(_url.clear),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: '檔名（可留空，自動產生）',
              border: OutlineInputBorder(),
            ),
          ),
          ExpansionTile(
            title: const Text('進階（Referer / 自訂標頭）'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            children: [
              TextField(
                controller: _referer,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Referer（來源網頁網址）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _extra,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: '其他標頭，每行一個，例如 Cookie: a=b',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          FilledButton.icon(
            onPressed: _parsing ? null : _start,
            icon: _parsing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download),
            label: Text(_parsing ? '解析中…' : '解析並下載'),
          ),
          const SizedBox(height: 16),
          RapidgatorDownloads(settings: widget.settings),
          if (_tasks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Text(
                '貼上 m3u8 或 Rapidgator 網址後按「解析並下載」。\n切到背景或鎖定螢幕也會持續下載。\n儲存位置與主題可在右上角「設定」變更（預設 Download/M3U8）。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          for (final t in _tasks) _taskCard(t),
        ],
      ),
    );
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:http/http.dart' as http;

class HlsException implements Exception {
  HlsException(this.message);
  final String message;
  @override
  String toString() => message;
}

class CancelFlag {
  bool cancelled = false;
}

/// Master playlist 內的一個畫質選項
class Variant {
  Variant(this.uri, this.bandwidth, this.resolution);
  final Uri uri;
  final int bandwidth;
  final String? resolution;

  String get label {
    final kbps = (bandwidth / 1000).round();
    final rate = kbps >= 1000
        ? '${(kbps / 1000).toStringAsFixed(1)} Mbps'
        : '$kbps kbps';
    return '${resolution ?? '未知解析度'} · $rate';
  }
}

class KeyInfo {
  KeyInfo(this.uri, this.iv);
  final Uri uri;
  final Uint8List? iv;
}

class ByteRange {
  ByteRange(this.length, this.offset);
  final int length;
  final int offset;
}

class Segment {
  Segment({
    required this.index,
    required this.uri,
    required this.sequence,
    this.key,
    this.range,
  });
  final int index;
  final Uri uri;
  final int sequence;
  final KeyInfo? key;
  final ByteRange? range;
}

class ParsedPlaylist {
  ParsedPlaylist({
    required this.variants,
    required this.segments,
    required this.init,
    required this.isLive,
  });
  final List<Variant> variants;
  final List<Segment> segments;
  final Segment? init; // fMP4 的 EXT-X-MAP
  final bool isLive;
  bool get isMaster => variants.isNotEmpty;
}

String _after(String line) => line.substring(line.indexOf(':') + 1);

Map<String, String> _attrs(String s) {
  final m = <String, String>{};
  final re = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)');
  for (final x in re.allMatches(s)) {
    var v = x.group(2)!;
    if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
      v = v.substring(1, v.length - 1);
    }
    m[x.group(1)!] = v;
  }
  return m;
}

Uint8List _hexToBytes(String s) {
  var h = (s.startsWith('0x') || s.startsWith('0X')) ? s.substring(2) : s;
  if (h.length.isOdd) h = '0$h';
  final raw = Uint8List(h.length ~/ 2);
  for (var i = 0; i < raw.length; i++) {
    raw[i] = int.parse(h.substring(i * 2, i * 2 + 2), radix: 16);
  }
  if (raw.length >= 16) return raw;
  final out = Uint8List(16);
  out.setRange(16 - raw.length, 16, raw);
  return out;
}

Uint8List _sequenceIv(int seq) {
  final out = Uint8List(16);
  ByteData.view(out.buffer).setUint32(12, seq & 0xFFFFFFFF);
  return out;
}

ParsedPlaylist parsePlaylist(String text, Uri base) {
  final lines = text
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty || !lines.first.startsWith('#EXTM3U')) {
    throw HlsException('這不是有效的 m3u8 播放清單（可能需要 Referer / Cookie）');
  }

  final variants = <Variant>[];
  final segments = <Segment>[];
  Segment? init;
  KeyInfo? key;
  var seq = 0;
  var endList = false;
  var lastEnd = 0;
  ByteRange? pendingRange;
  Map<String, String>? pendingVariant;

  for (final line in lines) {
    if (line.startsWith('#EXT-X-STREAM-INF:')) {
      pendingVariant = _attrs(_after(line));
    } else if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
      seq = int.tryParse(_after(line).trim()) ?? 0;
    } else if (line.startsWith('#EXT-X-BYTERANGE:')) {
      final parts = _after(line).trim().split('@');
      final len = int.tryParse(parts[0]) ?? 0;
      final off = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : lastEnd;
      pendingRange = ByteRange(len, off);
      lastEnd = off + len;
    } else if (line.startsWith('#EXT-X-KEY:')) {
      final a = _attrs(_after(line));
      final method = (a['METHOD'] ?? 'NONE').toUpperCase();
      if (method == 'NONE') {
        key = null;
      } else if (method == 'AES-128') {
        final uri = a['URI'];
        if (uri == null) throw HlsException('EXT-X-KEY 缺少 URI');
        key = KeyInfo(
          base.resolve(uri),
          a['IV'] != null ? _hexToBytes(a['IV']!) : null,
        );
      } else {
        throw HlsException('不支援的加密方式：$method（可能是 DRM，無法下載）');
      }
    } else if (line.startsWith('#EXT-X-MAP:')) {
      final a = _attrs(_after(line));
      final uri = a['URI'];
      if (uri != null) {
        ByteRange? r;
        final br = a['BYTERANGE'];
        if (br != null) {
          final p = br.split('@');
          r = ByteRange(int.tryParse(p[0]) ?? 0,
              p.length > 1 ? (int.tryParse(p[1]) ?? 0) : 0);
        }
        init = Segment(
            index: -1, uri: base.resolve(uri), sequence: 0, key: key, range: r);
      }
    } else if (line == '#EXT-X-ENDLIST') {
      endList = true;
    } else if (line.startsWith('#')) {
      continue;
    } else {
      final uri = base.resolve(line);
      if (pendingVariant != null) {
        variants.add(Variant(
          uri,
          int.tryParse(pendingVariant['BANDWIDTH'] ?? '') ?? 0,
          pendingVariant['RESOLUTION'],
        ));
        pendingVariant = null;
      } else {
        segments.add(Segment(
          index: segments.length,
          uri: uri,
          sequence: seq + segments.length,
          key: key,
          range: pendingRange,
        ));
        pendingRange = null;
      }
    }
  }

  return ParsedPlaylist(
    variants: variants,
    segments: segments,
    init: init,
    isLive: variants.isEmpty && !endList,
  );
}

Future<Uint8List> _aesDecrypt(Uint8List data, Uint8List key, Uint8List iv) {
  // 在獨立 isolate 解密，避免 UI 卡頓
  return Isolate.run(() {
    final e = enc.Encrypter(
        enc.AES(enc.Key(key), mode: enc.AESMode.cbc, padding: 'PKCS7'));
    return Uint8List.fromList(
        e.decryptBytes(enc.Encrypted(data), iv: enc.IV(iv)));
  });
}

/// 部分站台會在 .ts 前面塞假圖片檔頭，找到真正的 0x47 同步位元組後裁掉
Uint8List _stripFakeHeader(Uint8List d) {
  if (d.isEmpty || d[0] == 0x47) return d;
  final scanEnd = math.min(d.length - 377, 65536);
  for (var i = 0; i < scanEnd; i++) {
    if (d[i] == 0x47 && d[i + 188] == 0x47 && d[i + 376] == 0x47) {
      return Uint8List.sublistView(d, i);
    }
  }
  return d;
}

class HlsDownloader {
  HlsDownloader(this.headers);
  final Map<String, String> headers;
  final http.Client _client = http.Client();
  final Map<Uri, Future<Uint8List>> _keys = {};

  void close() => _client.close();

  Future<ParsedPlaylist> fetchPlaylist(Uri url) async {
    final res = await _client
        .get(url, headers: headers)
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw HlsException('讀取 m3u8 失敗（HTTP ${res.statusCode}）');
    }
    return parsePlaylist(utf8.decode(res.bodyBytes, allowMalformed: true), url);
  }

  Future<Uint8List> _getKey(Uri uri) {
    return _keys.putIfAbsent(uri, () async {
      final res = await _client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200 || res.bodyBytes.length != 16) {
        throw HlsException('取得解密金鑰失敗（HTTP ${res.statusCode}，可能受保護）');
      }
      return res.bodyBytes;
    });
  }

  Future<Uint8List> _fetchSegment(Segment s, bool stripTs) async {
    Object? last;
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        final h = Map<String, String>.from(headers);
        final r = s.range;
        if (r != null) {
          h['Range'] = 'bytes=${r.offset}-${r.offset + r.length - 1}';
        }
        final res = await _client
            .get(s.uri, headers: h)
            .timeout(const Duration(seconds: 45));
        if (res.statusCode != 200 && res.statusCode != 206) {
          throw HlsException('分段下載失敗（HTTP ${res.statusCode}）#${s.index}');
        }
        var data = res.bodyBytes;
        final k = s.key;
        if (k != null) {
          data = await _aesDecrypt(
              data, await _getKey(k.uri), k.iv ?? _sequenceIv(s.sequence));
        }
        if (stripTs) data = _stripFakeHeader(data);
        return data;
      } catch (e) {
        last = e;
        await Future.delayed(Duration(milliseconds: 500 * (attempt + 1)));
      }
    }
    throw last ?? HlsException('未知錯誤');
  }

  Future<void> download({
    required List<Segment> segments,
    required Segment? init,
    required File output,
    required Directory tmp,
    required CancelFlag cancel,
    required void Function(int done, int total, int bytes) onProgress,
    required void Function() onMerging,
    int concurrency = 6,
  }) async {
    final total = segments.length;
    final isTs = init == null;
    var done = 0;
    var bytes = 0;
    var next = 0;
    Object? fatal;

    if (!tmp.existsSync()) tmp.createSync(recursive: true);
    final initData = init != null ? await _fetchSegment(init, false) : null;

    Future<void> worker() async {
      while (true) {
        if (cancel.cancelled || fatal != null) return;
        final i = next++;
        if (i >= total) return;
        try {
          final data = await _fetchSegment(segments[i], isTs);
          await File('${tmp.path}/$i.seg').writeAsBytes(data);
          bytes += data.length;
          done++;
          onProgress(done, total, bytes);
        } catch (e) {
          fatal ??= e;
          return;
        }
      }
    }

    await Future.wait(
        List.generate(concurrency.clamp(1, total).toInt(), (_) => worker()));

    if (cancel.cancelled) throw HlsException('已取消');
    final err = fatal;
    if (err != null) throw err;

    onMerging();
    final sink = output.openWrite();
    try {
      if (initData != null) sink.add(initData);
      for (var i = 0; i < total; i++) {
        final f = File('${tmp.path}/$i.seg');
        sink.add(await f.readAsBytes());
        await f.delete();
      }
    } finally {
      await sink.close();
    }
  }
}

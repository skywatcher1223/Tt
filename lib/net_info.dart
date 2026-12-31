import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
// net_info.dart — نوع الاتصال الحالي (عبر قناة MainActivity الموجودة).
import 'package:flutter/services.dart';

class NetInfo {
  static const _ch = MethodChannel('com.hatv/security');

  /// true عند الاتصال ببيانات الهاتف (لا Wi‑Fi). عند أي خطأ نرجع false فلا نزعج المستخدم.
  static Future<bool> onMobileData() async {
    try {
      return (await _ch.invokeMethod<bool>('isMobileData')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static const _okKey = 'mobile_data_ok';

  /// هل وافق المستخدم سابقاً على التشغيل ببيانات الهاتف؟ (تبقى الموافقة بين التشغيلات)
  static Future<bool> mobileApproved() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_okKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setMobileApproved(bool v) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (v) {
        await p.setBool(_okKey, true);
      } else {
        await p.remove(_okKey);
      }
    } catch (_) {}
  }

  /// يجب سؤال المستخدم الآن؟ فقط إذا كان على بيانات الهاتف ولم يوافق من قبل. على Wi‑Fi: لا.
  static Future<bool> needsMobileConfirm() async => !await mobileApproved() && await onMobileData();

  /// إجمالي البايتات التي استقبلها التطبيق من الشبكة منذ تشغيله.
  /// يعيد null على المنصات التي لا توفر عداد TrafficStats.
  static Future<int?> rxBytes() async {
    try {
      final value = await _ch.invokeMethod<dynamic>('rxBytes');
      final bytes = value is int ? value : int.tryParse('$value');
      return bytes != null && bytes >= 0 ? bytes : null;
    } catch (_) {
      return null;
    }
  }
}

/// ترويسات موحّدة للفحص وExoPlayer؛ بعض مزوّدي البث يرفضون اختلاف User-Agent بين الطلبين.
const String _defaultStreamUserAgent =
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36';

Map<String, String> _streamRequestHeaders(
  Map<String, String> headers, {
  bool useBrowserUserAgent = false,
}) {
  final result = <String, String>{};
  var hasUserAgent = false;
  for (final entry in headers.entries) {
    final key = entry.key.trim();
    if (key.isEmpty) continue;
    if (key.toLowerCase() == 'user-agent') hasUserAgent = true;
    result[key] = entry.value;
  }
  if (useBrowserUserAgent && !hasUserAgent) {
    result['User-Agent'] = _defaultStreamUserAgent;
  }
  return result;
}

/// تلميح الصيغة: ExoPlayer يخمّن من امتداد الرابط فقط؛ روابط .mpd (DASH) و .m3u8 (HLS) بمعاملات أو بلا امتداد تفشل بدونه.
VideoFormat? streamFormatHint(Uri u) {
  final p = u.path.toLowerCase();
  final all = u.toString().toLowerCase();
  if (p.endsWith('.mpd') || all.contains('.mpd') || all.contains('format=dash') || all.contains('type=dash')) return VideoFormat.dash;
  if (p.endsWith('.m3u8') || all.contains('.m3u8') || all.contains('format=hls') || all.contains('type=hls')) return VideoFormat.hls;
  if (p.endsWith('.mp4') || p.endsWith('.m4v') || p.endsWith('.mkv') || p.endsWith('.webm') || p.endsWith('.mov')) return VideoFormat.other;
  return null;
}

/// يتعرّف على نوع الرابط من محتواه (أول 2KB) لا من اسمه: يعالج index / روابط بلا امتداد / تحويلات.
Future<VideoFormat?> sniffStreamFormat(Uri u, [Map<String, String> headers = const <String, String>{}]) async {
  if (u.scheme != 'http' && u.scheme != 'https') return null;
  final hc = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final requestHeaders = _streamRequestHeaders(headers);
  try {
    final req = await hc.getUrl(u).timeout(const Duration(seconds: 5));
    requestHeaders.forEach((k, v) {
      try {
        req.headers.set(k, v);
      } catch (_) {}
    });
    req.headers.set('Range', 'bytes=0-2047');
    final res = await req.close().timeout(const Duration(seconds: 5));
    final ct = (res.headers.contentType?.mimeType ?? '').toLowerCase();
    final buf = <int>[];
    await for (final chunk in res) {
      buf.addAll(chunk);
      if (buf.length >= 2048) break;
    }
    if (buf.isEmpty) return null;
    final txt = utf8.decode(buf.take(2048).toList(), allowMalformed: true);
    final normalizedText = txt.replaceFirst('\uFEFF', '').toUpperCase();
    if (normalizedText.contains('#EXTM3U') || ct.contains('mpegurl')) return VideoFormat.hls;
    if (normalizedText.contains('<MPD') || ct.contains('dash+xml')) return VideoFormat.dash;
    if (buf.first == 0x47 || ct.contains('mp2t') || ct.contains('video/')) return VideoFormat.other;
    return null;
  } catch (_) {
    return null;
  } finally {
    hc.close(force: true);
  }
}

/// ينشئ المشغّل ويهيّئه: يجرّب الصيغة المكتشفة (محتوى ثم امتداد)، ثم يجرّب بقية الصيغ إن فشل.
/// يرمي الخطأ الأخير إن فشلت كلها (فيكمل المستدعي إلى الرابط البديل كما قبل).
Future<VideoPlayerController> initStream(
  Uri uri,
  Duration timeout, {
  Map<String, String> headers = const <String, String>{},
  bool useBrowserUserAgent = false,
}) async {
  if (uri.scheme == 'file') {
    final c = VideoPlayerController.file(File(uri.toFilePath()));
    try {
      await c.initialize().timeout(timeout);
      return c;
    } catch (_) {
      await c.dispose();
      rethrow;
    }
  }
  // امتداد معروف: نبدأ التهيئة فوراً بلا طلب فحص مسبق (يوفّر جولة شبكة كاملة)؛ الفشل يجرّب بقية الصيغ أدناه.
  final requestHeaders = _streamRequestHeaders(
    headers,
    useBrowserUserAgent: useBrowserUserAgent,
  );
  final first = streamFormatHint(uri) ?? await sniffStreamFormat(uri, requestHeaders);
  final order = <VideoFormat?>[first, ...<VideoFormat?>[VideoFormat.hls, VideoFormat.dash, VideoFormat.other, null].where((f) => f != first)];
  Object? err;
  for (var i = 0; i < order.length; i++) {
    // التجارب الإضافية أقصر كي لا يطول الانتظار
    final t = i == 0 ? timeout : const Duration(seconds: 8);
    final c = VideoPlayerController.networkUrl(uri, formatHint: order[i], httpHeaders: requestHeaders);
    try {
      await c.initialize().timeout(t);
      return c;
    } catch (e) {
      err = e;
      try {
        await c.dispose();
      } catch (_) {}
      if (e is TimeoutException && i == 0 && first != null) break; // انتهت المهلة مع صيغة مؤكدة: الخادم بطيء لا الصيغة خاطئة
    }
  }
  throw err ?? Exception('stream init failed');
}

/// مصدر تشغيل: رابط نظيف + ترويسات HTTP (User-Agent / Referer / …).
class StreamSource {
  const StreamSource(this.url, this.headers);
  final String url;
  final Map<String, String> headers;
}

/// يستخرج الترويسات من: (1) لاحقة الرابط بأسلوب Kodi `https://x/index.m3u8|Referer=https://site/&User-Agent=VLC`
/// (2) حقول القناة user_agent و referer (ويقبل ua / referrer / http_user_agent / http_referrer).
StreamSource parseStreamSource(String raw, [Map<String, dynamic>? ch]) {
  var url = raw.trim();
  final h = <String, String>{};
  String norm(String k) {
    switch (k.toLowerCase().replaceAll('_', '-')) {
      case 'user-agent':
      case 'useragent':
      case 'ua':
        return 'User-Agent';
      case 'referer':
      case 'referrer':
      case 'http-referrer':
        return 'Referer';
      case 'origin':
        return 'Origin';
      case 'cookie':
        return 'Cookie';
      case 'authorization':
        return 'Authorization';
      default:
        return k;
    }
  }

  final i = url.indexOf('|');
  if (i > 0 && url.toLowerCase().startsWith('http')) {
    final tail = url.substring(i + 1);
    url = url.substring(0, i);
    for (final part in tail.split('&')) {
      final e = part.indexOf('=');
      if (e <= 0) continue;
      final k = norm(part.substring(0, e).trim());
      var v = part.substring(e + 1).trim();
      try {
        v = Uri.decodeComponent(v);
      } catch (_) {}
      if (k.isNotEmpty && v.isNotEmpty) h[k] = v;
    }
  }
  if (ch != null) {
    String pick(List<String> keys) {
      for (final k in keys) {
        final v = '${ch[k] ?? ''}'.trim();
        if (v.isNotEmpty && v != 'null') return v;
      }
      return '';
    }

    final ua = pick(const ['user_agent', 'ua', 'http_user_agent']);
    final rf = pick(const ['referer', 'referrer', 'http_referrer']);
    if (ua.isNotEmpty) h.putIfAbsent('User-Agent', () => ua);
    if (rf.isNotEmpty) h.putIfAbsent('Referer', () => rf);
  }
  return StreamSource(url, h);
}

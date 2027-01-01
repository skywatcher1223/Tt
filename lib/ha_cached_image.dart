import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

import 'vod_poster.dart' show normalizeImageUrl;

/// عميل HTTP بمهلة: صورة بطيئة لا تبقى "تحمّل" إلى الأبد.
class _TimeoutClient extends http.BaseClient {
  _TimeoutClient(this._inner, this._timeout);
  final http.Client _inner;
  final Duration _timeout;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _inner.send(request).timeout(_timeout);
}

/// مدير كاش واحد لكل صور التطبيق (ملصقات، شعارات، صور ممثلين).
class HaImageCache {
  HaImageCache._();

  static final CacheManager manager = CacheManager(
    Config(
      'haImages',
      stalePeriod: const Duration(days: 30),
      maxNrOfCacheObjects: 1200,
      fileService: HttpFileService(httpClient: _TimeoutClient(http.Client(), const Duration(seconds: 15))),
    ),
  );

  /// يمسح كل الصور المخزّنة (من الإعدادات عند الحاجة).
  static Future<void> clear() async {
    try {
      await manager.emptyCache();
    } catch (_) {}
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  static const String _ua = 'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36';

  /// ترويسات موحّدة: بعض المصادر ترفض الطلب بلا User-Agent/Referer.
  static Map<String, String> headersFor(String url) {
    final u = Uri.tryParse(url);
    return <String, String>{
      'User-Agent': _ua,
      'Accept': 'image/avif,image/webp,image/png,image/jpeg,image/*;q=0.8',
      if (u != null && u.host.isNotEmpty && !u.host.endsWith('tmdb.org')) 'Referer': '${u.scheme}://${u.host}/',
    };
  }

  static final Set<String> _warming = <String>{};

  /// يحمّل الصور مسبقاً إلى كاش القرص بالترتيب المعطى (الأهم أولاً) وبتوازي محدود،
  /// فتظهر فوراً عند التمرير أو عند فتح التطبيق لاحقاً.
  static Future<void> warm(Iterable<String> urls, {int parallel = 6}) async {
    final queue = <String>[];
    for (final raw in urls) {
      final u = normalizeImageUrl(raw);
      if (u.isNotEmpty && !queue.contains(u) && _warming.add(u)) queue.add(u);
    }
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final u = queue.removeAt(0);
        try {
          final hit = await manager.getFileFromCache(u);
          if (hit == null) await manager.downloadFile(u, authHeaders: headersFor(u));
        } catch (_) {}
        _warming.remove(u);
      }
    }

    await Future.wait(List.generate(parallel, (_) => worker()));
  }

  /// يزيل الصورة من كاش القرص والذاكرة (ملف تالف أو ناقص).
  static Future<void> evict(String url) async {
    try {
      await manager.removeFile(url);
    } catch (_) {}
    try {
      await CachedNetworkImage.evictFromCache(url, cacheManager: manager);
    } catch (_) {}
  }
}

/// صورة من الشبكة بكاش دائم، تُستعمل في كل البطاقات بنفس الطريقة.
///  - تقبل روابط بديلة [fallbackUrls] تُجرَّب بالترتيب عند الفشل.
///  - عند الفشل تُمسح الصورة من الكاش وتُعاد المحاولة مرة واحدة قبل الانتقال للبديل.
///  - تعرض مؤشر تحميل بدل الفراغ، ثم [errorBuilder] عند فشل كل الروابط (والضغط عليه يعيد المحاولة).
class HaCachedImage extends StatefulWidget {
  const HaCachedImage(
    this.url, {
    super.key,
    this.fallbackUrls = const <String>[],
    this.fit,
    this.alignment = Alignment.center,
    this.cacheWidth,
    this.filterQuality = FilterQuality.medium,
    this.errorBuilder,
    this.loadingBuilder,
  });

  final String url;
  final List<String> fallbackUrls;
  final BoxFit? fit;
  final Alignment alignment;
  final int? cacheWidth;
  final FilterQuality filterQuality;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;
  final Widget Function(BuildContext, Widget, ImageChunkEvent?)? loadingBuilder;

  @override
  State<HaCachedImage> createState() => _HaCachedImageState();
}

class _HaCachedImageState extends State<HaCachedImage> {
  static const int _retriesPerUrl = 1;

  late List<String> _urls = _buildUrls();
  int _i = 0; // الرابط الحالي
  int _try = 0; // رقم المحاولة للرابط الحالي
  bool _failed = false; // فشلت كل الروابط
  bool _scheduled = false;
  Timer? _timer;

  List<String> _buildUrls() {
    final out = <String>[];
    for (final raw in <String>[widget.url, ...widget.fallbackUrls]) {
      final u = normalizeImageUrl(raw);
      if (u.isNotEmpty && !out.contains(u)) out.add(u);
    }
    return out;
  }

  @override
  void didUpdateWidget(HaCachedImage old) {
    super.didUpdateWidget(old);
    final next = _buildUrls();
    if (next.join('\n') != _urls.join('\n')) {
      _timer?.cancel();
      _urls = next;
      _i = 0;
      _try = 0;
      _failed = false;
      _scheduled = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onError(String url) {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    // لا نغيّر الحالة أثناء البناء.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await HaImageCache.evict(url); // قد يكون الملف المخزَّن تالفاً أو فارغاً
      if (!mounted) return;
      if (_try < _retriesPerUrl) {
        _timer = Timer(const Duration(milliseconds: 700), () {
          if (!mounted) return;
          setState(() {
            _try++;
            _scheduled = false;
          });
        });
      } else if (_i + 1 < _urls.length) {
        setState(() {
          _i++;
          _try = 0;
          _scheduled = false;
        });
      } else {
        setState(() {
          _failed = true;
          _scheduled = false;
        });
      }
    });
  }

  void _manualRetry() {
    setState(() {
      _i = 0;
      _try = 0;
      _failed = false;
      _scheduled = false;
    });
  }

  Widget _placeholder(BuildContext context) {
    final builder = widget.loadingBuilder;
    if (builder != null) return builder(context, const SizedBox.shrink(), const ImageChunkEvent(cumulativeBytesLoaded: 0, expectedTotalBytes: null));
    return const ColoredBox(color: Color(0xFF1B1038), child: SizedBox.expand());
  }

  @override
  Widget build(BuildContext context) {
    if (_urls.isEmpty) return widget.errorBuilder?.call(context, 'no-url', null) ?? const SizedBox.shrink();
    if (_failed) {
      final err = widget.errorBuilder?.call(context, 'load-failed', null);
      if (err == null) return const SizedBox.shrink();
      return GestureDetector(behavior: HitTestBehavior.deferToChild, onLongPress: _manualRetry, child: err);
    }
    final url = _urls[_i];
    return CachedNetworkImage(
      // مفتاح يتغيّر مع كل محاولة ليُعاد التحميل فعلاً.
      key: ValueKey<String>('$url#$_try'),
      imageUrl: url,
      cacheKey: url,
      cacheManager: HaImageCache.manager,
      httpHeaders: HaImageCache.headersFor(url),
      fit: widget.fit,
      alignment: widget.alignment,
      memCacheWidth: widget.cacheWidth,
      useOldImageOnUrlChange: true,
      fadeInDuration: const Duration(milliseconds: 120),
      fadeOutDuration: Duration.zero,
      placeholderFadeInDuration: Duration.zero,
      imageBuilder: (context, provider) => Image(
        image: provider,
        fit: widget.fit,
        alignment: widget.alignment,
        filterQuality: widget.filterQuality,
        gaplessPlayback: true,
      ),
      placeholder: (context, _) => _placeholder(context),
      errorWidget: (context, failedUrl, error) {
        _onError(failedUrl);
        return _placeholder(context); // نبقى على المؤشر أثناء إعادة المحاولة/البديل
      },
    );
  }
}

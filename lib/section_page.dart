// section_page.dart — صفحة قسم واحد من الرئيسية («أفلام تعرض الآن»، «مسلسلات شائعة»…).
// تعرض محتوى ذلك القسم فقط، بشبكة من 3 أعمدة وتحميل صفحات تلقائي عند التمرير.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'discover_page.dart' show VodPoster, vodTextExtra;
import 'disk_cache.dart';
import 'ha_service.dart';
import 'l10n.dart';
import 'sources/vod_sources.dart';
import 'ui_kit.dart' show kBlack, kRed;
import 'vod_detail_page.dart';

/// دفعة نتائج لصفحة واحدة من القسم.
class SectionBatch {
  const SectionBatch(this.items, this.hasMore);
  final List<Map<String, dynamic>> items;
  final bool hasMore;
}

typedef SectionLoader = Future<SectionBatch> Function(int page);

const int _kLimit = 60;

List<Map<String, dynamic>> _asRows(dynamic d) => [
  for (final e in (d is List ? d : const []))
    if (e is Map) Map<String, dynamic>.from(e),
];

bool _more(Map<String, dynamic> j, int page, int got) {
  if (j['has_more'] is bool) return j['has_more'] as bool;
  final total = (j['total'] as num?)?.toInt();
  return total != null ? page * _kLimit < total : got >= _kLimit;
}

/// قسم يعتمد على نوع وترتيب (أفلام الجديد، المسلسلات الشائعة، الأكثر مشاهدة…).
SectionLoader sortedSection(String kind, {String sort = 'new', bool onlyViewed = false}) => (page) async {
  final j = await HaService.vod(kind: kind, sort: sort, page: page, limit: _kLimit);
  if (j['success'] != true) throw HaException('${j['message'] ?? j['error'] ?? tr('تعذّر تحميل المحتوى')}');
  var items = _asRows(j['data']);
  final more = _more(j, page, items.length);
  if (onlyViewed) items = items.where((m) => ((m['views'] as num?) ?? 0) > 0).toList();
  return SectionBatch(items, more);
};

/// تطبيع نص للمقارنة: أحرف صغيرة، بلا تشكيل لاتيني ولا رموز، وتوحيد الألف والتاء المربوطة.
String _normGenre(String v) {
  var t = v.toLowerCase();
  const from = 'éèêëàâäîïôöùûüçأإآةى';
  const to = 'eeeeaaaiioouuucaaaهي';
  for (var i = 0; i < from.length; i++) {
    t = t.replaceAll(from[i], to[i]);
  }
  return t.replaceAll(RegExp(r'[^a-z0-9\u0600-\u06FF]'), '');
}

/// قسم نوع واحد (Action، Comédie…): أفلام هذا النوع فقط بصفحات متتابعة.
/// [aliases] أسماء النوع بالفرنسية/الإنجليزية/العربية. تُستخدم بيانات TMDB لتصنيف العناصر الخارجية،
/// وتُحفظ النتائج محلياً لتفتح التصنيفات التالية بسرعة دون إعادة مسح المصادر.
SectionLoader genreSection(String kind, List<String> aliases) {
  final keys = [for (final a in aliases) _normGenre(a)].where((k) => k.isNotEmpty).toList();
  final cacheKey = 'genre_${kind}_${keys.join('_')}';
  final collected = <Map<String, dynamic>>[];
  var cacheLoaded = false;
  var sourceHasMore = true;
  var nextSourcePage = 1;
  var loadingMore = false;
  var servedCount = 0;
  final pendingExternal = <Map<String, dynamic>>[];

  bool hasGenre(Map<String, dynamic> item) {
    final raw = item['genres'] ?? item['genre'] ?? item['category'] ?? item['category_name'] ?? '';
    final values = raw is List ? raw.map((e) => '$e') : '$raw'.split(RegExp(r'[,،/|;]'));
    return values.any((g) {
      final n = _normGenre(g);
      return n.isNotEmpty && keys.any((k) => n == k || n.contains(k) || k.contains(n));
    });
  }

  Future<void> loadCache() async {
    if (cacheLoaded) return;
    cacheLoaded = true;
    final saved = await DiskCache.read(cacheKey, maxAge: const Duration(hours: 8));
    if (saved is Map) {
      final rows = saved['items'];
      if (rows is List) {
        collected.addAll(rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)));
      }
      final pending = saved['pending_external'];
      if (pending is List) {
        pendingExternal.addAll(pending.whereType<Map>().map((e) => Map<String, dynamic>.from(e)));
      }
      sourceHasMore = saved['has_more'] == true;
      nextSourcePage = (saved['next_page'] as num?)?.toInt() ?? 1;
    }
  }

  Future<void> scanNextWindow() async {
    if ((!sourceHasMore && pendingExternal.isEmpty) || loadingMore) return;
    loadingMore = true;
    try {
      // إذا بقيت عناصر من الصفحة السابقة، نثري دفعة واحدة فقط قبل طلب صفحة جديدة.
      if (pendingExternal.isEmpty && sourceHasMore) {
        try {
          final j = await HaService.vod(kind: kind, page: nextSourcePage, limit: _kLimit);
          if (j['success'] != true) {
            sourceHasMore = false;
          } else {
            final rows = _asRows(j['data']);
            sourceHasMore = rows.isNotEmpty && _more(j, nextSourcePage, rows.length);
            for (final row in rows) {
              if (VodSources.owns(row['id'])) {
                pendingExternal.add(row);
              } else if (hasGenre(row)) {
                collected.add(row);
              }
            }
          }
        } on SessionExpired {
          rethrow;
        } catch (_) {
          sourceHasMore = false;
        }
        nextSourcePage++;
      }

      if (pendingExternal.isNotEmpty) {
        final batch = pendingExternal.take(60).toList();
        pendingExternal.removeRange(0, batch.length);
        final enriched = await HaService.enrichExternalItems(batch, kind: kind);
        collected.addAll(enriched.where(hasGenre));
      }

      final merged = VodSources.dedupe(collected);
      collected
        ..clear()
        ..addAll(merged);
      await DiskCache.write(cacheKey, <String, dynamic>{
        'items': DiskCache.scrub(collected),
        'pending_external': DiskCache.scrub(pendingExternal),
        'has_more': sourceHasMore || pendingExternal.isNotEmpty,
        'next_page': nextSourcePage,
      });
    } finally {
      loadingMore = false;
    }
  }

  return (page) async {
    await loadCache();
    if (page <= 1) servedCount = 0;
    // في أول فتح نجهّز عدداً يكفي لعرض الشاشة، ثم نكمل عند التمرير.
    final minimumFirstBatch = 18;
    final target = page <= 1 ? minimumFirstBatch : servedCount + _kLimit;
    while (collected.length < target && (sourceHasMore || pendingExternal.isNotEmpty)) {
      await scanNextWindow();
      if (collected.isEmpty && !sourceHasMore) break;
    }
    final start = servedCount;
    final end = (start + _kLimit).clamp(0, collected.length).toInt();
    final items = start >= collected.length
        ? <Map<String, dynamic>>[]
        : collected.sublist(start, end).map((e) => Map<String, dynamic>.from(e)).toList();
    servedCount = end;
    return SectionBatch(items, end < collected.length || sourceHasMore || pendingExternal.isNotEmpty);
  };
}

/// قسم يجمع باقات محددة بالاسم (أطفال وعائلات، أنمي…) بلا تكرار.
///
/// المراحل:
/// 1) صفحات الباقة نفسها (`cat`) من السيرفر والمصادر.
/// 2) حين تنفد (أو لا تعيد شيئاً) وكانت [keywords] معطاة، نمسح الكتالوج العام صفحةً بعد صفحة
///    ونحتفظ بالعناصر التي يطابق تصنيفها/نوعها/اسمها إحدى الكلمات. كان الكود القديم يتوقف عند
///    عناصر الرئيسية التسعة لأن رفوف المصادر الخارجية لا تملك صفحات إضافية.
SectionLoader categoriesSection(
    String kind,
    List<String> categories, {
      List<Map<String, dynamic>> fallback = const <Map<String, dynamic>>[],
      List<String> keywords = const <String>[],
      bool matchTitle = true,
    }) {
  final words = [for (final k in keywords) if (k.trim().isNotEmpty) k.trim().toLowerCase()];
  final canScan = words.isNotEmpty;
  var catalogMode = false; // انتقلنا من صفحات الباقة إلى مسح الكتالوج العام
  var scanPage = 0;
  var fallbackSent = false;

  List<Map<String, dynamic>> withFallback(List<Map<String, dynamic>> list) {
    if (fallbackSent || fallback.isEmpty) return list;
    fallbackSent = true;
    return <Map<String, dynamic>>[...list, ...fallback];
  }

  bool matchesCategory(Map<String, dynamic> item) {
    final value = '${item['category'] ?? item['category_name'] ?? item['genre'] ?? ''}'.trim().toLowerCase();
    if (value.isNotEmpty) {
      final byName = categories.any((category) {
        final c = category.trim().toLowerCase();
        return c.isNotEmpty && (value == c || value.contains(c) || c.contains(value));
      });
      if (byName) return true;
    }
    if (!canScan) return false;
    final extra = <String>[
      for (final k in const ['provider', 'platform', 'network', 'networks', 'studio', 'channel', 'production_companies'])
        if (item[k] != null) item[k] is List ? (item[k] as List).map((e) => e is Map ? '${e['name'] ?? ''}' : '$e').join(' ') : '${item[k]}',
    ].join(' ');
    final text = '${item['category'] ?? ''} ${item['category_name'] ?? ''} ${item['genre'] ?? ''} ${item['genres'] ?? ''} $extra ${matchTitle ? (item['name'] ?? '') : ''}'.toLowerCase();
    final flat = text.replaceAll(RegExp(r'[\s+\-_]'), '');
    return words.any((w) => text.contains(w) || flat.contains(w.replaceAll(RegExp(r'[\s+\-_]'), '')));
  }

  return (page) async {
    Object? firstError;
    if (!catalogMode) {
      // باقة واحدة تفشل (انتهاء مهلة، اسم غير معروف عند السيرفر…) لا تُسقط بقية الباقات.
      final res = await Future.wait([
        for (final c in categories)
          HaService.vod(kind: kind, cat: c, page: page, limit: _kLimit).catchError((Object e) {
            if (e is SessionExpired) throw e;
            firstError ??= e;
            return <String, dynamic>{'success': false};
          }),
      ]);
      final all = <Map<String, dynamic>>[];
      var more = false;
      for (final j in res) {
        if (j['success'] != true) continue;
        final rows = _asRows(j['data']);
        all.addAll(rows);
        if (_more(j, page, rows.length)) more = true;
      }
      if (all.isNotEmpty) {
        final out = VodSources.dedupe(withFallback(all));
        if (more || !canScan) return SectionBatch(out, more);
        catalogMode = true; // انتهت صفحات الباقة: الدفعة التالية من الكتالوج العام
        return SectionBatch(out, true);
      }
      if (firstError is SessionExpired) throw firstError as SessionExpired;
      if (canScan || (page == 1 && fallback.isNotEmpty)) {
        catalogMode = true;
      } else {
        if (firstError is HaException) throw firstError as HaException;
        return const SectionBatch(<Map<String, dynamic>>[], false);
      }
    }

    // مسح الكتالوج العام: نجمع حتى ~12 عنصراً مطابقاً في الاستدعاء الواحد (أو 6 صفحات كحد أقصى).
    final found = <Map<String, dynamic>>[];
    var more = true;
    var tries = 0;
    while (more && found.length < 12 && tries < 6) {
      tries++;
      scanPage++;
      try {
        final j = await HaService.vod(kind: kind, page: scanPage, limit: _kLimit);
        if (j['success'] != true) {
          if (found.isEmpty && scanPage == 1 && fallback.isEmpty) {
            throw HaException('${j['message'] ?? j['error'] ?? tr('تعذّر تحميل المحتوى')}');
          }
          more = false;
          break;
        }
        final rows = _asRows(j['data']);
        found.addAll(rows.where(matchesCategory));
        more = rows.isNotEmpty && scanPage < 80 && _more(j, scanPage, rows.length);
      } on SessionExpired {
        rethrow;
      } catch (_) {
        if (found.isEmpty && !fallbackSent && fallback.isEmpty) rethrow;
        more = false;
      }
    }
    return SectionBatch(VodSources.dedupe(withFallback(found)), more);
  };
}

class SectionPage extends StatefulWidget {
  const SectionPage({super.key, required this.title, required this.loader, required this.onToggle, this.isSaved});

  final String title;
  final SectionLoader loader;
  final void Function(Map<String, dynamic>) onToggle;
  final bool Function(Map<String, dynamic>)? isSaved;

  @override
  State<SectionPage> createState() => _SectionPageState();
}

class _SectionPageState extends State<SectionPage> {
  final _sc = ScrollController();
  List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  int _page = 0;
  bool _busy = false;
  bool _more = true;
  String? _err;

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      if (_sc.hasClients && _sc.position.pixels > _sc.position.maxScrollExtent - 600) _next();
    });
    _next();
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    if (_busy || !_more) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final page = _page + 1;
    try {
      final b = await widget.loader(page);
      if (!mounted) return;
      setState(() {
        _page = page;
        _items = page == 1 ? b.items : VodSources.dedupe([..._items, ...b.items]);
        _more = b.hasMore;
        _busy = false;
      });
      // دفعة فارغة بعد الفلترة وما زال هناك المزيد: نكمل فوراً بدل عرض «لا يوجد محتوى».
      if (_items.isEmpty && _more) {
        _next();
        return;
      }
      // صفحة قصيرة (بعد الفلترة) لا تملأ الشاشة: نكمل التحميل.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _more && _sc.hasClients && _sc.position.maxScrollExtent < 200) _next();
      });
    } on HaException catch (e) {
      if (mounted) setState(() { _busy = false; _err = e.message; });
    } catch (_) {
      if (mounted) setState(() { _busy = false; _err = tr('حدث خطأ غير متوقع'); });
    }
  }

  Future<void> _refresh() async {
    HaService.clearVodCache();
    _page = 0;
    _more = true;
    _items = <Map<String, dynamic>>[];
    await _next();
  }

  void _open(int i) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => VodDetailPage(item: _items[i], related: _items, onToggle: widget.onToggle, isSaved: widget.isSaved),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Scaffold(
        backgroundColor: kBlack,
        body: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 16, 6),
              child: Row(children: [
                IconButton(onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 32)),
                const SizedBox(width: 6),
                Expanded(child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800))),
              ]),
            ),
            Expanded(child: _body()),
          ]),
        ),
      ),
    );
  }

  Widget _body() {
    if (_items.isEmpty) {
      if (_busy) return const Center(child: CircularProgressIndicator(color: kRed));
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_err ?? tr('لا يوجد محتوى في هذا القسم'), style: const TextStyle(color: Colors.white54, fontSize: 15)),
          if (_err != null) TextButton(onPressed: _next, child: Text(tr('إعادة المحاولة'))),
        ]),
      );
    }
    return LayoutBuilder(builder: (context, c) {
      const pad = 12.0, gap = 10.0;
      final w = (c.maxWidth - pad * 2 - gap * 2) / 3;
      return RefreshIndicator(
        color: kRed,
        onRefresh: _refresh,
        child: CustomScrollView(
          controller: _sc,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(pad, 6, pad, 12),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: gap,
                  mainAxisSpacing: 14,
                  mainAxisExtent: w * 1.5 + 7 + vodTextExtra(context),
                ),
                delegate: SliverChildBuilderDelegate(
                      (_, i) => VodPoster(
                    item: _items[i],
                    onTap: () => _open(i),
                    onLongPress: () {
                      HapticFeedback.mediumImpact();
                      widget.onToggle(_items[i]);
                    },
                  ),
                  childCount: _items.length,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 28),
                child: Center(
                  child: _busy
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(color: kRed, strokeWidth: 2.5))
                      : (_err != null ? TextButton(onPressed: _next, child: Text(tr('إعادة المحاولة'))) : const SizedBox.shrink()),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}
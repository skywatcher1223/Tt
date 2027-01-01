// lib/sources/vod_sources.dart — واجهة موحّدة لمصادر المحتوى.
// تدمج نتائج المصادر الأربعة بصمت وبنفس شكل بيانات السيرفر، فلا يظهر اسم أي مصدر في الواجهة.
import 'cinemana_source.dart';
import 'dawwirli_source.dart';
import 'moviebox_source.dart';
import '../url_scrub.dart';
import '../vod_poster.dart';
import 'src_net.dart';
import 'sflix_source.dart';
import 'streamflix_source.dart';
import 'netnaija_source.dart';
import 'akwam_source.dart';
import 'vodu_source.dart';

class _CatRef {
  final String source; // a | c | d
  final String id;
  final bool series;
  _CatRef(this.source, this.id, this.series);
}

class VodSources {
  /// هل المعرّف لعنصر من مصدر خارجي؟
  static bool owns(dynamic id) {
    final s = '$id';
    return SflixSource.owns(s) || StreamFlixSource.owns(s) || CinemanaSource.owns(s) || VoduSource.owns(s) || DawwirliSource.owns(s) || MovieBoxSource.owns(s) || NetnaijaSource.owns(s) || AkwamSource.owns(s);
  }

  static final Map<String, List<_CatRef>> _cats = <String, List<_CatRef>>{}; // عنوان الباقة -> مراجعها في المصادر
  // باقات بلا معرّف قابل للتصفح (رفوف الصفحة الرئيسية في بعض المصادر): نحتفظ بعناصرها لتُعرض عند فتح القسم.
  static final Map<String, List<Map<String, dynamic>>> _shelfItems = <String, List<Map<String, dynamic>>>{};
  static int _configRevision = -1;

  static void _syncSourceConfig() {
    if (_configRevision == SourceConfig.revision) return;
    _configRevision = SourceConfig.revision;
    _rowsCache.clear();
    _cats.clear();
    _shelfItems.clear();
  }

  static Future<List<Map<String, dynamic>>> _safe(String tag, Future<List<Map<String, dynamic>>> f) async {
    try {
      return await f.timeout(const Duration(seconds: 9)); // مصدر بطيء لا يعطّل البقية
    } catch (e) {
      srcLog(tag, e);
      return const [];
    }
  }

  static String _tmdbId(Map<String, dynamic> item) {
    for (final key in const ['tmdb_id', 'tmdbId', 'tmdbID', 'tmdb', 'themoviedb_id']) {
      final value = '${item[key] ?? ''}'.trim();
      if (RegExp(r'^[1-9]\d*$').hasMatch(value)) return value;
    }
    return '';
  }


  static List<Map<String, dynamic>> _sourceRefs(Map<String, dynamic> item) {
    final refs = <Map<String, dynamic>>[];
    final raw = item['_source_refs'];
    if (raw is List) {
      for (final ref in raw) {
        if (ref is Map && '${ref['id'] ?? ''}'.isNotEmpty && '${ref['source'] ?? ''}'.isNotEmpty) {
          refs.add(<String, dynamic>{'source': '${ref['source']}', 'id': '${ref['id']}'});
        }
      }
    }
    final id = '${item['id'] ?? ''}';
    final source = '${item['_s'] ?? ''}';
    if (id.isNotEmpty && source.isNotEmpty && !refs.any((r) => r['source'] == source && r['id'] == id)) {
      refs.add(<String, dynamic>{'source': source, 'id': id});
    }
    return refs;
  }

  /// مفتاح عنوان موحّد: يزيل الوسوم والتشكيل ويوحّد أشكال الألف والياء والتاء المربوطة،
  /// فيتطابق «الفيلم» بين المصادر مهما اختلفت كتابته.
  static String _titleKey(String name) {
    var t = cleanTitle(name).toLowerCase();
    t = t.replaceFirst(RegExp(r'\s*[\(\[]\s*(?:19|20)\d{2}\s*[\)\]]\s*$'), ''); // «Proxies (2026)» = «Proxies»
    t = t
        .replaceAll(RegExp('[\u0622\u0623\u0625\u0671]'), '\u0627') // آأإٱ → ا
        .replaceAll('\u0649', '\u064A') // ى → ي
        .replaceAll('\u0629', '\u0647') // ة → ه
        .replaceAll('\u0640', ''); // تطويل
    t = t.replaceFirst(RegExp(r'^(the|a|an)\s+'), '');
    return normTitle(t);
  }

  static int? _yearOf(Map<String, dynamic> item) {
    final y = int.tryParse('${item['year'] ?? ''}'.replaceAll(RegExp(r'[^0-9]'), ''));
    return (y != null && y > 1800) ? y : null;
  }

  /// هل يجوز دمج العنصرين؟ لا ندمج عناصر السيرفر الأساسي مع غيرها (روابط تشغيلها مختلفة)،
  /// إلا إذا كان المعرّف نفسه.
  static bool _canMerge(Map<String, dynamic> a, Map<String, dynamic> b) {
    final ia = '${a['id'] ?? ''}', ib = '${b['id'] ?? ''}';
    if (ia.isNotEmpty && ia == ib) return true;
    return owns(ia) && owns(ib);
  }

  static bool _sameWork(Map<String, dynamic> a, Map<String, dynamic> b) {
    final ta = _tmdbId(a), tb = _tmdbId(b);
    if (ta.isNotEmpty && tb.isNotEmpty) return ta == tb; // TMDB حاسم
    final ya = _yearOf(a), yb = _yearOf(b);
    if (ya != null && yb != null && (ya - yb).abs() > 1) return false; // إعادة إنتاج مختلفة
    if ('${a['kind'] ?? 'movie'}' == 'episode' || '${b['kind'] ?? 'movie'}' == 'episode') {
      final ea = '${a['episode_num'] ?? ''}', eb = '${b['episode_num'] ?? ''}';
      if (ea.isNotEmpty && eb.isNotEmpty && ea != eb) return false;
    }
    return true;
  }

  static const List<String> _fillFields = ['poster_hd', 'poster_url', 'poster_path', 'tmdb_poster_path', 'logo_url', 'backdrop_url', 'plot', 'year', 'rating', 'lang', 'tmdb_id', 'tmdbId'];

  /// يكمل الحقول الفارغة في [target] (ملصق، وصف، سنة…) من [from] ويحفظ ملصقاته كبدائل.
  static void _absorbMissing(Map<String, dynamic> target, Map<String, dynamic> from) {
    final primary = getVodPoster(target);
    final alts = <String>[
      if (target['_poster_alts'] is List) ...(target['_poster_alts'] as List).map((e) => '$e'),
    ];
    for (final u in getVodPosterCandidates(from)) {
      if (u != primary && !alts.contains(u)) alts.add(u);
    }
    if (alts.isNotEmpty) target['_poster_alts'] = alts;
    for (final field in _fillFields) {
      final oldValue = target[field];
      final newValue = from[field];
      if ((oldValue == null || '$oldValue'.trim().isEmpty) && newValue != null && '$newValue'.trim().isNotEmpty) {
        target[field] = newValue;
      }
    }
  }

  /// يخلط النتائج ويحافظ على كل معرّفات المصادر في عنصر موحّد (يظهر العمل مرة واحدة).
  /// المطابقة بمعرّف TMDB أولاً، ثم العنوان الموحَّد مع تقارب السنة عند غيابه.
  static List<Map<String, dynamic>> _merge(List<List<Map<String, dynamic>>> lists) {
    final out = <Map<String, dynamic>>[];
    final byTmdb = <String, int>{};
    final byTitle = <String, List<int>>{};
    final longest = lists.fold<int>(0, (m, l) => l.length > m ? l.length : m);
    for (var i = 0; i < longest; i++) {
      for (final list in lists) {
        if (i >= list.length) continue;
        final item = Map<String, dynamic>.from(list[i]);
        final kind = '${item['kind'] ?? 'movie'}'.toLowerCase();
        final title = _titleKey('${item['name'] ?? ''}');
        if (title.isEmpty) {
          out.add(item); // بلا عنوان: لا يمكن مطابقته، نُبقيه كما هو
          continue;
        }
        final tmdb = _tmdbId(item);
        final tmdbKey = tmdb.isEmpty ? '' : '$kind|$tmdb';
        final titleKey = '$kind|$title';

        int? index = tmdbKey.isEmpty ? null : byTmdb[tmdbKey];
        if (index != null && !_canMerge(out[index], item)) index = null;
        if (index == null) {
          for (final cand in byTitle[titleKey] ?? const <int>[]) {
            if (_canMerge(out[cand], item) && _sameWork(out[cand], item)) {
              index = cand;
              break;
            }
          }
        }

        // نفس العمل عند السيرفر وعند مصدر خارجي: لا يُدمجان (روابط تشغيل مختلفة) لكن لا يظهران مرتين؛
        // عنصر السيرفر هو الذي يبقى، ويستفيد من ملصق/وصف الآخر إن كانت بياناته ناقصة.
        if (index == null) {
          int? dup;
          for (final cand in byTitle[titleKey] ?? const <int>[]) {
            final c = out[cand];
            if (owns('${c['id'] ?? ''}') != owns('${item['id'] ?? ''}') && _sameWork(c, item)) {
              dup = cand;
              break;
            }
          }
          if (dup != null) {
            final cur = out[dup];
            if (owns('${cur['id'] ?? ''}')) {
              // الموجود خارجي والجديد من السيرفر: نستبدله بعنصر السيرفر في نفس المكان.
              final server = item;
              _absorbMissing(server, cur);
              out[dup] = server;
            } else {
              _absorbMissing(cur, item);
            }
            continue;
          }
        }

        if (index == null) {
          final refs = _sourceRefs(item);
          if (refs.isNotEmpty) item['_source_refs'] = refs;
          final at = out.length;
          out.add(item);
          (byTitle[titleKey] ??= <int>[]).add(at);
          if (tmdbKey.isNotEmpty) byTmdb[tmdbKey] = at;
          continue;
        }

        final current = out[index];
        (byTitle[titleKey] ??= <int>[]);
        if (!byTitle[titleKey]!.contains(index)) byTitle[titleKey]!.add(index);
        if (tmdbKey.isNotEmpty) byTmdb[tmdbKey] = index;

        final refs = _sourceRefs(current);
        for (final ref in _sourceRefs(item)) {
          if (!refs.any((r) => r['source'] == ref['source'] && r['id'] == ref['id'])) refs.add(ref);
        }
        if (refs.isNotEmpty) current['_source_refs'] = refs;

        // كل ملصقات المصادر تُحفظ كبدائل: إن فشل الأول يُعرض التالي.
        final primary = getVodPoster(current);
        final alts = <String>[
          if (current['_poster_alts'] is List) ...(current['_poster_alts'] as List).map((e) => '$e'),
        ];
        for (final u in getVodPosterCandidates(item)) {
          if (u != primary && !alts.contains(u)) alts.add(u);
        }
        if (alts.isNotEmpty) current['_poster_alts'] = alts;

        // احتفظ بأفضل بيانات وصفية دون استبدال بيانات غير فارغة.
        for (final field in _fillFields) {
          final oldValue = current[field];
          final newValue = item[field];
          if ((oldValue == null || '$oldValue'.trim().isEmpty) && newValue != null && '$newValue'.trim().isNotEmpty) {
            current[field] = newValue;
          }
        }
        if (current['_s'] == null && item['_s'] != null) current['_s'] = item['_s'];
      }
    }
    return out;
  }

  /// يزيل التكرار من قائمة (حتى لو جاءت من صفحات أو صفوف مختلفة): العمل الموجود في عدة
  /// مصادر يصبح عنصراً واحداً تُجمع مصادره في `_source_refs`. الترتيب الأصلي محفوظ.
  static List<Map<String, dynamic>> dedupe(Iterable<dynamic> items) => _merge(<List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[
          for (final e in items)
            if (e is Map) Map<String, dynamic>.from(e),
        ],
      ]);

  static List<Map<String, dynamic>> _tagSource(List<Map<String, dynamic>> items, String source) =>
      [for (final item in items) <String, dynamic>{...item, '_s': source}];

  /// أسماء المصادر لا تظهر في عناوين الصفوف.
  static String _cleanRow(String t) {
    final c = t
        .replaceAll(RegExp(r'دورلي|سينمانا|vodu|dawwirli|cinemana', caseSensitive: false), '')
        .replaceAll(RegExp(r'^[\s·|:\-–—]+|[\s·|:\-–—]+$'), '')
        .trim();
    return c.isEmpty ? 'مختارات' : c;
  }

  /// صفحة من الكتالوج. cat = عنوان باقة سبق عرضها في rows().
  static Future<List<Map<String, dynamic>>> catalog({String kind = '', String q = '', int page = 1, String cat = ''}) async {
    _syncSourceConfig();
    final kinds = kind == 'movie' ? [false] : (kind == 'series' ? [true] : [false, true]);
    final jobs = <Future<List<Map<String, dynamic>>>>[];
    for (final s in kinds) {
      if (cat.isEmpty) {
        if (SourceConfig.on('a')) jobs.add(_safe('a', CinemanaSource.catalog(series: s, q: q, page: page)).then((v) => _tagSource(v, 'a')));
        if (SourceConfig.on('b')) jobs.add(_safe('b', VoduSource.catalog(series: s, q: q, page: page)).then((v) => _tagSource(v, 'b')));
        if (SourceConfig.on('c')) jobs.add(_safe('c', DawwirliSource.catalog(series: s, q: q, page: page)).then((v) => _tagSource(v, 'c')));
        if (SourceConfig.on('d')) jobs.add(_safe('d', MovieBoxSource.catalog(series: s, q: q, page: page)).then((v) => _tagSource(v, 'd')));
        if (SourceConfig.on('e')) jobs.add(_safe('e', SflixSource.catalog(series: s, q: q, page: page)).then((v) => _tagSource(v, 'e')));
        if (SourceConfig.on('f')) jobs.add(_safe('f', NetnaijaSource.catalog(series: s, q: q, page: page)).then((v) => _tagSource(v, 'f')));
        if (SourceConfig.on('g') && q.trim().isNotEmpty) jobs.add(_safe('g', AkwamSource.catalog(series: s, q: q, page: page)).then((v) => _tagSource(v, 'g')));
        if (SourceConfig.on('h')) jobs.add(_safe('h', StreamFlixSource.catalog(series: s, q: q, page: page)).then((v) => _tagSource(v, 'h')));
      }
    }
    if (cat.isNotEmpty) {
      for (final ref in _cats[cat] ?? const <_CatRef>[]) {
        if ((kind == 'movie' && ref.series) || (kind == 'series' && !ref.series)) continue;
        if (!SourceConfig.on(ref.source)) continue;
        if (ref.source == 'a') {
          jobs.add(_safe('a', CinemanaSource.catalog(series: ref.series, page: page, category: ref.id)).then((v) => _tagSource(v, 'a')));
        } else if (ref.source == 'd') {
          jobs.add(_safe('d', MovieBoxSource.rankingPage(ref.id, ref.series, page)).then((v) => _tagSource(v, 'd')));
        } else {
          jobs.add(_safe('c', DawwirliSource.categoryPage(ref.id, ref.series, page)).then((v) => _tagSource(v, 'c')));
        }
      }
      final shelf = <Map<String, dynamic>>[
        if (page == 1)
          for (final m in _shelfItems[cat] ?? const <Map<String, dynamic>>[])
            if (kind.isEmpty || (kind == 'series') == ('${m['kind']}' == 'series')) Map<String, dynamic>.from(m),
      ];
      if (jobs.isEmpty && shelf.isEmpty) return const [];
      if (shelf.isNotEmpty) jobs.add(Future<List<Map<String, dynamic>>>.value(shelf));
    }
    final lists = await Future.wait(jobs);
    final merged = _merge(lists);
    if (cat.isNotEmpty) {
      for (final m in merged) {
        m['category'] = cat;
      }
    }
    return merged;
  }

  /// صفوف الباقات للأفلام أو المسلسلات: [{category, count, items}].
  static final Map<String, List<Object>> _rowsCache = <String, List<Object>>{}; // مفتاح -> [انتهاء، الصفوف]

  /// سحب للتحديث: يتجاهل كل ما في الذاكرة.
  static void clearCache() {
    _rowsCache.clear();
    StreamFlixSource.clearCache();
    SrcNet.clear();
  }

  static Future<List<Map<String, dynamic>>> rows({String kind = 'movie', int per = 15}) async {
    _syncSourceConfig();
    final key = '$kind|$per';
    final hit = _rowsCache[key];
    if (hit != null && (hit[0] as int) > DateTime.now().millisecondsSinceEpoch) return hit[1] as List<Map<String, dynamic>>;
    final out = await _buildRows(kind, per);
    if (out.isNotEmpty) _rowsCache[key] = <Object>[DateTime.now().millisecondsSinceEpoch + 300000, out];
    return out;
  }

  static Future<List<Map<String, dynamic>>> _buildRows(String kind, int per) async {
    final series = kind == 'series';
    final a = await Future.wait([
      _rowsOf('a', () => CinemanaSource.shelves(series: series)),
      _rowsOf('c', () => DawwirliSource.shelves(series: series)),
      _rowsOf('d', () => MovieBoxSource.shelves(series: series)),
      _rowsOf('f', () => NetnaijaSource.shelves(series: series)),
      (SourceConfig.on('b') ? _safe('b', VoduSource.catalog(series: series)) : Future<List<Map<String, dynamic>>>.value(const <Map<String, dynamic>>[])).then((items) => items.isEmpty
          ? <Map<String, dynamic>>[]
          : [<String, dynamic>{'title': 'أضيف حديثًا', 'id': '', 'items': items, '_s': 'b'}]),
      (SourceConfig.on('e') ? _safe('e', SflixSource.catalog(series: series)) : Future<List<Map<String, dynamic>>>.value(const <Map<String, dynamic>>[])).then((items) => items.isEmpty
          ? <Map<String, dynamic>>[]
          : [<String, dynamic>{'title': 'أضيف حديثًا', 'id': '', 'items': items, '_s': 'e'}]),
      (SourceConfig.on('h') ? _safe('h', StreamFlixSource.shelves(series: series)) : Future<List<Map<String, dynamic>>>.value(const <Map<String, dynamic>>[])),
    ]);
    final by = <String, List<Map<String, dynamic>>>{};
    for (final list in a) {
      for (final r in list) {
        final title = _cleanRow('${r['title']}');
        final src = '${r['_s']}';
        final id = '${r['id']}';
        if (id.isNotEmpty && (src == 'a' || src == 'c' || src == 'd')) {
          final refs = _cats[title] ??= <_CatRef>[];
          if (!refs.any((x) => x.source == src && x.id == id && x.series == series)) refs.add(_CatRef(src, id, series));
        }
        if (id.isEmpty || !(src == 'a' || src == 'c' || src == 'd')) {
          final bucket = _shelfItems[title] ??= <Map<String, dynamic>>[];
          for (final rawItem in (r['items'] as List)) {
            if (rawItem is Map && !bucket.any((x) => '${x['id']}' == '${rawItem['id']}')) {
              bucket.add(<String, dynamic>{...Map<String, dynamic>.from(rawItem), '_s': '${rawItem['_s'] ?? src}'});
            }
          }
        }
        (by[title] ??= []).addAll([
          for (final rawItem in (r['items'] as List))
            if (rawItem is Map) <String, dynamic>{...Map<String, dynamic>.from(rawItem), '_s': '${rawItem['_s'] ?? src}'}
        ]);
      }
    }
    final out = <Map<String, dynamic>>[];
    by.forEach((title, items) {
      final merged = _merge([items]);
      for (final m in merged) {
        m['category'] = title;
      }
      final cut = merged.take(per).toList();
      if (cut.isNotEmpty) out.add({'category': title, 'count': merged.length, 'items': cut});
    });
    return out;
  }

  static Future<List<Map<String, dynamic>>> _rowsOf(String tag, Future<List<Map<String, dynamic>>> Function() f) async {
    if (!SourceConfig.on(tag)) return const [];
    try {
      final rows = await f().timeout(const Duration(seconds: 12));
      return [for (final r in rows) <String, dynamic>{...r, '_s': tag}];
    } catch (e) {
      srcLog(tag, e);
      return const [];
    }
  }

  /// يجمع مواسم وحلقات جميع مصادر المسلسل في قائمة موحّدة مع حفظ مراجع كل حلقة.
  static Future<Map<String, dynamic>> episodesFor(Map<String, dynamic> series) async {
    final refs = _sourceRefs(series);
    if (refs.isEmpty) {
      final id = '${series['id'] ?? ''}';
      final source = CinemanaSource.owns(id) ? 'a' : VoduSource.owns(id) ? 'b' : DawwirliSource.owns(id) ? 'c' : MovieBoxSource.owns(id) ? 'd' : SflixSource.owns(id) ? 'e' : StreamFlixSource.owns(id) ? 'h' : NetnaijaSource.owns(id) ? 'f' : AkwamSource.owns(id) ? 'g' : '';
      if (source.isNotEmpty) refs.add({'source': source, 'id': id});
    }
    final bySeason = <int, List<Map<String, dynamic>>>{};
    final report = <String>[]; // تشخيص مؤقت
    for (final ref in refs) {
      final source = '${ref['source']}';
      final id = '${ref['id']}';
      try {
        final result = await episodes(id);
        final seasons = result['seasons'];
        report.add('$source=${seasons is List ? seasons.length : 'off'}${source == 'h' ? ' ${StreamFlixSource.lastError}' : ''}');
        if (seasons is! List) continue;
        for (final seasonData in seasons) {
          if (seasonData is! Map || seasonData['episodes'] is! List) continue;
          final seasonNo = int.tryParse('${seasonData['season']}') ?? 1;
          for (final rawEpisode in seasonData['episodes'] as List) {
            if (rawEpisode is! Map) continue;
            final episode = <String, dynamic>{...Map<String, dynamic>.from(rawEpisode)};
            final episodeId = '${episode['id'] ?? ''}';
            if (episodeId.isEmpty) continue;
            episode['kind'] = 'episode';
            episode['season'] = int.tryParse('${episode['season'] ?? seasonNo}') ?? seasonNo;
            episode['series_row_id'] = series['id'];
            episode['series_name'] = series['name'];
            episode['_s'] = source;
            episode['_source_refs'] = <Map<String, dynamic>>[{'source': source, 'id': episodeId}];
            (bySeason[seasonNo] ??= <Map<String, dynamic>>[]).add(episode);
          }
        }
      } catch (e) {
        report.add('$source: $e');
        srcLog('episodes-$source', e);
      }
    }
    final out = <Map<String, dynamic>>[];
    for (final seasonNo in (bySeason.keys.toList()..sort())) {
      final merged = _merge([bySeason[seasonNo]!]);
      merged.sort((a, b) => (int.tryParse('${a['episode_num'] ?? 0}') ?? 0).compareTo(int.tryParse('${b['episode_num'] ?? 0}') ?? 0));
      if (merged.isNotEmpty) out.add({'season': seasonNo, 'episodes': merged});
    }
    return <String, dynamic>{'success': out.isNotEmpty, 'seasons': out, if (out.isEmpty) 'message': 'لا توجد حلقات متاحة حاليًا\n[${report.join(' | ')}]'};
  }

  /// مواسم وحلقات مسلسل بشكل استجابة السيرفر.
  static Future<Map<String, dynamic>> episodes(dynamic id) async {
    _syncSourceConfig();
    final s = '$id';
    List<Map<String, dynamic>> seasons;
    if (CinemanaSource.owns(s) && SourceConfig.on('a')) {
      seasons = await CinemanaSource.seasons(s);
    } else if (VoduSource.owns(s) && SourceConfig.on('b')) {
      seasons = await VoduSource.seasons(s);
    } else if (DawwirliSource.owns(s) && SourceConfig.on('c')) {
      seasons = await DawwirliSource.seasons(s);
    } else if (MovieBoxSource.owns(s) && SourceConfig.on('d')) {
      seasons = await MovieBoxSource.seasons(s);
    } else if (SflixSource.owns(s) && SourceConfig.on('e')) {
      seasons = await SflixSource.seasons(s);
    } else if (StreamFlixSource.owns(s) && SourceConfig.on('h')) {
      seasons = await StreamFlixSource.seasons(s);
    } else if (AkwamSource.owns(s) && SourceConfig.on('g')) {
      seasons = await AkwamSource.seasons(s);
    } else {
      return <String, dynamic>{'success': false};
    }
    return <String, dynamic>{'success': seasons.isNotEmpty, 'seasons': seasons, if (seasons.isEmpty) 'message': 'لا توجد حلقات متاحة حاليًا'};
  }

  /// حقول إضافية (وصف، سنة، تقييم...) تُدمج في العنصر؛ تُرجع {} عند الفشل.
  static Future<Map<String, dynamic>> hydrate(Map<String, dynamic> item) async {
    _syncSourceConfig();
    final s = '${item['id']}';
    try {
      if (SourceConfig.on('a') && CinemanaSource.owns(s)) return await CinemanaSource.detail(s);
      if (SourceConfig.on('b') && VoduSource.owns(s)) return await VoduSource.detail(s);
      if (SourceConfig.on('c') && DawwirliSource.owns(s)) return await DawwirliSource.detail(s);
      if (SourceConfig.on('d') && MovieBoxSource.owns(s)) return await MovieBoxSource.detail(s);
      if (SourceConfig.on('f') && NetnaijaSource.owns(s)) return await NetnaijaSource.detail(s);
      if (SourceConfig.on('g') && AkwamSource.owns(s)) return await AkwamSource.detail(s);
      if (SourceConfig.on('e') && SflixSource.owns(s)) return await SflixSource.detail(s);
      if (SourceConfig.on('h') && StreamFlixSource.owns(s)) return await StreamFlixSource.detail(s);
    } catch (e) {
      srcLog('detail', e);
    }
    return <String, dynamic>{};
  }

  /// يملأ روابط التشغيل في العنصر: الأفضل في primary_url/active_url والبدائل (جودات أخرى/دبلجات) في alt_url_1..3،
  /// ويحفظ وصف كل رابط في src_labels (مفتاحه بصمة الرابط) ليعرضه المشغّل. true عند النجاح.
  static Future<List<Map<String, String>>> _streamsFor(String source, String id) async {
    switch (source) {
      case 'a': return SourceConfig.on('a') && CinemanaSource.owns(id) ? CinemanaSource.streams(id) : const [];
      case 'b': return SourceConfig.on('b') && VoduSource.owns(id) ? VoduSource.streams(id) : const [];
      case 'c':
        if (!SourceConfig.on('c') || !DawwirliSource.owns(id)) return const [];
        final url = DawwirliSource.streamUrl(id);
        return url == null ? const [] : <Map<String, String>>[{'url': url, 'quality': ''}];
      case 'd': return SourceConfig.on('d') && MovieBoxSource.owns(id) ? MovieBoxSource.streams(id) : const [];
      case 'e': return SourceConfig.on('e') && SflixSource.owns(id) ? SflixSource.streams(id) : const [];
      case 'h': return SourceConfig.on('h') && StreamFlixSource.owns(id) ? StreamFlixSource.streams(id) : const [];
      case 'f': return SourceConfig.on('f') && NetnaijaSource.owns(id) ? NetnaijaSource.streams(id) : const [];
      case 'g': return SourceConfig.on('g') && AkwamSource.owns(id) ? AkwamSource.streams(id) : const [];
      default: return const [];
    }
  }

  /// يجمع روابط كل المصادر المتاحة للعمل نفسه. أفضل جودة متوافقة أولاً، ثم بدائل السيرفرات.
  static Future<bool> ensureUrl(Map<String, dynamic> item) async {
    _syncSourceConfig();
    final refs = _sourceRefs(item);
    if (item['_sources_resolved'] == true && refs.isNotEmpty && refs.every((ref) => SourceConfig.on('${ref['source']}')) && ('${item['primary_url'] ?? ''}'.isNotEmpty || '${item['active_url'] ?? ''}'.isNotEmpty || '${item['alt_url_1'] ?? ''}'.isNotEmpty)) return true;
    if (refs.isEmpty) {
      final id = '${item['id'] ?? ''}';
      final source = CinemanaSource.owns(id) ? 'a' : VoduSource.owns(id) ? 'b' : DawwirliSource.owns(id) ? 'c' : MovieBoxSource.owns(id) ? 'd' : SflixSource.owns(id) ? 'e' : StreamFlixSource.owns(id) ? 'h' : NetnaijaSource.owns(id) ? 'f' : AkwamSource.owns(id) ? 'g' : '';
      if (source.isNotEmpty) refs.add({'source': source, 'id': id});
    }
    if (refs.isEmpty) return ('${item['primary_url'] ?? ''}'.isNotEmpty || '${item['active_url'] ?? ''}'.isNotEmpty || '${item['alt_url_1'] ?? ''}'.isNotEmpty);

    final hadSourceRefs = refs.isNotEmpty;
    refs.removeWhere((ref) => !SourceConfig.on('${ref['source']}'));
    if (refs.isEmpty) {
      if (hadSourceRefs) {
        item.removeWhere((key, value) => key == 'primary_url' || key == 'active_url' || key.toString().startsWith('alt_url_'));
        item.remove('_sources_resolved');
        item.remove('src_labels');
      }
      return hadSourceRefs ? false : ('${item['primary_url'] ?? ''}'.isNotEmpty || '${item['active_url'] ?? ''}'.isNotEmpty || '${item['alt_url_1'] ?? ''}'.isNotEmpty);
    }
    final collected = <Map<String, String>>[];
    final resolved = await Future.wait(refs.map((ref) async {
      final source = '${ref['source']}';
      final id = '${ref['id']}';
      try {
        final streams = await _streamsFor(source, id).timeout(const Duration(seconds: 12));
        return <Map<String, String>>[
          for (final stream in streams)
            if ((stream['url'] ?? '').trim().isNotEmpty)
              <String, String>{
                'url': stream['url']!.trim(),
                'quality': (stream['quality'] ?? '').trim(),
                'source': source,
              },
        ];
      } catch (e) {
        srcLog('stream-$source', e);
        return const <Map<String, String>>[];
      }
    }));
    for (final streams in resolved) {
      for (final stream in streams) {
        if (collected.any((x) => x['url'] == stream['url'])) continue;
        collected.add(stream);
      }
    }
    if (collected.isEmpty) return false;

    int height(Map<String, String> stream) => int.tryParse(RegExp(r'\d+').firstMatch(stream['quality'] ?? '')?.group(0) ?? '') ?? 0;
    collected.sort((a, b) {
      final ah = height(a), bh = height(b);
      final aSupported = ah == 0 || ah <= 1080;
      final bSupported = bh == 0 || bh <= 1080;
      if (aSupported != bSupported) return aSupported ? -1 : 1;
      return bh.compareTo(ah);
    });

    // احجز رابطاً لكل مصدر أساسي أولاً (SFlix/Cinemana/Vodu/Dawwirli)،
    // حتى لا يحجب MovieBox الاختياري أحد المصادر الأربعة المطلوبة.
    final selected = <Map<String, String>>[];
    for (final source in const ['e', 'h', 'a', 'b', 'c']) {
      final match = collected.where((stream) => stream['source'] == source);
      if (match.isNotEmpty) selected.add(match.first);
    }
    // الأفضل جودةً يبدأ التشغيل تلقائياً، مع بقاء بديل واحد من كل مصدر.
    selected.sort((a, b) => height(b).compareTo(height(a)));
    // إذا كانت بعض المصادر الأساسية غير متاحة، أضف الروابط المتبقية بما فيها MovieBox.
    for (final stream in collected) {
      if (selected.length >= 6) break;
      if (!selected.any((x) => x['url'] == stream['url'])) selected.add(stream);
    }
    item.removeWhere((key, value) => key == 'primary_url' || key == 'active_url' || key.toString().startsWith('alt_url_'));
    final labels = <String, String>{};
    for (var i = 0; i < selected.length; i++) {
      final stream = selected[i];
      final url = stream['url']!;
      final quality = stream['quality'] ?? '';
      if (i == 0) {
        item['primary_url'] = url;
        item['active_url'] = url;
      } else {
        item['alt_url_$i'] = url;
      }
      // لا نكشف اسم المزود في واجهة المشاهدة؛ تظهر أرقام السيرفرات فقط،
      // ويمكن عرض الجودة إن كانت معروفة دون اسم المصدر.
      labels[UrlScrub.fp(url)] = quality;
    }
    item['src_labels'] = labels;
    item['_sources_resolved'] = true;
    item['_source_refs'] = refs;
    return true;
  }

}


import 'ha_cached_image.dart';
import 'vod_poster.dart';
import 'poster_resolver.dart';
import 'package:flutter/material.dart';

import 'discover_pickers.dart';
import 'ha_service.dart';
import 'sources/vod_sources.dart';
import 'player_page.dart';
import 'ui_kit.dart';
import 'vod_detail_page.dart';
import 'l10n.dart';

const Map<String, String> kLangNames = {
  'ar': 'عربي', 'en': 'إنجليزي', 'fr': 'فرنسي', 'tr': 'تركي', 'es': 'إسباني', 'de': 'ألماني',
  'it': 'إيطالي', 'hi': 'هندي', 'ko': 'كوري', 'fa': 'فارسي', 'ru': 'روسي',
  'ja': 'اليابانية', 'zh': 'الصينية', 'cn': 'الكانتونية', 'pt': 'البرتغالية', 'nl': 'الهولندية',
  'sv': 'السويدية', 'no': 'النرويجية', 'nb': 'النرويجية', 'nn': 'النرويجية (نينورسك)',
  'da': 'الدنماركية', 'fi': 'الفنلندية', 'pl': 'البولندية', 'cs': 'التشيكية',
  'sk': 'السلوفاكية', 'hu': 'المجرية', 'ro': 'الرومانية', 'bg': 'البلغارية',
  'el': 'اليونانية', 'he': 'العبرية', 'th': 'التايلاندية', 'id': 'الإندونيسية',
  'ms': 'الماليزية', 'vi': 'الفيتنامية', 'uk': 'الأوكرانية', 'sr': 'الصربية',
  'hr': 'الكرواتية', 'bs': 'البوسنية', 'sl': 'السلوفينية', 'lt': 'الليتوانية',
  'lv': 'اللاتفية', 'et': 'الإستونية', 'is': 'الآيسلندية', 'ga': 'الأيرلندية',
  'sq': 'الألبانية', 'hy': 'الأرمنية', 'az': 'الأذربيجانية', 'ka': 'الجورجية',
  'kk': 'الكازاخية', 'uz': 'الأوزبكية', 'ur': 'الأردية', 'bn': 'البنغالية',
  'ta': 'التاميلية', 'te': 'التيلوغوية', 'ml': 'المالايالامية', 'mr': 'الماراثية',
  'gu': 'الغوجاراتية', 'pa': 'البنجابية', 'kn': 'الكانادية', 'ne': 'النيبالية',
  'si': 'السنهالية', 'my': 'البورمية', 'km': 'الخميرية', 'lo': 'اللاوية',
  'mn': 'المنغولية', 'ps': 'البشتوية', 'ku': 'الكردية', 'am': 'الأمهرية',
  'sw': 'السواحيلية', 'af': 'الأفريقانية', 'ca': 'الكتالونية', 'eu': 'الباسكية',
  'gl': 'الغاليسية', 'la': 'اللاتينية', 'tl': 'التاغالوغية', 'as': 'الآسامية',
  'ab': 'الأبخازية', 'an': 'الأراغونية', 'mk': 'المقدونية', 'be': 'البيلاروسية',
  'mt': 'المالطية', 'cy': 'الويلزية', 'tg': 'الطاجيكية', 'ky': 'القرغيزية',
  'tk': 'التركمانية', 'yi': 'اليديشية', 'eo': 'الإسبرانتو', 'xx': 'بدون لغة',
  'zu': 'الزولو', 'xh': 'الخوسا', 'yo': 'اليوروبا', 'ha': 'الهوسا',
  'so': 'الصومالية', 'ti': 'التغرينية', 'sd': 'السندية', 'sa': 'السنسكريتية',
  'bo': 'التبتية', 'ug': 'الأويغورية', 'jv': 'الجاوية', 'fo': 'الفاروية',
  'lb': 'اللوكسمبورغية', 'br': 'البريتونية', 'co': 'الكورسيكية',
  'oc': 'الأوكسيتانية', 'qu': 'الكيتشوا', 'mi': 'الماورية',
  'sm': 'الساموية', 'ht': 'الكريولية الهايتية',
};


/// «2022 • ★ 8.3 • AR»
String vodMetaText(Map<String, dynamic> m) {
  final parts = <String>[];

  if (m['year'] != null) {
    parts.add('${m['year']}');
  }

  final r = m['rating'];
  if (r is num && r > 0) {
    parts.add('★ ${r.toStringAsFixed(1)}');
  }

  final l = '${m['lang'] ?? ''}';
  if (l.isNotEmpty) {
    parts.add(l.toUpperCase());
  }

  return parts.join('  •  ');
}

double vodTextExtra(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(64) + 6;

/// بطاقة بوستر الفيلم أو المسلسل.
class VodPoster extends StatelessWidget {
  const VodPoster({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.width,
    this.compact = false,
  });

  final Map<String, dynamic> item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final double? width;
  final bool compact;

  Widget _fallback(String name) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF30205A), Color(0xFF100B20), Color(0xFF21143D)],
      ),
    ),
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(9),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.movie_creation_outlined, color: Colors.white38, size: compact ? 27 : 36),
            const SizedBox(height: 8),
            Text(
              name.isEmpty ? 'HA TV' : name,
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white70,
                fontSize: compact ? 10.5 : 12,
                height: 1.25,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: VodPosterResolver.revision,
        builder: (context, _, __) => _buildCard(context),
      );

  Widget _buildCard(BuildContext context) {
    final name = '${item['name'] ?? ''}';
    VodPosterResolver.ensure(item); // لا ملصق في القائمة؟ نجلبه من التفاصيل تلقائياً
    final candidates = getVodPosterCandidates(item);
    final url = candidates.isEmpty ? '' : candidates.first;

    final r = item['rating'];
    final hasRating = r is num && r > 0;
    final year = '${item['year'] ?? ''}'.trim();
    final lang = '${item['lang'] ?? ''}'.trim();
    final meta = <String>[if (year.isNotEmpty && year != 'null') year, if (lang.isNotEmpty) lang.toUpperCase()].join('  •  ');
    final radius = BorderRadius.circular(compact ? 13 : 14);

    final card = InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: radius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: Colors.white.withValues(alpha: .09)),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .45), blurRadius: 10, offset: const Offset(0, 5))],
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    url.isEmpty
                        ? _fallback(name)
                        : HaCachedImage(
                            url,
                            fallbackUrls: candidates.skip(1).toList(),
                            fit: BoxFit.cover,
                            cacheWidth: 360,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, __, ___) => _fallback(name),
                          ),
                    // تدرّج خفيف أسفل الصورة يعطي عمقاً ويُبرز الحواف
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 46,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black.withValues(alpha: .55)],
                          ),
                        ),
                      ),
                    ),
                    if (hasRating)
                      PositionedDirectional(
                        top: 6,
                        start: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                          decoration: BoxDecoration(color: Colors.black.withValues(alpha: .62), borderRadius: BorderRadius.circular(8)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.star_rounded, color: Color(0xFFFFC53D), size: 11.5),
                              const SizedBox(width: 2),
                              Text(r.toStringAsFixed(1), style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800, height: 1.1)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            name,
            maxLines: compact ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 12.2 : 13.5,
              height: 1.2,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (meta.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: kGrey, fontSize: compact ? 10.5 : 11.5),
              ),
            ),
        ],
      ),
    );

    return width == null ? card : SizedBox(width: width, child: card);
  }
}

class DiscoverPage extends StatefulWidget {
  const DiscoverPage({
    super.key,
    this.initialKind = 'movie',
    this.initialCat = '',
    this.initialSort = 'new',
    this.initialGenre = '',
    required this.onSave,
    this.isSaved,
  });

  final String initialKind;
  final String initialCat;
  final String initialSort;
  final String initialGenre;
  final void Function(Map<String, dynamic>) onSave;
  final bool Function(Map<String, dynamic>)? isSaved;

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  late String _kind = widget.initialKind;
  late String _cat = widget.initialCat;
  late String _sort = widget.initialSort;

  int _year = 0;
  String _lang = '';
  String _network = '';
  String _country = '';
  double _minRating = 0;
  static const List<String> _seriesNetworks = ['Netflix', 'HBO', 'AMC', 'Disney+', 'Apple TV+', 'Prime Video', 'Hulu', 'Paramount+', 'FOX', 'NBC', 'ABC', 'MBC', 'WATCH IT', 'Nickelodeon', 'National Geographic'];
  static const List<String> _seriesCountries = ['الولايات المتحدة', 'المملكة المتحدة', 'فرنسا', 'إسبانيا', 'ألمانيا', 'تركيا', 'كوريا الجنوبية', 'اليابان', 'مصر', 'تونس', 'الهند', 'كندا'];

  final Set<String> _genreSel = <String>{};

  String get _genre => _genreSel.isEmpty ? widget.initialGenre : _genreSel.first;

  List<String> _genres = <String>[];
  int _req = 0;
  List<int> _years = <int>[];
  List<String> _langs = <String>[];

  int _page = 1;
  int _total = 0;

  bool _busy = false;
  String? _err;

  List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _cats = <Map<String, dynamic>>[];

  final _sc = ScrollController();

  @override
  void initState() {
    super.initState();
    _sc.addListener(_onScroll);
    _load(reset: true);
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_sc.hasClients &&
        _sc.position.pixels > _sc.position.maxScrollExtent - 500 &&
        !_busy &&
        _items.length < _total) {
      _page++;
      _load();
    }
  }

  List<Map<String, dynamic>> _rows(dynamic d) =>
      (d is List ? d : const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

  Future<void> _load({bool reset = false}) async {
    if (reset) _page = 1;

    final my = ++_req;

    setState(() {
      _busy = true;
      if (reset) _err = null;
    });

    try {
      final j = await HaService.vod(
        kind: _kind,
        cat: _cat,
        page: _page,
        sort: _sort,
        year: _year,
        lang: _lang,
        minRating: _minRating,
        genre: _genre,
      );

      if (!mounted || my != _req) return;

      if (j['success'] != true) {
        throw HaException(
          (j['message'] ?? j['error'] ?? tr('تعذّر تحميل المحتوى')).toString(),
        );
      }

      var data = _rows(j['data']);

      if (_genreSel.length > 1) {
        data = data.where(_matchesGenres).toList();
      }
      if (_kind == 'series' && _network.isNotEmpty) {
        data = data.where((m) => _matchesMetadata(m, _network, const ['network', 'provider', 'platform', 'studio', 'source', 'channel', 'production_companies'])).toList();
      }
      if (_kind == 'series' && _country.isNotEmpty) {
        data = data.where((m) => _matchesMetadata(m, _country, const ['country', 'origin_country', 'production_countries'])).toList();
      }

      setState(() {
        _items = reset ? data : VodSources.dedupe([..._items, ...data]);

        final more = j['has_more'] is bool
            ? j['has_more'] as bool
            : _items.length <
            ((j['total'] as num?)?.toInt() ?? _items.length);

        _total = more ? _items.length + 1 : _items.length;

        if (reset) {
          _cats = _rows(j['categories']);

          _years = (j['years'] is List ? j['years'] as List : const [])
              .map((e) => (e as num).toInt())
              .toList();

          _langs = (j['langs'] is List ? j['langs'] as List : const [])
              .map((e) => '$e')
              .toList();

          _genres = (j['genres'] is List ? j['genres'] as List : const [])
              .map((e) => '$e')
              .toList();
        }

        _busy = false;
      });
    } on HaException catch (e) {
      if (mounted && my == _req) {
        if (!reset && _page > 1) _page--;

        setState(() {
          _busy = false;
          _err = e.message;
        });
      }
    } catch (_) {
      if (mounted && my == _req) {
        if (!reset && _page > 1) _page--;

        setState(() {
          _busy = false;
          _err = tr('حدث خطأ غير متوقع');
        });
      }
    }
  }

  bool _matchesMetadata(Map<String, dynamic> item, String value, List<String> keys) {
    for (final key in keys) {
      final raw = item[key];
      if (raw is List) {
        if (raw.any((v) => (v is Map ? '${v['name'] ?? v['iso_3166_1'] ?? ''}' : '$v').toLowerCase().contains(value.toLowerCase()))) return true;
      } else if (raw != null && '$raw'.toLowerCase().contains(value.toLowerCase())) {
        return true;
      }
    }
    return false;
  }

  bool _matchesGenres(Map<String, dynamic> m) {
    final g = '${m['genres'] ?? ''}'
        .split(',')
        .map((e) => e.trim())
        .toSet();

    return _genreSel.every(g.contains);
  }

  String _short(String c) {
    final s = c
        .replaceFirst(
      RegExp(r'^\s*(أفلام|افلام|مسلسلات)\s*[|\-]?\s*'),
      '',
    )
        .trim();

    return s.isEmpty ? c : s;
  }

  Widget _toggle() {
    Widget half(String label, String k, BorderRadius r) {
      final on = _kind == k;

      return Expanded(
        child: GestureDetector(
          onTap: () {
            if (_kind == k) return;

            _kind = k;
            _cat = '';
            _year = 0;
            _lang = '';
            _genreSel.clear();

            _load(reset: true);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 13),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? kRed : const Color(0xFF140E2B),
              borderRadius: r,
            ),
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: Row(
          children: [
            half(tr('المسلسلات'), 'series', BorderRadius.zero),
            half(tr('الأفلام'), 'movie', BorderRadius.zero),
          ],
        ),
      ),
    );
  }

  Future<T?> _pick<T>(
      String title,
      List<MapEntry<String, T>> opts,
      T current,
      ) async {
    final r = await showOptionsDialog<T>(
      context,
      title: title,
      options: opts,
      current: current,
    );

    return r?.first;
  }

  Future<void> _pickSort() async {
    final v = await _pick<String>(
      tr('الترتيب'),
      [
        MapEntry(tr('الأكثر شعبية'), 'views'),
        MapEntry(tr('الأعلى تقييمًا'), 'rating'),
        MapEntry(tr('الأحدث أولاً'), 'new'),
        MapEntry(tr('أ–ي'), 'name'),
      ],
      _sort,
    );

    if (v != null && v != _sort) {
      _sort = v;
      _load(reset: true);
    }
  }

  Future<void> _pickNetwork() async {
    final values = <String>{..._seriesNetworks};
    for (final item in _items) {
      for (final key in ['network', 'provider', 'platform', 'studio', 'source', 'channel']) {
        final v = item[key];
        if (v is String && v.trim().isNotEmpty) values.add(v.trim());
        if (v is List) values.addAll(v.map((e) => e is Map ? '${e['name'] ?? ''}' : '$e').where((e) => e.trim().isNotEmpty));
      }
    }
    final sorted = values.toList()..sort((a, b) => a.compareTo(b));
    final v = await _pick<String>(tr('الشبكة'), [MapEntry(tr('كل الشبكات'), ''), for (final e in sorted) MapEntry(e, e)], _network);
    if (v != null && v != _network) { _network = v; _load(reset: true); }
  }

  Future<void> _pickCountry() async {
    final values = <String>{..._seriesCountries};
    for (final item in _items) {
      for (final key in ['country', 'origin_country', 'production_countries']) {
        final v = item[key];
        if (v is String && v.trim().isNotEmpty) values.add(v.trim());
        if (v is List) values.addAll(v.map((e) => e is Map ? '${e['name'] ?? e['iso_3166_1'] ?? ''}' : '$e').where((e) => e.trim().isNotEmpty));
      }
    }
    final sorted = values.toList()..sort((a, b) => a.compareTo(b));
    final v = await _pick<String>(tr('البلد'), [MapEntry(tr('كل البلدان'), ''), for (final e in sorted) MapEntry(e, e)], _country);
    if (v != null && v != _country) { _country = v; _load(reset: true); }
  }

  Future<void> _pickCat() async {
    final v = await _pick<String>(
      tr('الباقة'),
      [
        MapEntry(tr('كل الباقات'), ''),
        for (final e in _cats)
          MapEntry(
            '${_short('${e['name']}')}  (${e['count']})',
            '${e['name']}',
          ),
      ],
      _cat,
    );

    if (v != null && v != _cat) {
      _cat = v;
      _load(reset: true);
    }
  }

  Future<void> _pickYear() async {
    final v = await _pick<int>(
      tr('السنة'),
      [
        MapEntry(tr('أي سنة'), 0),
        for (final y in _years) MapEntry('$y', y),
      ],
      _year,
    );

    if (v != null && v != _year) {
      _year = v;
      _load(reset: true);
    }
  }

  Future<void> _pickLang() async {
    final named = [
      for (final l in _langs)
        MapEntry(tr(kLangNames[l] ?? l.toUpperCase()), l),
    ]..sort((x, y) => x.key.compareTo(y.key));

    final r = await showSearchPickDialog<String>(
      context,
      title: tr('اللغة'),
      hint: tr('البحث عن اللغات'),
      options: [MapEntry(tr('أي لغة'), ''), ...named],
      current: _lang,
    );

    final v = r?.first;

    if (v != null && v != _lang) {
      _lang = v;
      _load(reset: true);
    }
  }

  Future<void> _pickGenre() async {
    final r = await showMultiPickDialog(
      context,
      title: tr('الأنواع'),
      options: _genres,
      selected: _genreSel,
    );

    if (r == null) return;

    if (r.length == _genreSel.length &&
        r.every(_genreSel.contains)) {
      return;
    }

    _genreSel
      ..clear()
      ..addAll(r);

    _load(reset: true);
  }

  Future<void> _pickRating() async {
    final v = await _pick<double>(
      tr('التقييم'),
      [
        MapEntry(tr('أي تقييم'), 0.0),
        MapEntry('5.0+', 5.0),
        MapEntry('6.0+', 6.0),
        MapEntry('7.0+', 7.0),
        MapEntry('8.0+', 8.0),
        MapEntry('9.0+', 9.0),
      ],
      _minRating,
    );

    if (v != null && v != _minRating) {
      _minRating = v;
      _load(reset: true);
    }
  }

  bool get _filtersOn =>
      _cat.isNotEmpty ||
          _year != 0 ||
          _lang.isNotEmpty ||
          _network.isNotEmpty ||
          _country.isNotEmpty ||
          _genreSel.isNotEmpty ||
          _minRating != 0 ||
          _sort != 'new';

  void _resetFilters() {
    if (!_filtersOn) return;

    _cat = '';
    _year = 0;
    _lang = '';
    _network = '';
    _country = '';
    _genreSel.clear();
    _minRating = 0;
    _sort = 'new';

    _load(reset: true);
  }

  static Map<String, String> get _sortNames => {
    'new': tr('الأحدث أولاً'),
    'views': tr('الأكثر شعبية'),
    'rating': tr('الأعلى تقييمًا'),
    'name': tr('أ–ي'),
  };

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 8, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tr('اكتشف'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
        ),
        _toggle(),
        SizedBox(
          height: 60,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            children: [
              GestureDetector(
                onTap: _resetFilters,
                child: Opacity(
                  opacity: _filtersOn ? 1 : .55,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: kRed.withValues(alpha: .6),
                      ),
                    ),
                    child: Text(
                      tr('إعادة الضبط'),
                      style: const TextStyle(
                        color: kRed,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              PillChip(
                label: _minRating == 0
                    ? tr('التقييم')
                    : '${_minRating.toStringAsFixed(1)}+',
                on: _minRating != 0,
                onTap: _pickRating,
              ),
              if (_kind == 'series') ...[
                const SizedBox(width: 10),
                PillChip(label: _network.isEmpty ? tr('الشبكة') : _network, on: _network.isNotEmpty, onTap: _pickNetwork),
              ],
              if (_langs.isNotEmpty) ...[
                const SizedBox(width: 10),
                PillChip(label: _lang.isEmpty ? tr('اللغة') : tr(kLangNames[_lang] ?? _lang.toUpperCase()), on: _lang.isNotEmpty, onTap: _pickLang),
              ],
              if (_kind == 'series') ...[
                const SizedBox(width: 10),
                PillChip(label: _country.isEmpty ? tr('البلد') : _country, on: _country.isNotEmpty, onTap: _pickCountry),
              ],
              if (_years.isNotEmpty) ...[
                const SizedBox(width: 10),
                PillChip(
                  label: _year == 0 ? tr('السنة') : '$_year',
                  on: _year != 0,
                  onTap: _pickYear,
                ),
              ],
              if (_genres.isNotEmpty) ...[
                const SizedBox(width: 10),
                PillChip(
                  label: _genreSel.isEmpty
                      ? tr('الأنواع')
                      : (_genreSel.length == 1
                      ? _genreSel.first
                      : trp('الأنواع ({n})', {'n': _genreSel.length})),
                  on: _genreSel.isNotEmpty,
                  onTap: _pickGenre,
                ),
              ],
              const SizedBox(width: 10),
              PillChip(
                label: _sort == 'new'
                    ? tr('الترتيب')
                    : (_sortNames[_sort] ?? tr('الترتيب')),
                on: _sort != 'new',
                onTap: _pickSort,
              ),
              if (_kind == 'movie') ...[
                const SizedBox(width: 10),
                PillChip(label: _cat.isEmpty ? tr('الباقة') : _short(_cat), on: _cat.isNotEmpty, onTap: _pickCat),
              ],
            ],
          ),
        ),
        const Divider(height: 1, color: Color(0xFF241A45)),
        if (_busy)
          const LinearProgressIndicator(
            minHeight: 2,
            color: kRed,
            backgroundColor: Colors.transparent,
          ),
        Expanded(child: _body()),
      ],
    );
  }

  Widget _body() {
    if (_err != null && _items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _err!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: kRed),
              onPressed: () => _load(reset: true),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tr('إعادة المحاولة')),
            ),
          ],
        ),
      );
    }

    if (_items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _busy
                    ? ''
                    : tr('تعذّر تحميل المحتوى الآن.\nتحقّق من اتصالك ثم أعد المحاولة.'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: kGrey, height: 1.7),
              ),
              if (!_busy) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: kRed),
                  onPressed: () => _load(reset: true),
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(tr('إعادة المحاولة')),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 900
            ? 6
            : box.maxWidth >= 600
            ? 5
            : 3;

        const pad = 16.0;
        const gap = 12.0;

        final w = (box.maxWidth - pad * 2 - gap * (cols - 1)) / cols;

        return GridView.builder(
          controller: _sc,
          padding: const EdgeInsetsDirectional.fromSTEB(
            pad,
            16,
            pad,
            24,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 14,
            crossAxisSpacing: gap,
            childAspectRatio:
            w / (w * 1.5 + vodTextExtra(context)),
          ),
          itemCount: _items.length,
          itemBuilder: (_, i) => VodPoster(
            item: _items[i],
            onLongPress: () {
              widget.onSave(_items[i]);

              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text(tr('تم تحديث قائمتي')),
                    duration: const Duration(seconds: 1),
                  ),
                );
            },
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => VodDetailPage(
                  item: _items[i],
                  related: _items,
                  onToggle: widget.onSave,
                  isSaved: widget.isSaved,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

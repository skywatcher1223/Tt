import 'ha_cached_image.dart';
import 'vod_poster.dart';
import 'sources/vod_sources.dart';
import 'poster_resolver.dart';
// home_page.dart — القنوات والتصنيفات والمباريات والإشعارات والمفضلة.
// الحزمة: flutter pub add shared_preferences
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'activation_page.dart';
import 'channel_logo.dart';
import 'discover_page.dart';
import 'fav_signal.dart';
import 'more_tab.dart';
import 'matches_page.dart';
import 'preferences_page.dart';
import 'pill_toast.dart';
import 'search_page.dart';
import 'downloads_page.dart';
import 'ha_service.dart';
import 'disk_cache.dart';
import 'player_page.dart';
import 'vod_player.dart';
import 'kids_page.dart';
import 'security_service.dart';
import 'sync_service.dart';
import 'update_prompt.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'tv_page.dart';
import 'vod_detail_page.dart';
import 'watch_progress.dart';
import 'cw_card.dart';
import 'watch_history_page.dart';
import 'section_page.dart';
import 'l10n.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.welcome = ''});
  final String welcome;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  static String get _all => tr('الكل');
  static String get _favLabel => tr('المفضلة');

  List<Map<String, dynamic>> _channels = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _matches = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _notifs = <Map<String, dynamic>>[];
  List<String> _cats = <String>[];
  Map<String, String> _catLogos = <String, String>{};
  Set<String> _favs = <String>{};
  String _cat = _all;
  int _tab = 0;
  Map<String, dynamic>? _tvStart; // قناة اختيرت من مباراة
  String _dKind = 'movie';
  String _dSort = 'new';
  Timer? _auto;
  List<Map<String, dynamic>> _vodTop = <Map<String, dynamic>>[];
  int _listKind = 0;
  List<Map<String, dynamic>> _vodFavs = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _cw = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _vodHits = <Map<String, dynamic>>[];
  Timer? _dbs;
  List<Map<String, dynamic>> _movies = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _series = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _popularSeries = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _mostViewedSeries = <Map<String, dynamic>>[];
  List<String> _order = <String>[];
  Set<String> _hidden = <String>{};
  final _pc = PageController(viewportFraction: .66);
  String _q = '';
  bool _loading = true;
  bool _unread = false;
  bool _welcomeShown = true;
  String? _error;
  int? _daysLeft;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _welcomeShown = widget.welcome.trim().isNotEmpty;
    WidgetsBinding.instance.addObserver(this);
    SyncService.merged.addListener(_onSynced);
    FavSignal.changed.addListener(_onFavSignal);
    CatalogSignal.handler = () async {
      await _load(force: true);
      return _channels.length;
    };
    _startOps();
    _initFavs();
    _load();
    _loadVod();
    _loadRows('movie');
    _loadRows('series');
    _refreshCw();
    _auto = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _tab != 0) return;
      if (_ht == 1 && _movieHeroController.hasClients) {
        final n = (_movies.isNotEmpty ? _movies : _vodTop).take(5).length;
        if (n > 1) {
          final next = (_movieHeroIndex + 1) % n;
          _movieHeroController.animateToPage(next, duration: const Duration(milliseconds: 500), curve: Curves.easeOut);
        }
        return;
      }
      if (_ht == 2 && _seriesHeroController.hasClients) {
        final n = _series.take(5).length;
        if (n > 1) {
          final next = (_seriesHeroIndex + 1) % n;
          _seriesHeroController.animateToPage(next, duration: const Duration(milliseconds: 500), curve: Curves.easeOut);
        }
        return;
      }
      if (_ht != 0 || !_pc.hasClients) return;
      final n = _heroItems().length;
      if (n < 2) return;
      _pc.animateToPage((_hi + 1) % n, duration: const Duration(milliseconds: 450), curve: Curves.easeOut);
    });
  }

  Future<void> _startOps() async {
    SyncService.sync(force: true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) maybePromptUpdate(context);
  }

  void _onSynced() {
    if (!mounted) return;
    _initFavs();
    _refreshCw();
  }

  void _onFavSignal() {
    if (mounted) _initFavs();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) SyncService.sync(force: true);
    if (state == AppLifecycleState.resumed) {
      SyncService.sync();
      HaService.appConfig();
      SecurityService.evaluate();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SyncService.merged.removeListener(_onSynced);
    FavSignal.changed.removeListener(_onFavSignal);
    CatalogSignal.handler = null;
    _search.dispose();
    _dbs?.cancel();
    _auto?.cancel();
    _pc.dispose();
    _movieHeroController.dispose();
    _seriesHeroController.dispose();
    super.dispose();
  }

  // ---------------- البيانات ----------------
  Future<void> _initFavs() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _favs = (p.getStringList('favs') ?? <String>[]).toSet();
      _order = p.getStringList('bq_order') ?? <String>[];
      _hidden = (p.getStringList('bq_hidden') ?? <String>[]).toSet();
      try {
        _vodFavs = (p.getStringList('vod_favs') ?? <String>[]).map((s) => Map<String, dynamic>.from(jsonDecode(s) as Map)).toList();
      } catch (_) {}
    });
  }

  bool _vodSaved(Map<String, dynamic> m) => _vodFavs.any((e) => '${e['id']}' == '${m['id']}');

  Future<void> _toggleVodFav(Map<String, dynamic> m) async {
    setState(() {
      if (_vodSaved(m)) {
        _vodFavs.removeWhere((e) => '${e['id']}' == '${m['id']}');
      } else {
        _vodFavs.add(<String, dynamic>{
          for (final k in const [
            'id', 'name', 'category', 'logo_url', 'year', 'rating', 'lang', 'views',
            'plot', 'backdrop_url', 'runtime', 'genres', 'tmdb_id', 'kind', 'series_id', 'stream_id', 'container_extension', '_source_refs',
          ])
            k: m[k],
        });
      }
    });
    final p = await SharedPreferences.getInstance();
    await p.setStringList('vod_favs', _vodFavs.map(jsonEncode).toList());
  }

  /// تحميل مسبق لصور الرئيسية: الهيرو أولاً ثم أول بطاقات كل صف.
  void _warmHomeImages() {
    final urls = <String>[];
    final hero = _heroItems();
    for (final m in hero) {
      VodPosterResolver.ensure(m, priority: true);
      urls.addAll(getVodPosterCandidates(m).take(1));
    }
    for (final list in [_vodTop, _movies, _series, _popularSeries, _mostViewedSeries]) {
      for (final m in list.take(10)) {
        VodPosterResolver.ensure(m);
        urls.addAll(getVodPosterCandidates(m).take(1));
      }
    }
    HaImageCache.warm(urls);
  }

  Future<void> _loadVod() async {
    List<Map<String, dynamic>> rows(Map<String, dynamic> j) =>
        (j['data'] is List ? j['data'] as List : const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    List<Map<String, dynamic>> items(dynamic d) =>
        (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final cached = await DiskCache.read('home_vod');
    if (cached is Map && mounted && _movies.isEmpty && _series.isEmpty) {
      setState(() {
        _movies = items(cached['movies']);
        _series = items(cached['series']);
        _vodTop = items(cached['top']);
        _popularSeries = items(cached['popular_series']);
        _mostViewedSeries = items(cached['most_viewed_series']);
      });
      _warmHomeImages();
    }
    try {
      final results = await Future.wait([
        HaService.vod(kind: 'movie', limit: 20),
        HaService.vod(kind: 'series', limit: 20),
        HaService.vod(kind: 'series', sort: 'rating', limit: 15),
        HaService.vod(kind: 'series', sort: 'views', limit: 15),
        HaService.vod(kind: 'movie', sort: 'views', limit: 10),
      ]);
      final a = results[0];
      final b = results[1];
      final popular = rows(results[2]);
      final mostViewed = rows(results[3]);
      final t = results[4];
      if (mounted) {
        setState(() {
          _movies = rows(a);
          _series = rows(b);
          _popularSeries = popular.isNotEmpty
              ? popular
              : ([..._series]..sort((x, y) => ((y['rating'] as num?) ?? 0).compareTo((x['rating'] as num?) ?? 0)));
          _mostViewedSeries = mostViewed
              .where((m) => ((m['views'] as num?) ?? 0) > 0)
              .toList();
          _vodTop = rows(t).where((m) => ((m['views'] as num?) ?? 0) > 0).toList();
        });
        _warmHomeImages();
        DiskCache.write('home_vod', <String, Object?>{
          'movies': DiskCache.scrub(_movies),
          'series': DiskCache.scrub(_series),
          'top': DiskCache.scrub(_vodTop),
          'popular_series': DiskCache.scrub(_popularSeries),
          'most_viewed_series': DiskCache.scrub(_mostViewedSeries),
        });
      }
    } catch (_) {}
    // «قريباً»: أفلام لم تعرض بعد؛ العناصر الموجودة أصلاً في «تعرض الآن» لا تتكرر.
    try {
      final u = rows(await HaService.vod(kind: 'movie', sort: 'upcoming', limit: 20));
      final seen = <String>{for (final m in _movies) '${m['tmdb_id'] ?? m['id'] ?? m['name']}'};
      final fresh = [for (final m in u) if (seen.add('${m['tmdb_id'] ?? m['id'] ?? m['name']}')) m];
      if (mounted) setState(() => _upcomingMovies = fresh);
    } catch (_) {}
  }

  Future<void> _saveFavs() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('favs', _favs.toList());
  }

  Future<List<Map<String, dynamic>>> _safe(Future<List<Map<String, dynamic>>> f) async {
    try {
      return await f;
    } on SessionExpired {
      rethrow;
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  Future<void> _load({bool force = false}) async {
    if (_channels.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final catsF = _safe(HaService.categories());
      final msF = _safe(HaService.matches());
      final nsF = _safe(HaService.notifications());
      final daysF = HaService.daysLeft();
      catsF.ignore();
      msF.ignore();
      nsF.ignore();
      daysF.ignore();
      final ch = await HaService.channels(force: force);
      final cats = await catsF;
      final ms = await msF;
      final ns = await nsF;
      final days = await daysF;
      final p = await SharedPreferences.getInstance();
      final seen = p.getString('notif_seen') ?? '';
      if (!mounted) return;

      String cleanCategory(dynamic value) {
        final v = '$value'.replaceAll(RegExp(r'\s+'), ' ').trim();
        return v.isEmpty || v == 'null' ? 'عامة' : v;
      }

      final order = <String>[];
      final logos = <String, String>{};
      for (final c in cats) {
        final name = cleanCategory(c['name']);
        if (name != 'عامة' || c['name'] != null) {
          if (!order.contains(name)) order.add(name);
          final logo = '${c['logo_url'] ?? ''}'.trim();
          if (logo.startsWith('https://') || logo.startsWith('http://')) {
            logos[name] = logo;
            PaintingBinding.instance.imageCache.evict(NetworkImage(logo));
          }
        }
      }
      final normalizedChannels = ch.map((c) => <String, dynamic>{
        ...c,
        'category': cleanCategory(c['category']),
      }).toList();
      final present = <String>{for (final c in normalizedChannels) cleanCategory(c['category'])};
      final list = <String>[...order, ...present.where((c) => !order.contains(c))];
      setState(() {
        _channels = normalizedChannels;
        _catLogos = logos;
        _matches = ms;
        _notifs = ns;
        _cats = list;
        _daysLeft = days;
        _loading = false;
        _error = null;
        _unread = ns.any((n) => '${n['created_at'] ?? ''}'.compareTo(seen) > 0);
        if (_cat != _all && _cat != _favLabel && !list.contains(_cat)) _cat = _all;
      });
    } on SessionExpired {
      // التنقل لصفحة الكود يتم تلقائياً من main.dart
    } on HaException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          if (_channels.isEmpty) _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          if (_channels.isEmpty) _error = tr('حدث خطأ غير متوقع');
        });
      }
    }
  }

  List<Map<String, dynamic>> get _visible {
    final q = _q.trim().toLowerCase();
    return _channels.where((c) {
      if (_cat == _all && _hidden.contains('${c['category'] ?? 'عامة'}')) return false;
      if (_cat == _favLabel) {
        if (!_favs.contains('${c['id']}')) return false;
      } else if (_cat != _all && '${c['category'] ?? 'عامة'}' != _cat) {
        return false;
      }
      if (q.isNotEmpty && !'${c['name']}'.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  // ---------------- الإجراءات ----------------
  Future<void> _play(List<Map<String, dynamic>> list, int i) {
    if (i >= 0 && i < list.length) HaService.countView(list[i]);
    final vod = i >= 0 && i < list.length && HaService.isVod(list[i]);
    return Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => vod ? VodPlayerPage(channels: list, index: i) : PlayerPage(channels: list, index: i, bouquets: _ordered(), bouquetLogos: _catLogos)))
        .then((_) => _refreshCw());
  }

  void _openSearch() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SearchPage(
        channels: _channels,
        onOpenVod: _openVod,
        onPlay: _play,
        onVodLongPress: _toggleVodFav,
        onChannelLongPress: _toggleFav,
        isFav: (c) => _favs.contains('${c['id']}'),
      ),
    ));
  }

  void _openVod(List<Map<String, dynamic>> list, int i) {
    if (i < 0 || i >= list.length) return;
    Navigator.of(context)
        .push(MaterialPageRoute<void>(
      builder: (_) => VodDetailPage(item: list[i], related: list, onToggle: _toggleVodFav, isSaved: _vodSaved),
    ))
        .then((_) => _refreshCw());
  }

  Future<void> _refreshCw() async {
    final l = await WatchProgress.list();
    if (mounted) setState(() => _cw = l);
  }

  void _onSearch(String v) {
    setState(() => _q = v);
    _dbs?.cancel();
    if (v.trim().length < 2) {
      if (_vodHits.isNotEmpty) setState(() => _vodHits = <Map<String, dynamic>>[]);
      return;
    }
    _dbs = Timer(const Duration(milliseconds: 450), () async {
      try {
        final j = await HaService.vod(q: v.trim(), limit: 30);
        final rows = (j['data'] is List ? j['data'] as List : const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        if (mounted && _q == v) setState(() => _vodHits = rows);
      } catch (_) {}
    });
  }

  Widget _searchResults() {
    final live = _visible;
    if (_vodHits.isEmpty) return _gridView(live);
    return ListView(children: [
      _rowTitle(tr('أفلام ومسلسلات'), null),
      _posterRow(_vodHits),
      if (live.isNotEmpty) ...[_rowTitle(tr('القنوات'), null), _grid(live, inline: true)],
    ]);
  }

  Widget _cwRow() {
    // بطاقات أصغر: يظهر فيلمان كاملان مع طرف البطاقة التالية.
    final w = (MediaQuery.sizeOf(context).width * .39).clamp(132.0, 220.0).toDouble();
    return SizedBox(
      height: w * 9 / 16 + 8 + cwTextExtra(context) + 4,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _cw.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) => SizedBox(width: w, child: CwCard(item: _cw[i], onTap: () => _play(_cw, i))),
      ),
    );
  }

  Future<void> _openHistory() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => WatchHistoryPage(onPlay: (l, i) async => _play(l, i))));
    _refreshCw();
  }

  void _toggleFav(Map<String, dynamic> c) {
    final id = '${c['id']}';
    HapticFeedback.mediumImpact();
    setState(() => _favs.contains(id) ? _favs.remove(id) : _favs.add(id));
    if (_favs.isEmpty && _cat == _favLabel) _cat = _all;
    _saveFavs();
    showPillToast(context, _favs.contains(id) ? tr('تم الحفظ في المفضلة') : tr('تمت الإزالة من المفضلة'), bottom: 40);
  }

  void _playMatch(Map<String, dynamic> m) {
    final name = '${m['channel_name'] ?? ''}'.trim().toLowerCase();
    var i = _channels.indexWhere((c) => '${c['name']}'.trim().toLowerCase() == name);
    if (i < 0 && name.isNotEmpty) i = _channels.indexWhere((c) => '${c['name']}'.toLowerCase().contains(name));
    if (i < 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('قناة المباراة غير متوفرة حالياً'))));
      return;
    }
    _play(_channels, i);
  }

  Future<void> _openNotifs() async {
    final p = await SharedPreferences.getInstance();
    if (_notifs.isNotEmpty) {
      final latest = _notifs.map((n) => '${n['created_at'] ?? ''}').reduce((a, b) => a.compareTo(b) > 0 ? a : b);
      await p.setString('notif_seen', latest);
    }
    if (mounted) setState(() => _unread = false);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: kCardDark,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .6,
        maxChildSize: .9,
        builder: (_, scroll) => Column(
          children: [
            const SizedBox(height: 12),
            Container(width: 42, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(tr('الإشعارات'), style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
            ),
            Expanded(
              child: _notifs.isEmpty
                  ? Center(child: Text(tr('لا توجد إشعارات'), style: const TextStyle(color: kGrey)))
                  : ListView.separated(
                controller: scroll,
                padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 24),
                itemCount: _notifs.length,
                separatorBuilder: (_, _) => const Divider(color: Colors.white12, height: 22),
                itemBuilder: (_, i) {
                  final n = _notifs[i];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${n['title'] ?? ''}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text('${n['body'] ?? ''}', style: const TextStyle(color: Color(0xFFC9C1E8), height: 1.6, fontSize: 13.5)),
                      const SizedBox(height: 4),
                      Text(_when(n['created_at']), style: const TextStyle(color: kGrey, fontSize: 11.5)),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _more() => MoreTab(
    onPreferences: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PreferencesPage())),
    onDownloads: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DownloadsPage())),
    onCheckUpdate: () => maybePromptUpdate(context, force: true),
    onLogout: () async {
      await HaService.logout();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const ActivationPage(next: HomePage())),
            (_) => false,
      );
    },
  );

  // ---------------- مساعدات التنسيق ----------------
  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _date(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

  static String _when(dynamic iso) {
    final d = DateTime.tryParse('$iso')?.toLocal();
    if (d == null) return '';
    return '${_date(d)}  ${_two(d.hour)}:${_two(d.minute)}';
  }

  // ---------------- الباقات (Bouquets) ----------------
  List<String> _ordered({bool hidden = false}) {
    final idx = {for (var i = 0; i < _cats.length; i++) _cats[i]: i};
    int pos(String c) {
      final i = _order.indexOf(c);
      return i < 0 ? 1000 + idx[c]! : i;
    }
    final l = _cats.where((c) => hidden || !_hidden.contains(c)).toList();
    l.sort((a, b) => pos(a).compareTo(pos(b)));
    return l;
  }

  int _count(String cat) => _channels.where((c) => '${c['category'] ?? 'عامة'}' == cat).length;

  Future<void> _saveBq() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('bq_order', _order);
    await p.setStringList('bq_hidden', _hidden.toList());
  }

  void _openBq(String cat) => setState(() {
    _cat = cat;
    _q = '';
    _search.clear();
    _tab = 4;
  });

  Future<void> _openBouquets() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: kCardDark,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (sheetCtx) => StatefulBuilder(builder: (ctx, setSheet) {
        final all = _ordered(hidden: true);
        return SizedBox(
          height: MediaQuery.of(ctx).size.height * .75,
          child: Column(children: [
            const SizedBox(height: 14),
            Text(tr('الباقات'), style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 4, 20, 8),
              child: Text(tr('اضغط لفتح الباقة • اسحب للترتيب • المفتاح للإظهار أو الإخفاء'),
                  textAlign: TextAlign.center, style: const TextStyle(color: kGrey, fontSize: 12)),
            ),
            Expanded(
              child: all.isEmpty
                  ? Center(child: Text(tr('لا توجد باقات'), style: const TextStyle(color: kGrey)))
                  : ReorderableListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                itemCount: all.length,
                onReorderItem: (a, b) {
                  final l = [...all];
                  l.insert(b, l.removeAt(a));
                  setState(() => _order = l);
                  setSheet(() {});
                  _saveBq();
                },
                itemBuilder: (_, i) {
                  final c = all[i];
                  final off = _hidden.contains(c);
                  return Opacity(
                    key: ValueKey(c),
                    opacity: off ? .45 : 1,
                    child: ListTile(
                      onTap: off
                          ? null
                          : () {
                        Navigator.of(sheetCtx).pop();
                        _openBq(c);
                      },
                      leading: const Icon(Icons.drag_indicator_rounded, color: kGrey),
                      title: Text(c, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                      subtitle: Text(trp('{n} قناة', {'n': _count(c)}), style: const TextStyle(color: kGrey, fontSize: 12)),
                      trailing: Switch(
                        value: !off,
                        activeThumbColor: kRed,
                        onChanged: (v) {
                          setState(() => v ? _hidden.remove(c) : _hidden.add(c));
                          setSheet(() {});
                          _saveBq();
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ]),
        );
      }),
    );
  }

  // ---------------- الواجهة ----------------
  static List<String> get _htLabels => [tr('الرئيسية'), tr('أفلام'), tr('مسلسلات'), tr('رياضة'), tr('أطفال')];
  int _ht = 0;
  int _hi = 0;
  String _dCat = '';
  String _dGenre = '';
  final PageController _movieHeroController = PageController(viewportFraction: .92);
  final PageController _seriesHeroController = PageController(viewportFraction: .92);
  int _movieHeroIndex = 0;
  List<Map<String, dynamic>> _upcomingMovies = <Map<String, dynamic>>[];
  int _seriesHeroIndex = 0;
  final Map<String, Map<String, List<Map<String, dynamic>>>> _vodRows = {};
  final Set<String> _rowsFresh = <String>{};

  Map<String, List<Map<String, dynamic>>> _parseRows(dynamic rows) {
    final by = <String, List<Map<String, dynamic>>>{};
    for (final r in (rows is List ? rows : const [])) {
      final m = Map<String, dynamic>.from(r as Map);
      by['${m['category']}'] = (m['items'] is List ? m['items'] as List : const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return by;
  }

  Future<void> _loadRows(String kind) async {
    if (_rowsFresh.contains(kind)) return;
    if (!_vodRows.containsKey(kind)) {
      final c = await DiskCache.read('rows_$kind');
      if (c is List && c.isNotEmpty && mounted && !_vodRows.containsKey(kind)) {
        setState(() => _vodRows[kind] = _parseRows(c));
      }
    }
    try {
      final j = await HaService.vodRows(kind: kind, per: 15);
      final rows = j['rows'] is List ? j['rows'] as List : const [];
      final by = _parseRows(rows);
      _rowsFresh.add(kind);
      if (mounted) setState(() => _vodRows[kind] = by);
      if (by.isNotEmpty) {
        DiskCache.write('rows_$kind', <Map<String, Object?>>[
          for (final e in by.entries) <String, Object?>{'category': e.key, 'items': DiskCache.scrub(e.value)},
        ]);
      }
    } catch (_) {
      if (mounted && !_vodRows.containsKey(kind)) setState(() => _vodRows[kind] = {});
    }
  }

  void _setHt(int i) {
    setState(() => _ht = i);
    if (i == 1) _loadRows('movie');
    if (i == 2) _loadRows('series');
  }

  void _openDiscover(String kind, String cat, {String sort = 'new', String genre = ''}) => setState(() {
    _dKind = kind;
    _dCat = cat;
    _dSort = sort;
    _dGenre = genre;
    _tab = 6;
  });

  /// يفتح صفحة قسم واحد فقط (محتوى ذلك القسم دون غيره).
  void _openSection(String title, SectionLoader loader) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SectionPage(title: title, loader: loader, onToggle: _toggleVodFav, isSaved: _vodSaved),
    ));
  }

  String _short(String c) {
    final s = c.replaceFirst(RegExp(r'^\s*(أفلام|افلام|مسلسلات)\s*[|\-]?\s*'), '').trim();
    return s.isEmpty ? c : s;
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: PopScope(
        canPop: _tab == 0 && _ht == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            setState(() {
              _tab = 0;
              _ht = 0;
            });
          }
        },
        child: Scaffold(
          backgroundColor: kBlack,
          body: NeonBackground(child: SafeArea(bottom: _tab == 5, child: _content())),
          bottomNavigationBar: _tab == 5
              ? null
              : PillNav(
            index: const {5: 1, 6: 2, 2: 3, 7: 4}[_tab] ?? 0,
            icons: const [Icons.home_rounded, Icons.live_tv_rounded, Icons.explore_rounded, Icons.bookmark_rounded, Icons.menu_rounded],
            labels: [tr('الرئيسية'), tr('التلفاز'), tr('اكتشف'), tr('قائمتي'), tr('المزيد')],
            onTap: (i) {
              if (i == 4) {
                setState(() => _tab = 7);
                return;
              }
              setState(() {
                _tvStart = null;
                _tab = const [0, 5, 6, 2][i];
                _q = '';
                _search.clear();
                _vodHits = <Map<String, dynamic>>[];
                _cat = _tab == 2 ? _favLabel : _all;
                if (_tab == 6) {
                  _dCat = '';
                  _dGenre = '';
                  _dSort = 'new';
                }
              });
            },
          ),
        ),
      ),
    );
  }

  Widget _content() {
    if (_tab == 7) return _more();
    if (_loading) return const Center(child: CircularProgressIndicator(color: kRed));
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off_rounded, color: kGrey, size: 48),
            const SizedBox(height: 12),
            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.6)),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: kRed),
              onPressed: () => _load(force: true),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(tr('إعادة المحاولة')),
            ),
          ]),
        ),
      );
    }
    switch (_tab) {
      case 1:
        return Column(children: [_searchBar(), Expanded(child: _searchResults())]);
      case 2:
        return _myList();
      case 4:
        return Column(children: [_topBar(_cat == _all ? tr('كل القنوات') : _cat), _chips(), Expanded(child: _gridView(_visible))]);
      case 5:
        return TvPage(channels: _channels, bouquets: _ordered(), bouquetLogos: _catLogos, favs: _favs, onFav: _toggleFav, initial: _tvStart, key: ObjectKey(_tvStart));
      case 6:
        return DiscoverPage(key: ValueKey('$_dKind|$_dCat|$_dSort|$_dGenre'), initialKind: _dKind, initialCat: _dCat, initialSort: _dSort, initialGenre: _dGenre, onSave: _toggleVodFav, isSaved: _vodSaved);
      default:
        return _home();
    }
  }

  /// زر البحث في أعلى الرئيسية: دائرة زجاجية أنيقة بعيدة عن تبويب «أطفال».
  Widget _homeSearchButton() {
    return Tooltip(
      message: tr('بحث'),
      child: Material(
        color: Colors.white.withValues(alpha: .08),
        shape: CircleBorder(side: BorderSide(color: Colors.white.withValues(alpha: .14))),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: _openSearch,
          child: const SizedBox(
            width: 42,
            height: 42,
            child: Icon(Icons.search_rounded, color: Colors.white, size: 23),
          ),
        ),
      ),
    );
  }

  // ---------- الرئيسية ----------
  Widget _home() {
    return Column(children: [
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
        child: Row(children: [
          const Expanded(
            child: Text('Ha tv', style: TextStyle(color: kRed, fontSize: 30, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
          ),
          _homeSearchButton(),
        ]),
      ),
      SizedBox(
        height: 46,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: _htLabels.length,
          separatorBuilder: (_, _) => const SizedBox(width: 26),
          itemBuilder: (_, i) {
            final on = i == _ht;
            return GestureDetector(
              onTap: () => _setHt(i),
              child: Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.only(top: 6),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? kRed : Colors.transparent, width: 2.5))),
                child: Text(_htLabels[i], style: TextStyle(color: on ? Colors.white : kGrey, fontSize: 16, fontWeight: on ? FontWeight.w800 : FontWeight.w600)),
              ),
            );
          },
        ),
      ),
      const Divider(height: 1, color: Color(0xFF241A45)),
      Expanded(child: _homeBody()),
    ]);
  }

  Widget _homeBody() {
    switch (_ht) {
      case 1:
        return _moviesView();
      case 2:
        return _seriesView();
      case 3:
        return MatchesTab(
          channels: _channels.where((c) => !HaService.isVod(c) && !_hidden.contains('${c['category'] ?? 'عامة'}')).toList(),
          onPlay: (c) {
            final i = _channels.indexWhere((x) => '${x['id']}' == '${c['id']}');
            if (i < 0) return;
            // قنوات المباريات فقط: تفتح في تبويب «التلفاز» دون ملء الشاشة
            HaService.countView(_channels[i]);
            setState(() {
              _tvStart = _channels[i];
              _tab = 5;
            });
          },
        );
      case 4:
        return KidsTab(onOpen: _openVod);
      default:
        return _feed();
    }
  }

  Widget _kwGrid(List<String> keys) {
    final l = _channels.where((c) {
      final cat = '${c['category'] ?? ''}'.toLowerCase();
      return !_hidden.contains('${c['category'] ?? 'عامة'}') && keys.any(cat.contains);
    }).toList();
    return _gridView(l);
  }

  Widget _moviesView() {
    // الترتيب من اليسار إلى اليمين كما طُلب.
    const genres = <(String, IconData, Color)>[
      ('Action', Icons.bolt_rounded, Color(0xFFFF5A36)),
      ('Aventure', Icons.explore_rounded, Color(0xFF2EC4B6)),
      ('Animation', Icons.animation_rounded, Color(0xFFFFB703)),
      ('Comédie', Icons.sentiment_very_satisfied_rounded, Color(0xFFFFD60A)),
      ('Crime', Icons.gavel_rounded, Color(0xFFE63946)),
      ('Documentaire', Icons.menu_book_rounded, Color(0xFF4CC9F0)),
      ('Drame', Icons.theater_comedy_rounded, Color(0xFFB388FF)),
      ('Famille', Icons.family_restroom_rounded, Color(0xFF80ED99)),
      ('Fantastique', Icons.auto_awesome_rounded, Color(0xFFD16BFF)),
      ('Horreur', Icons.dark_mode_rounded, Color(0xFFB5179E)),
      ('Romance', Icons.favorite_rounded, Color(0xFFFF5D8F)),
      ('Thriller', Icons.visibility_rounded, Color(0xFF8D99AE)),
    ];
    final latest = (_movies.isNotEmpty ? _movies : _vodTop).take(5).toList();
    final rows = _vodRows['movie'];
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      if (latest.isNotEmpty) _movieFeatured(latest),
      const SizedBox(height: 6),
      SizedBox(
        height: 54,
        child: Directionality(
          textDirection: TextDirection.ltr, // أول زر (Action) عند اليسار
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            itemCount: genres.length,
            separatorBuilder: (_, _) => const SizedBox(width: 9),
            itemBuilder: (_, i) => _genreChip(genres[i].$1, genres[i].$2, genres[i].$3),
          ),
        ),
      ),
      if (rows == null) const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator(color: kRed))),
      if (rows != null && rows.isEmpty) Padding(padding: const EdgeInsets.all(28), child: Center(child: Text(tr('لا توجد أفلام بعد'), style: const TextStyle(color: kGrey)))),
      // صفحات كاملة لصفوف الأفلام؛ لا نكتفي بفتح شاشة الاكتشاف ذات النتائج المحدودة.
      if (_movies.isNotEmpty) ...[
        _rowTitle(tr('تعرض الآن'), () => _openSection(tr('تعرض الآن'), sortedSection('movie'))),
        _posterRow(_movies),
      ],
      if (_upcomingMovies.isNotEmpty) ...[
        _rowTitle(tr('قريباً'), () => _openSection(tr('قريباً'), sortedSection('movie', sort: 'upcoming'))),
        _posterRow(_upcomingMovies),
      ],
      if (rows != null) for (final e in rows.entries) ...[
        _rowTitle(
          _short(e.key),
              () => _openSection(
            _short(e.key),
            categoriesSection('movie', [e.key], fallback: e.value),
          ),
        ),
        _posterRow(e.value),
      ],
    ]);
  }

  /// زر تصنيف أنيق: أيقونة ملوّنة داخل دائرة + تدرّج خفيف وحدّ بلون التصنيف.
  Widget _genreChip(String label, IconData icon, Color color) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () {
          const aliases = <String, List<String>>{
            'Action': ['action', 'أكشن', 'اكشن', 'حركة'],
            'Aventure': ['aventure', 'adventure', 'مغامرة', 'مغامرات'],
            'Animation': ['animation', 'أنيميشن', 'رسوم متحركة', 'أنمي', 'انمي'],
            'Comédie': ['comedie', 'comedy', 'كوميدي', 'كوميديا'],
            'Crime': ['crime', 'جريمة'],
            'Documentaire': ['documentaire', 'documentary', 'وثائقي', 'وثائقية'],
            'Drame': ['drame', 'drama', 'دراما'],
            'Famille': ['famille', 'family', 'عائلي', 'عائلية', 'عائلة'],
            'Fantastique': ['fantastique', 'fantasy', 'فانتازيا'],
            'Horreur': ['horreur', 'horror', 'رعب'],
            'Romance': ['romance', 'رومانسي', 'رومانسية'],
            'Thriller': ['thriller', 'thrilller', 'إثارة', 'اثارة', 'تشويق'],
          };
          final values = aliases[label] ?? <String>[label];
          _openSection(label, genreSection('movie', values));
        },
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(colors: [color.withValues(alpha: .26), const Color(0xFF171322)]),
            border: Border.all(color: color.withValues(alpha: .55)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 16, 0),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: .25)),
                child: Icon(icon, color: color, size: 17),
              ),
              const SizedBox(width: 8),
              Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13, letterSpacing: .2)),
            ]),
          ),
        ),
      ),
    );
  }

  /// كاروسيل (أفلام/مسلسلات): بطاقة كبيرة بتكبير/تصغير سلس، عنوان وبيانات وزر تشغيل.
  Widget _featured(List<Map<String, dynamic>> items, PageController controller, int index, ValueChanged<int> onChanged) {
    return Column(children: [
      const SizedBox(height: 12),
      SizedBox(
        height: 220,
        child: PageView.builder(
          controller: controller,
          itemCount: items.length,
          onPageChanged: onChanged,
          itemBuilder: (context, i) => AnimatedBuilder(
            animation: controller,
            builder: (_, child) {
              var page = index.toDouble();
              if (controller.hasClients && controller.position.haveDimensions) {
                page = controller.page ?? page;
              }
              final d = (page - i).abs().clamp(0.0, 1.0).toDouble();
              return Transform.scale(scale: 1 - d * .08, child: child);
            },
            child: _movieHeroCard(items, i),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < items.length; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == index ? 22 : 6,
            height: 6,
            decoration: BoxDecoration(
              gradient: i == index ? kGrad : null,
              color: i == index ? null : Colors.white30,
              borderRadius: BorderRadius.circular(5),
            ),
          ),
      ]),
    ]);
  }

  Widget _movieFeatured(List<Map<String, dynamic>> items) =>
      _featured(items, _movieHeroController, _movieHeroIndex, (i) => setState(() => _movieHeroIndex = i));

  Widget _movieHeroCard(List<Map<String, dynamic>> items, int i) {
    final m = items[i];
    final url = getVodPoster(m);
    final rating = m['rating'] is num ? (m['rating'] as num).toDouble() : 0.0;
    final genre = '${m['genres'] ?? ''}'.split(',').map((e) => e.trim()).firstWhere((e) => e.isNotEmpty, orElse: () => '');
    final meta = <String>[
      if ('${m['year'] ?? ''}'.trim().isNotEmpty && '${m['year']}' != '0') '${m['year']}',
      if (rating > 0) '★ ${rating.toStringAsFixed(1)}',
      if (genre.isNotEmpty) genre,
    ].join('  ·  ');
    return GestureDetector(
      onTap: () => _openVod(items, i),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: [BoxShadow(color: kRed.withValues(alpha: .28), blurRadius: 18, offset: const Offset(0, 6))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Stack(fit: StackFit.expand, children: [
            if (url.isNotEmpty)
              HaCachedImage(url, fallbackUrls: getVodPosterCandidates(m).skip(1).toList(), fit: BoxFit.cover, cacheWidth: 1000)
            else
              _heroFallback(m),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [.35, 1],
                  colors: [Colors.transparent, Color(0xF2000000)],
                ),
              ),
            ),
            PositionedDirectional(
              start: 16,
              end: 68,
              bottom: 16,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${m['name'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 20, height: 1.15, fontWeight: FontWeight.w900)),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ],
              ]),
            ),
            PositionedDirectional(
              end: 14,
              bottom: 16,
              child: Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(shape: BoxShape.circle, gradient: kGrad),
                child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 26),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _seriesView() {
    final featured = _series.take(5).toList();
    final rows = _vodRows['series'];
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      if (featured.isNotEmpty) _seriesFeatured(featured),
      const SizedBox(height: 12),
      _platformsRow(),
      _rowTitle(tr('يعرض اليوم'), () => _openSection(tr('يعرض اليوم'), sortedSection('series'))),
      _posterRow(_series),
      _rowTitle(tr('يُبث حالياً'), () => _openSection(tr('يُبث حالياً'), sortedSection('series', sort: 'views', onlyViewed: true))),
      _posterRow(_mostViewedSeries.isNotEmpty ? _mostViewedSeries : _popularSeries),
      if (rows == null)
        const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator(color: kRed))),
      if (rows != null && rows.isEmpty)
        Padding(padding: const EdgeInsets.all(28), child: Center(child: Text(tr('لا توجد مسلسلات بعد'), style: const TextStyle(color: kGrey)))),
      if (rows != null) for (final e in rows.entries) ...[
        _rowTitle(_short(e.key), () => _openSection(_short(e.key), categoriesSection('series', [e.key], fallback: e.value))),
        _posterRow(e.value),
      ],
      if (_popularSeries.isNotEmpty) ...[
        _rowTitle(tr('مسلسلات شائعة'), () => _openSection(tr('مسلسلات شائعة'), sortedSection('series', sort: 'rating'))),
        _posterRow(_popularSeries),
      ],
    ]);
  }

  Widget _seriesFeatured(List<Map<String, dynamic>> items) =>
      _featured(items, _seriesHeroController, _seriesHeroIndex, (i) => setState(() => _seriesHeroIndex = i));

  /// شريط المنصّات بالشعارات (صور من assets/platforms). الترتيب من اليسار: Netflix ثم Disney+…
  Widget _platformsRow() {
    // (الاسم المستخدم في البحث، ملف الشعار أو null للنص، لون العلامة)
    const platforms = <(String, String?, Color)>[
      ('NETFLIX', 'netflix', Color(0xFFE50914)),
      ('Disney+', 'disney', Color(0xFF2F6BFF)),
      ('AMC', 'amc', Color(0xFFB0B0B0)),
      ('HULU', 'hulu', Color(0xFF1CE783)),
      ('WATCH IT', null, Color(0xFFFFC83D)),
      ('prime video', 'primevideo', Color(0xFF1FB6FF)),
      ('HBO', 'hbo', Color(0xFF8B5CF6)),
      ('Apple TV', 'appletv', Color(0xFFB8BEC6)),
      ('Paramount+', 'paramount', Color(0xFF1E88E5)),
      ('FOX', 'fox', Color(0xFFFF7056)),
      ('NBC', 'nbc', Color(0xFF7C5CFF)),
      ('ABC', 'abc', Color(0xFF9AA0A6)),
      ('Nickelodeon', 'nickelodeon', Color(0xFFFF8A32)),
      ('NAT GEO', 'natgeo', Color(0xFFFFD52A)),
    ];
    return SizedBox(
      height: 80,
      child: Directionality(
        textDirection: TextDirection.ltr, // أول منصّة (Netflix) عند اليسار
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          itemCount: platforms.length,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (context, i) {
            final p = platforms[i];
            return Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => _openSeriesPlatform(p.$1),
                child: Ink(
                  width: 104,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [p.$3.withValues(alpha: .22), const Color(0xFF171322)],
                    ),
                    border: Border.all(color: p.$3.withValues(alpha: .45), width: 1.1),
                    boxShadow: [BoxShadow(color: p.$3.withValues(alpha: .16), blurRadius: 12)],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    child: p.$2 != null
                        ? Image.asset(
                      'assets/platforms/${p.$2}.png',
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, _, _) => Center(child: Text(p.$1, textAlign: TextAlign.center, style: TextStyle(color: p.$3, fontWeight: FontWeight.w900))),
                    )
                        : Center(child: Text(p.$1, textAlign: TextAlign.center, maxLines: 2, style: TextStyle(color: p.$3, fontSize: 15, height: 1.1, fontWeight: FontWeight.w900))),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// صفحة مسلسلات منصّة واحدة (Netflix، Disney+…): باقات تحمل اسمها + مسح الكتالوج بكلمات المنصّة.
  void _openSeriesPlatform(String platform) {
    const aliases = <String, List<String>>{
      'NETFLIX': ['netflix', 'نتفلكس', 'نتفليكس', 'نيتفليكس'],
      'Disney+': ['disney', 'ديزني'],
      'AMC': ['amc'],
      'HULU': ['hulu', 'هولو'],
      'WATCH IT': ['watchit', 'watch it', 'واتش ات', 'واتش إت'],
      'prime video': ['primevideo', 'prime video', 'amazon', 'برايم', 'امازون', 'أمازون'],
      'HBO': ['hbo', 'hbomax'],
      'Apple TV': ['appletv', 'apple tv', 'أبل', 'ابل'],
      'Paramount+': ['paramount', 'باراماونت'],
      'FOX': ['fox', 'فوكس'],
      'NBC': ['nbc'],
      'ABC': ['abc'],
      'Nickelodeon': ['nickelodeon', 'نيكلوديون'],
      'NAT GEO': ['natgeo', 'nat geo', 'national geographic', 'ناشيونال'],
    };
    // أرقام الشبكات في TMDB
    const networks = <String, String>{
      'NETFLIX': '213', 'Disney+': '2739', 'AMC': '174', 'HULU': '453', 'prime video': '1024',
      'HBO': '49,3186', 'Apple TV': '2552', 'Paramount+': '4330', 'FOX': '19', 'NBC': '6',
      'ABC': '2', 'Nickelodeon': '13', 'NAT GEO': '43',
    };
    final ids = networks[platform];
    if (ids != null) {
      _openSection(platform, platformSection(ids));
      return;
    }
    final words = aliases[platform] ?? <String>[platform.toLowerCase()];
    bool hit(String v) {
      final t = v.toLowerCase();
      final flat = t.replaceAll(RegExp(r'[\s+\-_]'), '');
      return words.any((w) => t.contains(w) || flat.contains(w.replaceAll(RegExp(r'[\s+\-_]'), '')));
    }

    final categoryNames = (_vodRows['series'] ?? const <String, List<Map<String, dynamic>>>{}).keys.where(hit).toList();
    final fallback = <Map<String, dynamic>>[
      for (final name in categoryNames) ...?_vodRows['series']?[name],
      ..._series.where((m) => hit('${m['category'] ?? ''} ${m['provider'] ?? ''} ${m['platform'] ?? ''} ${m['network'] ?? ''}')),
    ];
    _openSection(platform, categoriesSection('series', categoryNames, fallback: VodSources.dedupe(fallback), keywords: words, matchTitle: false));
  }

  Widget _rowsView(String kind) {
    final m = _vodRows[kind];
    if (m == null) return const Center(child: CircularProgressIndicator(color: kRed));
    if (m.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(tr('لا يوجد محتوى بعد.\nاستورد باقات «أفلام» أو «مسلسلات» من لوحة التحكم.'), textAlign: TextAlign.center, style: const TextStyle(color: kGrey, height: 1.7)),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      for (final e in m.entries) ...[
        _rowTitle(_short(e.key), () => _openDiscover(kind, e.key)),
        _posterRow(e.value),
      ],
    ]);
  }

  /// يجمع عناصر تصنيفات محددة فقط، مع منع تكرار العمل نفسه.
  List<Map<String, dynamic>> _homeCategoryItems(
      String kind,
      List<String> keywords,
      ) {
    final rows = _vodRows[kind];
    if (rows == null || rows.isEmpty) return <Map<String, dynamic>>[];

    final result = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final entry in rows.entries) {
      final category = entry.key.toLowerCase();
      if (!keywords.any((word) => category.contains(word.toLowerCase()))) continue;
      for (final item in entry.value) {
        final key = '${item['tmdb_id'] ?? item['id'] ?? item['name']}';
        if (seen.add(key)) result.add(item);
      }
    }
    return result;
  }

  Widget _homeCategoryRow(
      String title,
      String kind,
      List<String> keywords,
      ) {
    final items = _homeCategoryItems(kind, keywords);
    if (items.isEmpty) return const SizedBox.shrink();
    final names = [
      for (final k in (_vodRows[kind] ?? const <String, List<Map<String, dynamic>>>{}).keys)
        if (keywords.any((w) => k.toLowerCase().contains(w.toLowerCase()))) k,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _rowTitle(title, () => _openSection(title, categoriesSection(kind, names, fallback: items, keywords: keywords))),
        _posterRow(items),
      ],
    );
  }

  Widget _feed() {
    final heroes = _heroItems();
    final matches = _upcoming();

    return RefreshIndicator(
      color: kRed,
      backgroundColor: kCardDark,
      onRefresh: () async {
        HaService.clearVodCache();
        _vodRows.clear();
        _rowsFresh.clear();

        await Future.wait([
          _loadVod(),
          _loadRows('movie'),
          _loadRows('series'),
          _load(force: true),
        ]);

        await _refreshCw();
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (_welcomeShown)
            _banner(
              widget.welcome,
              kRed,
                  () => setState(() => _welcomeShown = false),
            ),
          if (_daysLeft != null && _daysLeft! >= 0 && _daysLeft! <= 7)
            _banner(
              _daysLeft == 0
                  ? tr('ينتهي اشتراكك اليوم، تواصل للتجديد')
                  : trp(
                'ينتهي اشتراكك بعد {d} يوم، تواصل للتجديد',
                {'d': _daysLeft},
              ),
              const Color(0xFFFF9F1C),
              null,
            ),
          if (heroes.isNotEmpty) _hero(heroes),
          if (_cw.isNotEmpty) ...[
            _rowTitle(tr('تابع المشاهدة'), _openHistory),
            _cwRow(),
          ],
          if (matches.isNotEmpty) ...[
            _rowTitle(tr('مباريات اليوم'), null),
            SizedBox(
              height: 104,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: matches.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, i) =>
                    _matchCard(matches[i].key, matches[i].value),
              ),
            ),
          ],
          if (_movies.isNotEmpty) ...[
            _rowTitle(
              tr('أفلام تعرض الآن'),
                  () => _openSection(tr('أفلام تعرض الآن'), sortedSection('movie')),
            ),
            _posterRow(_movies),
          ],
          if (_popularSeries.isNotEmpty) ...[
            _rowTitle(
              tr('مسلسلات شائعة'),
                  () => _openSection(tr('مسلسلات شائعة'), sortedSection('series', sort: 'rating')),
            ),
            _posterRow(_popularSeries),
          ],
          if (_mostViewedSeries.isNotEmpty) ...[
            _rowTitle(
              tr('المسلسلات الأكثر مشاهدة'),
                  () => _openSection(tr('المسلسلات الأكثر مشاهدة'), sortedSection('series', sort: 'views', onlyViewed: true)),
            ),
            _posterRow(_mostViewedSeries),
          ],
          _homeCategoryRow(
            tr('أفلام للأطفال والعائلات'),
            'movie',
            ['أطفال', 'اطفال', 'طفل', 'عائلة', 'عائلي', 'family', 'kids', 'children'],
          ),
          _homeCategoryRow(
            tr('مسلسلات الأنمي'),
            'series',
            ['أنمي', 'انمي', 'anime'],
          ),
          _homeCategoryRow(
            tr('الدراما الكورية'),
            'series',
            ['كوري', 'كوريا', 'korean'],
          ),
          _homeCategoryRow(
            tr('الرومانسية والدراما التركية'),
            'series',
            ['تركي', 'تركيا', 'turkish', 'رومان', 'رومانس'],
          ),
        ],
      ),
    );
  }

  /// عناصر الكاروسيل: أحدث الأفلام المضافة والأكثر مشاهدة بالتناوب (أفلام فقط، بلا تكرار).
  List<Map<String, dynamic>> _heroItems() {
    final tagged = <Map<String, dynamic>>[];
    for (var i = 0; i < 8; i++) {
      if (i < _movies.length) tagged.add({..._movies[i], '_vod': true, '_tag': tr('جديد')});
      if (i < _vodTop.length) tagged.add({..._vodTop[i], '_vod': true, '_tag': tr('الأكثر مشاهدة')});
    }
    // نفس الفيلم من مصدرين يظهر مرة واحدة؛ وما تعذّر جلب ملصقه نهائياً لا يدخل الكاروسيل.
    return VodSources.dedupe(tagged).where((m) => !VodPosterResolver.hasFailed(m)).take(8).toList();
  }

  Widget _hero(List<Map<String, dynamic>> items) {
    final cur = items[_hi.clamp(0, items.length - 1)];
    final isVod = cur['_vod'] == true;
    final saved = isVod ? _vodSaved(cur) : _favs.contains('${cur['id']}');
    final heroH = (MediaQuery.of(context).size.width * .78).clamp(270.0, 330.0).toDouble();
    return Column(children: [
      const SizedBox(height: 10),
      SizedBox(
        height: heroH,
        child: PageView.builder(
          controller: _pc,
          itemCount: items.length,
          onPageChanged: (i) => setState(() => _hi = i),
          itemBuilder: (_, i) => AnimatedBuilder(
            animation: _pc,
            builder: (_, _) {
              final page = _pc.hasClients && _pc.position.haveDimensions ? (_pc.page ?? _hi.toDouble()) : _hi.toDouble();
              final d = (page - i).clamp(-1.5, 1.5).toDouble();
              return Center(
                child: Transform.rotate(
                  angle: d * .1,
                  child: Transform.scale(
                    scale: 1 - d.abs() * .09,
                    child: GestureDetector(
                      onTap: () => items[i]['_vod'] == true ? _openVod(items, i) : _play(items, i),
                      child: AspectRatio(aspectRatio: 2 / 3, child: _heroCard(items[i])),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text('${cur['name']}', maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800, height: 1.2)),
      ),
      const SizedBox(height: 6),
      Text(
        isVod && _heroMeta(cur).isNotEmpty ? _heroMeta(cur) : (isVod ? _short('${cur['category']}') : '${cur['category'] ?? tr('قناة مباشرة')}'),
        style: const TextStyle(color: kGrey, fontSize: 15),
      ),
      const SizedBox(height: 12),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white38),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              ),
              onPressed: () => isVod ? _toggleVodFav(cur) : _toggleFav(cur),
              icon: Icon(saved ? Icons.check_rounded : Icons.add_rounded),
              label: Text(tr('قائمتي'), style: const TextStyle(fontSize: 16)),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: kRed, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6))),
              onPressed: () => _play(items, _hi.clamp(0, items.length - 1)),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(tr('تشغيل'), style: const TextStyle(fontSize: 16)),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < items.length; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == _hi ? 22 : 7,
            height: 7,
            decoration: BoxDecoration(color: i == _hi ? Colors.white : Colors.white30, borderRadius: BorderRadius.circular(4)),
          ),
      ]),
      const SizedBox(height: 4),
    ]);
  }

  String _heroMeta(Map<String, dynamic> m) {
    final base = vodMetaText(m);
    final g = '${m['genres'] ?? ''}'.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).take(2).join(tr('، '));
    return <String>[if (base.isNotEmpty) base, if (g.isNotEmpty) g].join('  •  ');
  }

  Widget _heroCard(Map<String, dynamic> m) => ValueListenableBuilder<int>(
    valueListenable: VodPosterResolver.revision,
    builder: (context, _, __) => _heroCardBody(m),
  );

  Widget _heroCardBody(Map<String, dynamic> m) {
    if (m['_vod'] == true) VodPosterResolver.ensure(m); // الملصق يُجلب من التفاصيل إن كان ناقصاً
    final url = getVodPoster(m);
    final isVod = m['_vod'] == true;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(fit: StackFit.expand, children: [
        isVod && url.isNotEmpty ? HaCachedImage(url, fallbackUrls: getVodPosterCandidates(m).skip(1).toList(), fit: BoxFit.cover, cacheWidth: 900, errorBuilder: (_, _, _) => _heroFallback(m)) : _heroFallback(m),
        if (m['_tag'] != null)
          PositionedDirectional(
            top: 10,
            start: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(color: kRed, borderRadius: BorderRadius.circular(6)),
              child: Text('${m['_tag']}', style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800)),
            ),
          ),
      ]),
    );
  }

  Widget _heroFallback(Map<String, dynamic> m) => Container(
    decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2A1A55), Color(0xFF0E0820)])),
    child: Center(child: ChannelLogo(name: '${m['name']}', url: m['logo_url'] as String?, size: 120)),
  );

  List<MapEntry<DateTime, Map<String, dynamic>>> _upcoming() {
    final now = DateTime.now();
    final items = <MapEntry<DateTime, Map<String, dynamic>>>[];
    for (final m in _matches) {
      final d = DateTime.tryParse('${m['match_time']}')?.toLocal();
      if (d != null && d.isAfter(now.subtract(const Duration(hours: 3)))) items.add(MapEntry(d, m));
    }
    items.sort((a, b) => a.key.compareTo(b.key));
    return items.take(8).toList();
  }

  Widget _matchCard(DateTime d, Map<String, dynamic> m) {
    final now = DateTime.now();
    final live = !d.isAfter(now) && now.isBefore(d.add(const Duration(hours: 2)));
    return GestureDetector(
      onTap: () => _playMatch(m),
      child: Container(
        width: 250,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: kCardDark, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Row(children: [
            if (live)
              Container(
                margin: const EdgeInsetsDirectional.only(end: 8),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: const Color(0xFFFF2D55), borderRadius: BorderRadius.circular(5)),
                child: Text(tr('مباشر'), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
              ),
            Expanded(child: Text('${m['tournament'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kGrey, fontSize: 12))),
          ]),
          const SizedBox(height: 6),
          Text('${m['match_title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('${d.day}/${d.month}  ${_two(d.hour)}:${_two(d.minute)}  •  ${m['channel_name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kGrey, fontSize: 12.5)),
        ]),
      ),
    );
  }

  Widget _rowTitle(String title, VoidCallback? onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 19, 14, 10),
        child: Row(children: [
          Container(width: 4, height: 18, margin: const EdgeInsetsDirectional.only(end: 9), decoration: BoxDecoration(gradient: kGrad, borderRadius: BorderRadius.circular(3))),
          Expanded(child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, height: 1.2, letterSpacing: .1, fontWeight: FontWeight.w800))),
          if (onTap != null)
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: .09), shape: BoxShape.circle),
              child: const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 20),
            ),
        ]),
      ),
    );
  }

  Widget _posterRow(List<Map<String, dynamic>> list) {
    const posterWidth = 106.0; // أصغر من السابق (128) ليظهر عدد أكبر من الأفلام في الشاشة
    return SizedBox(
      height: posterWidth * 1.5 + 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        itemCount: list.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) => VodPoster(
          item: list[i],
          width: posterWidth,
          compact: true,
          onTap: () => _openVod(list, i),
          onLongPress: () => _toggleVodFav(list[i]),
        ),
      ),
    );
  }

  // ---------- قائمتي ----------
  bool _isSeriesItem(Map<String, dynamic> m) {
    final k = '${m['kind'] ?? ''}';
    return k == 'series' || k == 'episode';
  }

  Widget _myList() {
    final items = <(int, String)>[(2, tr('القنوات')), (1, tr('المسلسلات')), (0, tr('الأفلام'))];
    final movies = _vodFavs.where((m) => !_isSeriesItem(m)).toList();
    final series = _vodFavs.where(_isSeriesItem).toList();
    final Widget body;
    switch (_listKind) {
      case 0:
        body = _vodGrid(movies, tr('الأفلام التي تحفظها ستظهر هنا'));
        break;
      case 1:
        body = _vodGrid(series, tr('المسلسلات التي تحفظها ستظهر هنا'));
        break;
      default:
        final ch = _visible;
        body = ch.isEmpty ? _listEmpty(tr('القنوات التي تضيفها إلى المفضلة ستظهر هنا'), tr('اضغط مطوّلاً على أي قناة لإضافتها')) : _gridView(ch);
    }
    return Column(children: [
      _topBar(tr('قائمتي'), back: false),
      Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 8),
        child: Row(
          children: [
            for (final (k, label) in items)
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => _listKind = k),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(label, style: TextStyle(color: _listKind == k ? Colors.white : Colors.white60, fontSize: 19, fontWeight: _listKind == k ? FontWeight.w800 : FontWeight.w600)),
                    const SizedBox(height: 8),
                    Container(height: 3, width: 52, color: _listKind == k ? Colors.white : Colors.transparent),
                  ]),
                ),
              ),
          ],
        ),
      ),
      Expanded(child: body),
    ]);
  }

  Widget _listEmpty(String sub, [String? hint]) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const SizedBox(height: 56),
        const Center(child: _EmptyArt()),
        const SizedBox(height: 34),
        Center(child: Text(tr('لا يوجد شيء هنا!'), style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800))),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(sub, textAlign: TextAlign.center, style: const TextStyle(color: kGrey, fontSize: 16, height: 1.6)),
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 6, 32, 0),
            child: Text(hint, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white38, fontSize: 13.5, height: 1.6)),
          ),
      ],
    );
  }

  Widget _vodGrid(List<Map<String, dynamic>> list, String emptyText) {
    if (list.isEmpty) return _listEmpty(emptyText, tr('اضغط مطوّلاً على أي بوستر لإضافته'));
    return LayoutBuilder(builder: (context, box) {
      const pad = 16.0, gap = 12.0;
      final w = (box.maxWidth - pad * 2 - gap * 2) / 3;
      return GridView.builder(
        padding: const EdgeInsetsDirectional.fromSTEB(pad, 8, pad, 24),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 14, crossAxisSpacing: gap, childAspectRatio: w / (w * 1.5 + vodTextExtra(context))),
        itemCount: list.length,
        itemBuilder: (_, i) => VodPoster(item: list[i], onTap: () => _openVod(list, i), onLongPress: () => _toggleVodFav(list[i])),
      );
    });
  }

  // ---------- مكوّنات مشتركة ----------
  Widget _topBar(String title, {bool back = true}) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(6, 10, 12, 6),
      child: Row(children: [
        if (back) IconButton(onPressed: () => setState(() => _tab = 0), icon: const Icon(Icons.arrow_back_rounded, color: Colors.white)) else const SizedBox(width: 12),
        Expanded(child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900))),
        if (back) IconButton(onPressed: _openBouquets, icon: const Icon(Icons.tune_rounded, color: Colors.white)),
      ]),
    );
  }

  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 6),
      child: TextField(
        controller: _search,
        autofocus: true,
        style: const TextStyle(color: Colors.white),
        cursorColor: kRed,
        onChanged: _onSearch,
        decoration: InputDecoration(
          hintText: tr('ابحث عن قناة أو فيلم…'),
          hintStyle: const TextStyle(color: kGrey),
          prefixIcon: const Icon(Icons.search_rounded, color: kGrey),
          filled: true,
          fillColor: const Color(0xFF140E2B),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        ),
      ),
    );
  }

  Widget _chips() {
    final labels = <String>[_all, if (_favs.isNotEmpty) _favLabel, ..._ordered()];
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: labels.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, i) => PillChip(label: labels[i], on: labels[i] == _cat, onTap: () => setState(() => _cat = labels[i])),
      ),
    );
  }

  Widget _gridView(List<Map<String, dynamic>> list) {
    return RefreshIndicator(
      color: kRed,
      backgroundColor: kCardDark,
      onRefresh: () => _load(force: true),
      child: list.isEmpty ? _empty() : _grid(list),
    );
  }

  Widget _empty() {
    final msg = _cat == _favLabel
        ? tr('لا توجد قنوات مفضلة بعد.\nاضغط مطوّلاً على أي قناة لإضافتها.')
        : _q.isNotEmpty
        ? tr('لا نتائج مطابقة للبحث')
        : tr('لا توجد قنوات هنا');
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [SizedBox(height: 160, child: Center(child: Text(msg, textAlign: TextAlign.center, style: const TextStyle(color: kGrey, height: 1.7))))],
    );
  }

  Widget _grid(List<Map<String, dynamic>> list, {bool inline = false}) {
    return LayoutBuilder(builder: (context, box) {
      final cols = box.maxWidth >= 900 ? 7 : box.maxWidth >= 600 ? 5 : 3;
      const gap = 12.0, pad = 16.0;
      final size = (box.maxWidth - pad * 2 - gap * (cols - 1)) / cols;
      return GridView.builder(
        shrinkWrap: inline,
        physics: inline ? const NeverScrollableScrollPhysics() : const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsetsDirectional.fromSTEB(pad, 10, pad, 24),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 14, crossAxisSpacing: gap, childAspectRatio: size / (size + 40)),
        itemCount: list.length,
        itemBuilder: (_, i) {
          final c = list[i];
          final fav = _favs.contains('${c['id']}');
          return InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => _play(list, i),
            onLongPress: () => _toggleFav(c),
            child: Column(children: [
              Stack(children: [
                ChannelLogo(name: '${c['name']}', url: c['logo_url'] as String?, size: size),
                if (fav) const PositionedDirectional(top: 5, end: 5, child: Icon(Icons.star_rounded, color: Color(0xFFFFC857), size: 18)),
              ]),
              const SizedBox(height: 6),
              Text('${c['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.25)),
            ]),
          );
        },
      );
    });
  }

  Widget _banner(String text, Color color, VoidCallback? onClose) {
    return Container(
      margin: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 0),
      padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 8, 10),
      decoration: BoxDecoration(color: color.withValues(alpha: .16), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: .5))),
      child: Row(children: [
        Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.5))),
        if (onClose != null) InkWell(onTap: onClose, child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.close_rounded, size: 18, color: Colors.white70))),
      ]),
    );
  }
}

/// رسم أصلي مبسّط لحاسوب قديم لشاشة «لا يوجد شيء هنا».
class _EmptyArt extends StatelessWidget {
  const _EmptyArt();

  @override
  Widget build(BuildContext context) {
    const green = kMagenta;
    return SizedBox(
      width: 130,
      height: 118,
      child: Stack(alignment: Alignment.topCenter, children: [
        Container(
          width: 92,
          height: 78,
          decoration: BoxDecoration(color: kMuted, borderRadius: BorderRadius.circular(10), boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 10, offset: Offset(0, 5))]),
          padding: const EdgeInsets.all(9),
          child: Container(
            decoration: BoxDecoration(color: kBg, borderRadius: BorderRadius.circular(6), border: Border.all(color: const Color(0xFF6F64A6), width: 2)),
            alignment: Alignment.center,
            child: const Text('>_', style: TextStyle(color: green, fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 1)),
          ),
        ),
        Positioned(
          top: 74,
          child: Container(
            width: 118,
            height: 34,
            decoration: BoxDecoration(color: const Color(0xFF8277B5), borderRadius: BorderRadius.circular(8), boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 8, offset: Offset(0, 4))]),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < 3; i++) Container(margin: const EdgeInsets.symmetric(horizontal: 5), width: 16, height: 9, decoration: BoxDecoration(color: kViolet, borderRadius: BorderRadius.circular(3))),
            ]),
          ),
        ),
      ]),
    );
  }
}

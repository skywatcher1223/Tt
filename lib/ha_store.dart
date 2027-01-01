// ha_store.dart — حالة التطبيق المشتركة بين التبويبات (قنوات، تصنيفات، مباريات، مفضلة…).
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ha_service.dart';

class HaStore extends ChangeNotifier {
  List<Map<String, dynamic>> channels = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> matches = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> notifs = <Map<String, dynamic>>[];
  List<String> categories = <String>[];
  Map<String, int> counts = <String, int>{};
  Set<String> favs = <String>{};
  List<String> recents = <String>[];
  bool loading = true;
  bool unread = false;
  bool welcomeShown = false;
  String welcome = '';
  String? error;
  int? daysLeft;
  SharedPreferences? _p;

  Future<void> init(String welcomeText) async {
    welcome = welcomeText;
    welcomeShown = welcomeText.trim().isNotEmpty;
    _p = await SharedPreferences.getInstance();
    favs = (_p!.getStringList('favs') ?? <String>[]).toSet();
    recents = List<String>.of(_p!.getStringList('recents') ?? <String>[]);
    notifyListeners();
    await load();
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

  Future<void> load({bool force = false}) async {
    if (channels.isEmpty) {
      loading = true;
      error = null;
      notifyListeners();
    }
    try {
      final ch = await HaService.channels(force: force);
      final cats = await _safe(HaService.categories());
      final ms = await _safe(HaService.matches());
      final ns = await _safe(HaService.notifications());
      final days = await HaService.daysLeft();
      final seen = _p?.getString('notif_seen') ?? '';

      final cnt = <String, int>{};
      for (final c in ch) {
        final k = '${c['category'] ?? 'عامة'}';
        cnt[k] = (cnt[k] ?? 0) + 1;
      }
      final order = <String>[];
      for (final c in cats) {
        final name = '${c['name'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (name.isNotEmpty && !order.contains(name)) order.add(name);
      }
      channels = ch;
      matches = ms;
      notifs = ns;
      counts = cnt;
      // لا نخفي الباقة لمجرد أنها فارغة مؤقتاً؛ ترتيب Supabase يبقى هو الأساس.
      categories = <String>[...order, ...cnt.keys.where((k) => !order.contains(k))];
      daysLeft = days;
      loading = false;
      error = null;
      unread = ns.any((n) => '${n['created_at'] ?? ''}'.compareTo(seen) > 0);
    } on SessionExpired {
      loading = false; // التنقل لصفحة الكود يتم من main.dart
    } on HaException catch (e) {
      loading = false;
      if (channels.isEmpty) error = e.message;
    } catch (_) {
      loading = false;
      if (channels.isEmpty) error = 'حدث خطأ غير متوقع';
    }
    notifyListeners();
  }

  // ---------------- المفضلة والمشاهدة الأخيرة ----------------
  Future<void> toggleFav(Map<String, dynamic> c) async {
    final id = '${c['id']}';
    if (!favs.remove(id)) favs.add(id);
    notifyListeners();
    await _p?.setStringList('favs', favs.toList());
  }

  Future<void> addRecent(Map<String, dynamic> c) async {
    final id = '${c['id']}';
    recents.remove(id);
    recents.insert(0, id);
    if (recents.length > 12) recents = recents.sublist(0, 12);
    notifyListeners();
    await _p?.setStringList('recents', recents);
  }

  Future<void> markNotifsSeen() async {
    if (notifs.isEmpty) return;
    final latest = notifs.map((n) => '${n['created_at'] ?? ''}').reduce((a, b) => a.compareTo(b) > 0 ? a : b);
    await _p?.setString('notif_seen', latest);
    unread = false;
    notifyListeners();
  }

  void dismissWelcome() {
    welcomeShown = false;
    notifyListeners();
  }

  // ---------------- استعلامات ----------------
  Map<String, dynamic>? byId(String id) {
    for (final c in channels) {
      if ('${c['id']}' == id) return c;
    }
    return null;
  }

  List<Map<String, dynamic>> get favChannels => channels.where((c) => favs.contains('${c['id']}')).toList();

  List<Map<String, dynamic>> get recentChannels => <Map<String, dynamic>>[
        for (final id in recents)
          if (byId(id) != null) byId(id)!,
      ];

  // ---------------- أنواع التصنيفات: مباشر / أفلام / مسلسلات ----------------
  // الباقات المنشأة من «صانع الباقات» تبدأ بـ «أفلام |» أو «مسلسلات |».
  static final RegExp _movieRe = RegExp(r'^\s*(أفلام|افلام|فيلم|movies?|films?|vod)(?=\s|\||:|-|$)', caseSensitive: false);
  static final RegExp _seriesRe = RegExp(r'^\s*(مسلسلات|مسلسل|series)(?=\s|\||:|-|$)', caseSensitive: false);
  static final RegExp _prefixRe = RegExp(r'^\s*(أفلام|افلام|فيلم|movies?|films?|vod|مسلسلات|مسلسل|series)\s*[|:\-–]\s*', caseSensitive: false);

  static String kindOf(String cat) => _movieRe.hasMatch(cat) ? 'movie' : (_seriesRe.hasMatch(cat) ? 'series' : 'live');

  /// اسم التصنيف للعرض بدون البادئة («أفلام | أكشن» ← «أكشن»).
  static String displayName(String cat) {
    final d = cat.replaceFirst(_prefixRe, '').trim();
    return d.isEmpty ? cat : d;
  }

  static bool _hasAny(String s, List<String> keys) {
    final n = s.toLowerCase();
    return keys.any((k) => n.contains(k));
  }

  List<String> catsOfKind(String k) => categories.where((c) => kindOf(c) == k).toList();
  List<String> get liveCats => catsOfKind('live');
  List<String> get movieCats => catsOfKind('movie');
  List<String> get seriesCats => catsOfKind('series');
  List<String> get kidsCats => liveCats.where((c) => _hasAny(c, ['أطفال', 'اطفال', 'طفل', 'kid', 'cartoon', 'كرتون'])).toList();
  List<String> get sportsCats => liveCats.where((c) => _hasAny(c, ['رياض', 'sport', 'bein', 'ssc', 'كرة'])).toList();

  int countOf(List<String> cats) => cats.fold<int>(0, (t, c) => t + (counts[c] ?? 0));

  /// أحدث ما أُضيف من نوع معيّن.
  List<Map<String, dynamic>> latestOf(String kind) {
    int idOf(Map<String, dynamic> c) => int.tryParse('${c['id']}') ?? 0;
    final l = channels.where((c) => kindOf('${c['category'] ?? 'عامة'}') == kind).toList();
    l.sort((a, b) => idOf(b).compareTo(idOf(a)));
    return l.take(14).toList();
  }

  /// التصنيفات مرتبة بعدد القنوات (الأكثر أولاً).
  List<String> get topCategories {
    final l = List<String>.of(categories);
    l.sort((a, b) => (counts[b] ?? 0).compareTo(counts[a] ?? 0));
    return l;
  }

  List<Map<String, dynamic>> inCategory(String cat) =>
      channels.where((c) => '${c['category'] ?? 'عامة'}' == cat).toList();

  /// المباريات الجارية والقادمة (حتى 6)، الأقرب أولاً.
  List<MapEntry<DateTime, Map<String, dynamic>>> get hero {
    final now = DateTime.now();
    final items = <MapEntry<DateTime, Map<String, dynamic>>>[];
    for (final m in matches) {
      final d = DateTime.tryParse('${m['match_time']}')?.toLocal();
      if (d != null && d.isAfter(now.subtract(const Duration(hours: 3)))) items.add(MapEntry(d, m));
    }
    items.sort((a, b) => a.key.compareTo(b.key));
    return items.take(6).toList();
  }
}

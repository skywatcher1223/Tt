import 'package:flutter/material.dart';

import 'discover_page.dart';
import 'sources/vod_sources.dart';
import 'theme.dart';
import 'vod_poster.dart';

typedef KidsItem = Map<String, dynamic>;
typedef KidsOpen = void Function(List<KidsItem> list, int i);

// الأمان أولاً: لا نعرض إلا عناوين أطفال معروفة (قد يضم تصنيف «رسوم متحركة» أعمالاً للكبار).
// لإضافة شخصية: سطر جديد (الاسم الظاهر، كلمة البحث).
const _heroes = <(String, String)>[
  ('بلوي', 'Bluey'),
  ('باو باترول', 'Paw Patrol'),
  ('بيبا بيغ', 'Peppa Pig'),
  ('ميكي ماوس', 'Mickey Mouse'),
  ('سبونج بوب', 'SpongeBob'),
  ('توم وجيري', 'Tom and Jerry'),
  ('ماشا والدب', 'Masha and the Bear'),
  ('حكاية لعبة', 'Toy Story'),
  ('فروزن', 'Frozen'),
  ('المينيونز', 'Minions'),
  ('صوفيا الأولى', 'Sofia the First'),
  ('بي جي ماسكس', 'PJ Masks'),
  ('سبايدي وأصدقاؤه', 'Spidey and His Amazing Friends'),
  ('ماي ليتل بوني', 'My Little Pony'),
  ('شارع سمسم', 'Sesame Street'),
  ('ميراكولوس', 'Miraculous'),
  ('السيارات', 'Cars'),
  ('كونغ فو باندا', 'Kung Fu Panda'),
  ('السنافر', 'The Smurfs'),
  ('غامبول', 'The Amazing World of Gumball'),
];

const _blocked = ['horror', 'رعب', 'crime', 'جريمة', 'thriller', 'إثارة', 'romance', 'رومانس', 'war', 'حرب', '18+'];

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0621-\u064A]+'), ' ').trim();

bool _safe(KidsItem m, String title) {
  final g = '${m['genres'] ?? ''} ${m['category'] ?? ''}'.toLowerCase();
  if (_blocked.any(g.contains)) return false;
  // الاسم يبدأ بعنوان العمل (مع احتمال بادئة مثل «NF - »)
  final n = ' ${_norm('${m['name'] ?? ''}'.replaceFirst(RegExp(r'^\s*\w{2,4}\s*-\s*'), ''))} ';
  if (title == 'Cars' || title == 'Frozen') return RegExp('^ ${title.toLowerCase()}( [234])?( 20\\d\\d)? \$').hasMatch(n);
  return n.startsWith(' ${_norm(title)} ');
}

class KidsTab extends StatefulWidget {
  const KidsTab({super.key, required this.onOpen});

  final KidsOpen onOpen;

  @override
  State<KidsTab> createState() => _KidsTabState();
}

class _KidsTabState extends State<KidsTab> {
  static final Map<String, List<KidsItem>> _cache = {};
  static final Map<String, List<KidsItem>> _shelves = {}; // أقسام الأطفال في المصادر
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final shelves = _loadShelves();
    // على دفعات من 4 حتى لا نُثقل المصادر، وتظهر النتائج تدريجياً
    for (var i = 0; i < _heroes.length; i += 4) {
      await Future.wait(_heroes.skip(i).take(4).map((h) async {
        if (_cache[h.$2] != null) return;
        try {
          final r = await VodSources.catalog(q: h.$2).timeout(const Duration(seconds: 15));
          final ok = r.where((m) => _safe(m, h.$2)).toList();
          if (ok.isNotEmpty) _cache[h.$2] = ok;
        } catch (_) {}
      }));
      if (!mounted) return;
      setState(() {});
    }
    await shelves;
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadShelves() async {
    final title = RegExp('أطفال|اطفال|كرتون|كارتون|kids|children|cartoon', caseSensitive: false);
    for (final kind in const ['series', 'movie']) {
      try {
        final rows = await VodSources.rows(kind: kind, per: 30).timeout(const Duration(seconds: 25));
        for (final r in rows) {
          final name = '${r['category']}';
          if (!title.hasMatch(name)) continue;
          final items = (r['items'] as List).cast<KidsItem>().where((m) {
            final g = '${m['genres'] ?? ''}'.toLowerCase();
            return !_blocked.any(g.contains);
          }).toList();
          if (items.isNotEmpty) _shelves['$name • ${kind == 'series' ? 'مسلسلات' : 'أفلام'}'] = items;
        }
        if (mounted) setState(() {});
      } catch (_) {}
    }
  }

  /// عنصر من كل شخصية بالتناوب.
  List<KidsItem> _mix(bool series) {
    final lists = [
      for (final h in _heroes) (_cache[h.$2] ?? const <KidsItem>[]).where((m) => ('${m['kind']}' == 'series') == series).toList()
    ];
    return [
      for (var i = 0; i < 4; i++)
        for (final l in lists)
          if (i < l.length) l[i],
    ];
  }

  Widget _title(String t, [IconData icon = Icons.auto_awesome_rounded, Color color = kMagenta]) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(7), decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), gradient: LinearGradient(colors: [color, kViolet])), child: Icon(icon, color: Colors.white, size: 18)),
          const SizedBox(width: 8),
          Expanded(child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900))),
        ]),
      );

  Widget _row(List<KidsItem> l, KidsOpen open) => SizedBox(
        height: 244,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: l.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) => VodPoster(item: l[i], width: 128, compact: true, onTap: () => open(l, i), onLongPress: () {}),
        ),
      );

  Widget _circle((String, String) h) {
    final l = _cache[h.$2]!;
    final url = getVodPoster(l.first);
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: kBg,
          appBar: AppBar(backgroundColor: kBg, foregroundColor: Colors.white, title: Text(h.$1)),
          body: GridView.builder(
            padding: const EdgeInsets.all(14),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: .5, crossAxisSpacing: 10, mainAxisSpacing: 10),
            itemCount: l.length,
            itemBuilder: (_, i) => VodPoster(item: l[i], onTap: () => widget.onOpen(l, i), onLongPress: () {}),
          ),
        ),
      )),
      child: SizedBox(
        width: 92,
        child: Column(children: [
          Container(
            width: 90,
            height: 90,
            padding: const EdgeInsets.all(3),
            decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [kViolet, kMagenta, kBlue])),
            child: ClipOval(
              child: url.isEmpty
                  ? const ColoredBox(color: kSurfaceHi)
                  : Image.network(url, fit: BoxFit.cover, alignment: Alignment.topCenter, errorBuilder: (_, __, ___) => const ColoredBox(color: kSurfaceHi)),
            ),
          ),
          const SizedBox(height: 6),
          Text(h.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }

  Widget _banner(List<KidsItem> l) => SizedBox(
        height: 250,
        child: PageView.builder(
          controller: PageController(viewportFraction: .9),
          itemCount: l.length,
          itemBuilder: (_, i) {
            final back = '${l[i]['backdrop_url'] ?? ''}';
            final url = back.startsWith('http') ? back : getVodPoster(l[i]);
            return GestureDetector(
              onTap: () => widget.onOpen(l, i),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 5),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(color: kSurface, borderRadius: BorderRadius.circular(22), border: Border.all(color: kViolet.withValues(alpha: .6))),
                child: Stack(fit: StackFit.expand, children: [
                  if (url.isNotEmpty) Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox()),
                  const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Colors.transparent, Color(0xE605020D)], begin: Alignment.center, end: Alignment.bottomCenter))),
                  const Positioned(
                    top: 12,
                    left: 12,
                    child: CircleAvatar(radius: 22, backgroundColor: kViolet, child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30)),
                  ),
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 12,
                    child: Text('${l[i]['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                ]),
              ),
            );
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final found = _heroes.where((h) => _cache[h.$2] != null).toList();
    final series = _mix(true);
    final movies = _mix(false);
    return RefreshIndicator(
      color: kViolet,
      onRefresh: () {
        _cache.clear();
        _shelves.clear();
        return _load();
      },
      child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.only(top: 12, bottom: 28), children: [
        if (found.isNotEmpty) ...[
          _banner([for (final h in found.take(6)) _cache[h.$2]!.first]),
          _title('أبطالك المفضّلون', Icons.favorite_rounded),
          SizedBox(
            height: 116,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: found.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, i) => _circle(found[i]),
            ),
          ),
        ],
        if (series.isNotEmpty) ...[_title('مسلسلات كرتون', Icons.live_tv_rounded, kBlue), _row(series, widget.onOpen)],
        if (movies.isNotEmpty) ...[_title('أفلام كرتون', Icons.movie_rounded, const Color(0xFFFF9F1C)), _row(movies, widget.onOpen)],
        for (final e in _shelves.entries) ...[_title(e.key, Icons.rocket_launch_rounded, const Color(0xFF2EC4B6)), _row(e.value, widget.onOpen)],
        if (_loading) const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator(color: kViolet))),
        if (!_loading && found.isEmpty)
          const Padding(padding: EdgeInsets.all(28), child: Text('تعذّر جلب محتوى الأطفال. اسحب للأسفل للمحاولة.', textAlign: TextAlign.center, style: TextStyle(color: kMuted))),
      ]),
    );
  }
}

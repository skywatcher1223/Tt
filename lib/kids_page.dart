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
];

const _blocked = ['horror', 'رعب', 'crime', 'جريمة', 'thriller', 'إثارة', 'romance', 'رومانس', 'war', 'حرب', '18+'];

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0621-\u064A]+'), ' ').trim();

bool _safe(KidsItem m, String title) {
  final g = '${m['genres'] ?? ''} ${m['category'] ?? ''}'.toLowerCase();
  if (_blocked.any(g.contains)) return false;
  // الاسم يبدأ بعنوان العمل (مع احتمال بادئة مثل «NF - »)
  final n = ' ${_norm('${m['name'] ?? ''}'.replaceFirst(RegExp(r'^\s*\w{2,4}\s*-\s*'), ''))} ';
  return n.startsWith(' ${_norm(title)} ');
}

class KidsTab extends StatefulWidget {
  const KidsTab({super.key, required this.channels, required this.onOpen, required this.onChannel});

  final List<KidsItem> channels; // قنوات الأطفال
  final KidsOpen onOpen;
  final KidsOpen onChannel;

  @override
  State<KidsTab> createState() => _KidsTabState();
}

class _KidsTabState extends State<KidsTab> {
  static final Map<String, List<KidsItem>> _cache = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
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
    if (mounted) setState(() => _loading = false);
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

  Widget _title(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
        child: Row(children: [
          Container(width: 4, height: 18, decoration: BoxDecoration(borderRadius: BorderRadius.circular(2), gradient: const LinearGradient(colors: [kViolet, kMagenta], begin: Alignment.topCenter, end: Alignment.bottomCenter))),
          const SizedBox(width: 8),
          Text(t, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
        ]),
      );

  Widget _row(List<KidsItem> l, KidsOpen open) => SizedBox(
        height: 211,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: l.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) => VodPoster(item: l[i], width: 106, compact: true, onTap: () => open(l, i), onLongPress: () {}),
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
        width: 80,
        child: Column(children: [
          Container(
            width: 76,
            height: 76,
            padding: const EdgeInsets.all(3),
            decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [kViolet, kMagenta, kBlue])),
            child: ClipOval(
              child: url.isEmpty
                  ? const ColoredBox(color: kSurfaceHi)
                  : Image.network(url, fit: BoxFit.cover, alignment: Alignment.topCenter, errorBuilder: (_, __, ___) => const ColoredBox(color: kSurfaceHi)),
            ),
          ),
          const SizedBox(height: 6),
          Text(h.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11.5)),
        ]),
      ),
    );
  }

  Widget _banner(List<KidsItem> l) => SizedBox(
        height: 210,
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
        return _load();
      },
      child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.only(top: 12, bottom: 28), children: [
        if (found.isNotEmpty) ...[
          _banner([for (final h in found.take(6)) _cache[h.$2]!.first]),
          _title('أبطالك المفضّلون'),
          SizedBox(
            height: 100,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: found.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, i) => _circle(found[i]),
            ),
          ),
        ],
        if (widget.channels.isNotEmpty) ...[
          _title('قنوات الأطفال'),
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: widget.channels.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) => ActionChip(
                backgroundColor: kSurfaceHi,
                label: Text('${widget.channels[i]['name']}', style: const TextStyle(color: Colors.white)),
                onPressed: () => widget.onChannel(widget.channels, i),
              ),
            ),
          ),
        ],
        if (series.isNotEmpty) ...[_title('مسلسلات كرتون'), _row(series, widget.onOpen)],
        if (movies.isNotEmpty) ...[_title('أفلام كرتون'), _row(movies, widget.onOpen)],
        if (_loading) const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator(color: kViolet))),
        if (!_loading && found.isEmpty)
          const Padding(padding: EdgeInsets.all(28), child: Text('تعذّر جلب محتوى الأطفال. اسحب للأسفل للمحاولة.', textAlign: TextAlign.center, style: TextStyle(color: kMuted))),
      ]),
    );
  }
}

import 'package:flutter/material.dart';

import 'discover_page.dart' show VodPoster, vodTextExtra;
import 'sources/vod_sources.dart';
import 'theme.dart';
import 'vod_poster.dart';

typedef KidsItem = Map<String, dynamic>;
typedef KidsOpen = void Function(List<KidsItem> list, int i);

// قائمة عناوين أطفال معروفة لتجنّب عرض نتائج الرسوم المتحركة غير المناسبة.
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

const _arabicKidsQueries = <String>[
  'أطفال', 'اطفال', 'كرتون', 'كارتون', 'رسوم متحركة', 'انمي اطفال',
  'animation', 'animated', 'cartoon', 'kids', 'children', 'family',
];

const _blocked = [
  'horror', 'رعب', 'crime', 'جريمة', 'thriller', 'إثارة',
  'romance', 'رومانس', 'war', 'حرب', '18+',
];

String _norm(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9\u0600-\u06FF]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool _matchesHero(KidsItem item, String title) {
  final genres = '${item['genres'] ?? ''} ${item['category'] ?? ''}'.toLowerCase();
  if (_blocked.any(genres.contains)) return false;

  var name = _norm('${item['name'] ?? ''}');
  // إزالة بادئة المصدر مثل "NF - " قبل مطابقة العنوان.
  name = name.replaceFirst(RegExp(r'^[a-z0-9]{2,4}\s+'), '').trim();
  final key = _norm(title);
  if (name.isEmpty || key.isEmpty) return false;

  // يسمح بالعنوان متبوعاً بالموسم أو السنة أو وصف قصير، دون مطابقة جزئية عشوائية.
  return name == key || name.startsWith('$key ') || name.startsWith('$key:');
}

String _itemKey(KidsItem item) {
  final kind = '${item['kind'] ?? ''}'.toLowerCase();
  final tmdb = '${item['tmdb_id'] ?? item['tmdbId'] ?? ''}'.trim();
  if (tmdb.isNotEmpty) return '$kind|tmdb|$tmdb';
  final id = '${item['id'] ?? ''}'.trim();
  if (id.isNotEmpty) return '$kind|id|$id';
  return '$kind|name|${_norm('${item['name'] ?? ''}')}|${item['year'] ?? ''}';
}

List<KidsItem> _uniqueItems(Iterable<KidsItem> input) {
  final seen = <String>{};
  return [
    for (final item in input)
      if (seen.add(_itemKey(item))) item,
  ];
}

class KidsTab extends StatefulWidget {
  const KidsTab({super.key, required this.onOpen});

  final KidsOpen onOpen;

  @override
  State<KidsTab> createState() => _KidsTabState();
}

class _KidsTabState extends State<KidsTab> {
  // كاش خاص بالصفحة الحالية حتى لا تبقى نتائج قديمة بين مرات فتح الصفحة.
  final Map<String, List<KidsItem>> _cache = {};
  final Map<String, List<KidsItem>> _shelves = {};
  bool _loading = true;
  bool _hadError = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool _isSeries(KidsItem item) {
    final kind = '${item['kind'] ?? item['type'] ?? ''}'.toLowerCase();
    return kind == 'series' || kind == 'tv' || kind == 'show' || kind == '2';
  }

  bool _isMovie(KidsItem item) {
    final kind = '${item['kind'] ?? item['type'] ?? ''}'.toLowerCase();
    return kind == 'movie' || kind == 'film' || kind == '1' || kind.isEmpty;
  }

  String _kidsMetadata(KidsItem item) {
    final values = <String>[];
    void collect(dynamic value) {
      if (value == null) return;
      if (value is String || value is num) {
        values.add('$value');
      } else if (value is Map) {
        for (final key in const ['name', 'title', 'label', 'genre', 'category', 'value']) {
          if (value.containsKey(key)) collect(value[key]);
        }
      } else if (value is Iterable) {
        for (final child in value) {
          collect(child);
        }
      }
    }

    for (final key in const [
      'genres', 'genre', 'genre_names', 'genreNames', 'genreList',
      'categories', 'category', 'tags', 'keywords', 'content_tags',
      'certification', 'rating',
    ]) {
      collect(item[key]);
    }
    return values.join(' ').toLowerCase();
  }

  bool _isKidsItem(KidsItem item) {
    final metadata = _kidsMetadata(item);
    if (_blocked.any(metadata.contains)) return false;

    // Ignore keyword-only matches: they frequently return unrelated adult titles.
    const explicitKids = [
      'kids', 'children', 'childrens', 'cartoon',
      'animation for children', 'أطفال', 'اطفال', 'كرتون',
      'كارتون', 'رسوم متحركة للأطفال', 'رسوم متحركة للاطفال',
    ];
    final hasExplicitKidsGenre = explicitKids.any(metadata.contains);
    final hasAnimation = metadata.contains('animation') ||
        metadata.contains('animated') ||
        metadata.contains('أنيميشن') ||
        metadata.contains('انيميشن');
    final hasFamily = metadata.contains('family') ||
        metadata.contains('عائلي') || metadata.contains('عائلية');

    final title = _norm('${item['name'] ?? ''}');
    final known = _heroes.any((hero) {
      final key = _norm(hero.$2);
      return title == key || title.startsWith('$key ') || title.startsWith('$key:');
    });

    return known || hasExplicitKidsGenre || (hasAnimation && hasFamily);
  }

  bool _isArabic(KidsItem item) {
    final language = '${item['lang'] ?? item['language'] ?? item['original_language'] ?? ''}'.toLowerCase();
    final audio = '${item['audio'] ?? item['audio_language'] ?? item['dub'] ?? ''}'.toLowerCase();
    final text = '${item['name'] ?? ''} ${item['plot'] ?? ''} ${item['overview'] ?? ''}';
    return language == 'ar' || language.contains('arab') || language.contains('عرب') ||
        audio.contains('ar') || audio.contains('عرب') ||
        RegExp(r'[\u0600-\u06FF]').hasMatch(text);
  }

  Future<void> _load({bool refresh = false}) async {
    if (refresh) {
      _cache.clear();
      _shelves.clear();
      _hadError = false;
      VodSources.clearCache();
    }
    if (mounted) setState(() => _loading = true);

    // MovieBox and the other enabled providers often omit genre/language
    // fields from catalog cards. Treat explicit kids-category searches as
    // category evidence, rather than filtering out all untagged series.
    for (final kind in const ['series', 'movie']) {
      final found = <KidsItem>[];
      for (var i = 0; i < _arabicKidsQueries.length; i += 3) {
        final batch = _arabicKidsQueries.skip(i).take(3).toList();
        final results = await Future.wait(batch.map((query) async {
          try {
            return await VodSources.catalog(kind: kind, q: query)
                .timeout(const Duration(seconds: 25));
          } catch (_) {
            _hadError = true;
            return <KidsItem>[];
          }
        }));
        for (var j = 0; j < results.length; j++) {
          for (final item in results[j]) {
            final itemKind = '${item['kind'] ?? ''}'.toLowerCase();
            final kindMatches = kind == 'series'
                ? (itemKind == 'series' || itemKind == 'tv' || itemKind == 'show')
                : (itemKind == 'movie' || itemKind == 'film');
            if (!kindMatches) continue;
            if (!_isKidsItem(item)) continue;
            found.add(item);
          }
        }
        if (!mounted) return;
      }

      // Known titles supplement discovery; they are not the source of truth.
      for (var i = 0; i < _heroes.length; i += 5) {
        final batch = _heroes.skip(i).take(5);
        final results = await Future.wait(batch.map((hero) async {
          try {
            return await VodSources.catalog(kind: kind, q: hero.$2)
                .timeout(const Duration(seconds: 25));
          } catch (_) {
            _hadError = true;
            return <KidsItem>[];
          }
        }));
        for (final list in results) {
          found.addAll(list.where(_isKidsItem));
        }
        if (!mounted) return;
      }

      final filtered = _uniqueItems(found);
      filtered.sort((a, b) => (_isArabic(b) ? 1 : 0).compareTo(_isArabic(a) ? 1 : 0));
      _cache[kind] = filtered;
      if (mounted) setState(() {});
    }

    await _loadShelves();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadShelves() async {
    final kidsCategory = RegExp(
      r'أطفال|اطفال|كرتون|كارتون|kids|children|cartoon',
      caseSensitive: false,
    );

    for (final kind in const ['series', 'movie']) {
      try {
        final rows = await VodSources.rows(kind: kind, per: 36)
            .timeout(const Duration(seconds: 30));

        for (final row in rows) {
          final category = '${row['title'] ?? row['category'] ?? ''}'.trim();
          if (category.isEmpty || !kidsCategory.hasMatch(category)) continue;

          final raw = row['items'];
          if (raw is! List) continue;

          final items = _uniqueItems(raw.whereType<Map>().map(
            (value) => Map<String, dynamic>.from(value),
          ).where((item) {
            final matchesKind = kind == 'series' ? _isSeries(item) : _isMovie(item);
            return matchesKind && _isKidsItem(item);
          }));

          if (items.isNotEmpty) {
            _shelves['$category • ${kind == 'series' ? 'مسلسلات' : 'أفلام'}'] = items;
          }
        }
      } catch (_) {
        _hadError = true;
      }
      if (mounted) setState(() {});
    }
  }

  List<KidsItem> _mix(bool wantSeries) {
    final key = wantSeries ? 'series' : 'movie';
    return _uniqueItems(_cache[key] ?? const <KidsItem>[]);
  }

  List<KidsItem> _heroItems(String title) => _uniqueItems([
        ...(_cache['series'] ?? const <KidsItem>[]).where((item) => _matchesHero(item, title)),
        ...(_cache['movie'] ?? const <KidsItem>[]).where((item) => _matchesHero(item, title)),
      ]);

  Widget _sectionTitle(
    String title, {
    IconData icon = Icons.auto_awesome_rounded,
    Color color = kMagenta,
  }) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: LinearGradient(colors: [color, kViolet]),
              ),
              child: Icon(icon, color: Colors.white, size: 18),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _grid(List<KidsItem> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        const columns = 3;
        const horizontalPadding = 24.0;
        const spacing = 9.0;
        final cardWidth =
            (constraints.maxWidth - horizontalPadding - spacing * (columns - 1)) /
                columns;
        // Match the actual poster + title + metadata height used by VodPoster.
        // A fixed .53 ratio was too short on narrow phones and caused
        // RenderFlex "BOTTOM OVERFLOWED" stripes under every poster row.
        final cardHeight = cardWidth * 1.5 + vodTextExtra(context);
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: spacing,
            mainAxisSpacing: 12,
            childAspectRatio: cardWidth / cardHeight,
          ),
          itemCount: items.length,
          itemBuilder: (_, index) => VodPoster(
            item: items[index],
            onTap: () => widget.onOpen(items, index),
            onLongPress: () {},
          ),
        );
      },
    );
  }

  Widget _heroCircle((String, String) hero) {
    final items = _heroItems(hero.$2);
    if (items.isEmpty) return const SizedBox.shrink();
    final poster = getVodPoster(items.first);

    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            backgroundColor: kBg,
            appBar: AppBar(
              backgroundColor: kBg,
              foregroundColor: Colors.white,
              title: Text(hero.$1),
            ),
            body: ListView(
              padding: const EdgeInsets.only(top: 8, bottom: 24),
              children: [_grid(items)],
            ),
          ),
        ),
      ),
      child: SizedBox(
        width: 92,
        child: Column(
          children: [
            Container(
              width: 88,
              height: 88,
              padding: const EdgeInsets.all(3),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [kViolet, kMagenta, kBlue]),
              ),
              child: ClipOval(
                child: poster.isEmpty
                    ? const ColoredBox(color: kSurfaceHi)
                    : Image.network(
                        poster,
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                        errorBuilder: (_, __, ___) =>
                            const ColoredBox(color: kSurfaceHi),
                      ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hero.$1,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _banner(List<KidsItem> items) => SizedBox(
        height: 230,
        child: PageView.builder(
          controller: PageController(viewportFraction: .91),
          itemCount: items.length,
          itemBuilder: (_, index) {
            final item = items[index];
            final backdrop = '${item['backdrop_url'] ?? ''}';
            final url = backdrop.startsWith('http') ? backdrop : getVodPoster(item);
            return GestureDetector(
              onTap: () => widget.onOpen(items, index),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 5),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: kSurface,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: kViolet.withValues(alpha: .6)),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (url.isNotEmpty)
                      Image.network(
                        url,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Colors.transparent, Color(0xE605020D)],
                          begin: Alignment.center,
                          end: Alignment.bottomCenter,
                        ),
                      ),
                    ),
                    const Positioned(
                      top: 12,
                      left: 12,
                      child: CircleAvatar(
                        radius: 22,
                        backgroundColor: kViolet,
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 30,
                        ),
                      ),
                    ),
                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: 12,
                      child: Text(
                        '${item['name'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final foundHeroes = _heroes.where((hero) => _heroItems(hero.$2).isNotEmpty).toList();
    final series = _mix(true);
    final movies = _mix(false);

    return RefreshIndicator(
      color: kViolet,
      onRefresh: () => _load(refresh: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 12, bottom: 30),
        children: [
          if (foundHeroes.isNotEmpty) ...[
            _banner([
              for (final hero in foundHeroes.take(6)) _heroItems(hero.$2).first,
            ]),
            _sectionTitle('أبطالك المفضّلون', icon: Icons.favorite_rounded),
            SizedBox(
              height: 114,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: foundHeroes.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (_, index) => _heroCircle(foundHeroes[index]),
              ),
            ),
          ],
          if (series.isNotEmpty) ...[
            _sectionTitle(
              'مسلسلات كرتون',
              icon: Icons.live_tv_rounded,
              color: kBlue,
            ),
            _grid(series),
          ],
          if (movies.isNotEmpty) ...[
            _sectionTitle(
              'أفلام كرتون',
              icon: Icons.movie_rounded,
              color: const Color(0xFFFF9F1C),
            ),
            _grid(movies),
          ],
          for (final shelf in _shelves.entries) ...[
            _sectionTitle(
              shelf.key,
              icon: Icons.rocket_launch_rounded,
              color: const Color(0xFF2EC4B6),
            ),
            _grid(shelf.value),
          ],
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(
                child: CircularProgressIndicator(color: kViolet),
              ),
            ),
          if (!_loading && foundHeroes.isEmpty && _shelves.isEmpty)
            Padding(
              padding: const EdgeInsets.all(28),
              child: Text(
                _hadError
                    ? 'تعذّر تحميل بعض المصادر. اسحب للأسفل للمحاولة مجدداً.'
                    : 'لا يوجد محتوى أطفال متاح حالياً.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: kMuted),
              ),
            ),
        ],
      ),
    );
  }
}

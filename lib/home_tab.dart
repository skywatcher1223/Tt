// home_tab.dart — الرئيسية: بطل المباريات + بلاطات التصنيفات + صفوف القنوات.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'channels_browse_page.dart';
import 'ha_store.dart';
import 'theme.dart';
import 'widgets.dart';

class HomeTab extends StatefulWidget {
  const HomeTab({super.key, required this.store, required this.onSearch});
  final HaStore store;
  final VoidCallback onSearch;

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _TileSpec {
  const _TileSpec(this.label, this.sub, this.icon, this.colors, this.onTap);
  final String label;
  final String sub;
  final IconData icon;
  final List<Color> colors;
  final VoidCallback onTap;
}

class _HomeTabState extends State<HomeTab> {
  final PageController _page = PageController(viewportFraction: .92);
  Timer? _timer;
  int _cur = 0;

  HaStore get s => widget.store;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      final n = math.min(s.hero.length, 6);
      if (n < 2 || !_page.hasClients) return;
      _page.animateToPage((_cur + 1) % n, duration: const Duration(milliseconds: 450), curve: Curves.easeInOut);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _page.dispose();
    super.dispose();
  }

  // ---------------- التنقل ----------------
  void _openGroup(String title, List<String>? cats) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChannelsBrowsePage(store: s, title: title, cats: cats)));
  }

  void _playMatch(Map<String, dynamic> m) {
    final name = '${m['channel_name'] ?? ''}'.trim().toLowerCase();
    var i = s.channels.indexWhere((c) => '${c['name']}'.trim().toLowerCase() == name);
    if (i < 0 && name.isNotEmpty) i = s.channels.indexWhere((c) => '${c['name']}'.toLowerCase().contains(name));
    if (i < 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('قناة المباراة غير متوفرة حالياً')));
      return;
    }
    playChannels(context, s, s.channels, i);
  }

  // ---------------- البناء ----------------
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        if (s.loading) return const Center(child: CircularProgressIndicator(color: kMagenta));
        if (s.error != null) return _errorView();
        final hero = s.hero;
        final d = s.daysLeft;
        return RefreshIndicator(
          color: kMagenta,
          backgroundColor: kPanel,
          onRefresh: () => s.load(force: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              _header(),
              if (s.welcomeShown) _banner(s.welcome, kViolet, s.dismissWelcome),
              if (d != null && d >= 0 && d <= 7)
                _banner(d == 0 ? 'ينتهي اشتراكك اليوم، تواصل للتجديد' : 'ينتهي اشتراكك بعد $d يوم، تواصل للتجديد', const Color(0xFFFF9F1C), null),
              const SizedBox(height: 6),
              _hero(hero),
              if (hero.length > 1) _dots(hero.length),
              const SizedBox(height: 16),
              _tiles(),
              _row('شوهدت مؤخراً', s.recentChannels, null),
              _row('أحدث القنوات', s.latestOf('live'), () => _openGroup('قنوات مباشرة', s.liveCats)),
              _row('أحدث الأفلام', s.latestOf('movie'), () => _openGroup('أفلام', s.movieCats)),
              _row('أحدث المسلسلات', s.latestOf('series'), () => _openGroup('مسلسلات', s.seriesCats)),
              _row('المفضلة', s.favChannels, null),
            ],
          ),
        );
      },
    );
  }

  Widget _errorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, color: kMuted, size: 48),
            const SizedBox(height: 12),
            Text(s.error ?? '', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.6)),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: () => s.load(force: true), icon: const Icon(Icons.refresh_rounded), label: const Text('إعادة المحاولة')),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      child: Row(
        children: [
          IconButton(
            onPressed: () => showNotifications(context, s),
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.notifications_none_rounded, color: Colors.white, size: 26),
                if (s.unread)
                  Positioned(
                    top: -1,
                    right: 1,
                    child: Container(width: 9, height: 9, decoration: const BoxDecoration(color: Color(0xFFFF2D55), shape: BoxShape.circle)),
                  ),
              ],
            ),
          ),
          const Expanded(
            child: Center(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: 'Ha ', style: TextStyle(color: Colors.white)),
                  TextSpan(text: 'tv', style: TextStyle(color: Color(0xFFB36BFF))),
                ]),
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic),
              ),
            ),
          ),
          IconButton(onPressed: widget.onSearch, icon: const Icon(Icons.search_rounded, color: Colors.white, size: 26)),
        ],
      ),
    );
  }

  Widget _banner(String text, Color color, VoidCallback? onClose) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .16),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: .5)),
      ),
      child: Row(
        children: [
          Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.5))),
          if (onClose != null)
            InkWell(onTap: onClose, child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.close_rounded, size: 18, color: Colors.white70))),
        ],
      ),
    );
  }

  // ---------------- البطل (المباريات) ----------------
  Widget _hero(List<MapEntry<DateTime, Map<String, dynamic>>> list) {
    return SizedBox(
      height: 196,
      child: PageView.builder(
        controller: _page,
        itemCount: list.isEmpty ? 1 : list.length,
        onPageChanged: (i) => setState(() => _cur = i),
        itemBuilder: (_, i) => list.isEmpty ? _promo() : _slide(list[i], i),
      ),
    );
  }

  Widget _dots(int n) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < n; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: i == _cur ? 20 : 6,
              height: 6,
              decoration: BoxDecoration(
                gradient: i == _cur ? kGrad : null,
                color: i == _cur ? null : Colors.white24,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
        ],
      ),
    );
  }

  BoxDecoration _heroDecoration(List<Color> c) => BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [c[0].withValues(alpha: .95), c[1].withValues(alpha: .70), const Color(0xFF0A0618)],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: .10)),
        boxShadow: [BoxShadow(color: c[0].withValues(alpha: .35), blurRadius: 26, spreadRadius: -8, offset: const Offset(0, 12))],
      );

  Widget _playButton() => Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(
          gradient: kGrad,
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: kMagenta.withValues(alpha: .5), blurRadius: 18, spreadRadius: -2)],
        ),
        child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34),
      );

  Widget _slide(MapEntry<DateTime, Map<String, dynamic>> e, int i) {
    final d = e.key, m = e.value, now = DateTime.now();
    final live = !d.isAfter(now) && now.isBefore(d.add(const Duration(hours: 2)));
    final today = d.year == now.year && d.month == now.month && d.day == now.day;
    String two(int n) => n.toString().padLeft(2, '0');
    final when = today ? 'اليوم ${two(d.hour)}:${two(d.minute)}' : '${d.day}/${d.month}  ${two(d.hour)}:${two(d.minute)}';
    return GestureDetector(
      onTap: () => _playMatch(m),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        clipBehavior: Clip.antiAlias,
        decoration: _heroDecoration(kTileColors[i % kTileColors.length]),
        child: Stack(
          children: [
            Positioned(left: -24, bottom: -30, child: Icon(Icons.sports_soccer_rounded, size: 170, color: Colors.white.withValues(alpha: .10))),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: live ? const Color(0xFFFF2D55) : Colors.black.withValues(alpha: .35), borderRadius: BorderRadius.circular(20)),
                        child: Text(live ? '● مباشر الآن' : when, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800)),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('${m['tournament'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    '${m['match_title'] ?? ''}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900, height: 1.25),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(Icons.live_tv_rounded, color: Colors.white70, size: 15),
                      const SizedBox(width: 6),
                      Expanded(child: Text('${m['channel_name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12.5))),
                    ],
                  ),
                ],
              ),
            ),
            Positioned(left: 16, top: 16, child: _playButton()),
          ],
        ),
      ),
    );
  }

  Widget _promo() {
    return GestureDetector(
      onTap: () => _openGroup('كل القنوات', null),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        clipBehavior: Clip.antiAlias,
        decoration: _heroDecoration(kTileColors[0]),
        child: Stack(
          children: [
            Positioned(left: -20, bottom: -26, child: Icon(Icons.live_tv_rounded, size: 170, color: Colors.white.withValues(alpha: .10))),
            const Padding(
              padding: EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('مرحباً بك في Ha tv', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w900)),
                  SizedBox(height: 8),
                  Text('شاهد قنواتك المفضلة مباشرة\nفي أي وقت ومن أي مكان', style: TextStyle(color: Colors.white70, fontSize: 14, height: 1.6)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- بلاطات التصنيفات ----------------
  Widget _tiles() {
    final specs = <_TileSpec>[];
    void add(String label, String unit, IconData icon, List<String> cats, int color, {bool always = false}) {
      final n = s.countOf(cats);
      if (n == 0 && !always) return; // لا نعرض بلاطة فارغة
      specs.add(_TileSpec(label, '$n $unit', icon, kTileColors[color], () => _openGroup(label, cats)));
    }

    add('قنوات مباشرة', 'قناة', Icons.live_tv_rounded, s.liveCats, 3, always: true);
    add('أفلام', 'فيلم', Icons.movie_creation_rounded, s.movieCats, 0);
    add('مسلسلات', 'قناة', Icons.theaters_rounded, s.seriesCats, 4);
    add('أطفال', 'قناة', Icons.child_care_rounded, s.kidsCats, 2);
    add('الرياضة', 'قناة', Icons.sports_soccer_rounded, s.sportsCats, 1);
    specs.add(_TileSpec('المزيد', '${s.categories.length} تصنيف', Icons.apps_rounded, kTileColors[5], () => _openGroup('كل التصنيفات', null)));
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.02,
      children: [for (final t in specs) _tile(t)],
    );
  }

  Widget _tile(_TileSpec t) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: t.onTap,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: t.colors),
          boxShadow: [BoxShadow(color: t.colors[0].withValues(alpha: .35), blurRadius: 16, spreadRadius: -6, offset: const Offset(0, 8))],
        ),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(t.icon, color: Colors.white, size: 34),
              const SizedBox(height: 6),
              Text(t.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(t.sub, style: const TextStyle(color: Colors.white70, fontSize: 10.5)),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------- صفوف القنوات ----------------
  Widget _row(String title, List<Map<String, dynamic>> list, VoidCallback? onMore) {
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        SectionHeader(title: title, onMore: onMore),
        SizedBox(
          height: 112,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, i) => ChannelThumb(channel: list[i], onTap: () => playChannels(context, s, list, i)),
          ),
        ),
      ],
    );
  }
}

// widgets.dart — عناصر مشتركة: شبكة القنوات، رؤوس الأقسام، الإشعارات…
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'channel_logo.dart';
import 'ha_store.dart';
import 'player_page.dart';
import 'theme.dart';
import 'l10n.dart';

void playChannels(BuildContext context, HaStore store, List<Map<String, dynamic>> list, int i) {
  store.addRecent(list[i]);
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PlayerPage(channels: list, index: i)));
}

const kTileColors = <List<Color>>[
  [Color(0xFF7B2CFF), Color(0xFFB03DFF)],
  [Color(0xFFFF6B3D), Color(0xFFFF3D6E)],
  [Color(0xFF1FBF9B), Color(0xFF2F8BFF)],
  [Color(0xFF3B5BFF), Color(0xFF8A3BFF)],
  [Color(0xFFFF3DD0), Color(0xFF8A3BFF)],
  [Color(0xFF29B6F6), Color(0xFF3B5BFF)],
];

/// أيقونة مناسبة لاسم التصنيف.
IconData categoryIcon(String name) {
  final n = name.toLowerCase();
  bool has(List<String> keys) => keys.any((k) => n.contains(k));
  if (has(['رياض', 'sport', 'bein', 'ssc', 'كرة'])) return Icons.sports_soccer_rounded;
  if (has(['اخبار', 'أخبار', 'إخبار', 'news'])) return Icons.newspaper_rounded;
  if (has(['اطفال', 'أطفال', 'kid', 'cartoon', 'كرتون'])) return Icons.child_care_rounded;
  if (has(['فيلم', 'افلام', 'أفلام', 'movie', 'cinema', 'سينما'])) return Icons.movie_creation_rounded;
  if (has(['مسلسل', 'series', 'درام'])) return Icons.theaters_rounded;
  if (has(['موسيق', 'music', 'اغان', 'أغان'])) return Icons.music_note_rounded;
  if (has(['دين', 'قرآن', 'quran', 'islam', 'اسلام', 'إسلام'])) return Icons.mosque_rounded;
  if (has(['وثائق', 'document', 'discovery'])) return Icons.public_rounded;
  if (has(['ترفيه', 'entertain', 'منوع'])) return Icons.celebration_rounded;
  return Icons.live_tv_rounded;
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.onMore});
  final String title;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 20, 10, 10),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 18,
            decoration: BoxDecoration(
              gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [kViolet, kMagenta]),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800))),
          if (onMore != null)
            TextButton(
              onPressed: onMore,
              child:  Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tr('عرض الكل'), style: TextStyle(color: Color(0xFFB36BFF), fontSize: 13)),
                  Icon(Icons.chevron_left_rounded, color: Color(0xFFB36BFF), size: 20),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// شعار قناة مع اسمها (للصفوف الأفقية).
class ChannelThumb extends StatelessWidget {
  const ChannelThumb({super.key, required this.channel, required this.onTap, this.size = 78});
  final Map<String, dynamic> channel;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: SizedBox(
        width: size + 6,
        child: Column(
          children: [
            ChannelLogo(name: '${channel['name']}', url: channel['logo_url'] as String?, size: size),
            const SizedBox(height: 6),
            Text(
              '${channel['name']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFE6E0FA), fontSize: 11.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// شبكة القنوات: ضغطة للتشغيل، ضغط مطوّل للمفضلة.
class ChannelGridView extends StatelessWidget {
  const ChannelGridView({
    super.key,
    required this.store,
    required this.list,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 24),
    this.physics,
  });
  final HaStore store;
  final List<Map<String, dynamic>> list;
  final EdgeInsets padding;
  final ScrollPhysics? physics;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final cols = box.maxWidth >= 900 ? 7 : box.maxWidth >= 600 ? 5 : 3;
      const gap = 12.0;
      final size = (box.maxWidth - padding.horizontal - gap * (cols - 1)) / cols;
      return GridView.builder(
        physics: physics,
        padding: padding,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 14,
          crossAxisSpacing: gap,
          childAspectRatio: size / (size + 40),
        ),
        itemCount: list.length,
        itemBuilder: (_, i) {
          final c = list[i];
          final fav = store.favs.contains('${c['id']}');
          return InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => playChannels(context, store, list, i),
            onLongPress: () {
              HapticFeedback.mediumImpact();
              store.toggleFav(c);
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(
                  duration: const Duration(seconds: 1),
                  content: Text(store.favs.contains('${c['id']}') ? 'أُضيفت إلى المفضلة' : 'أُزيلت من المفضلة'),
                ));
            },
            child: Column(
              children: [
                Stack(
                  children: [
                    ChannelLogo(name: '${c['name']}', url: c['logo_url'] as String?, size: size),
                    if (fav)
                      const Positioned(top: 5, right: 5, child: Icon(Icons.star_rounded, color: Color(0xFFFFC857), size: 18)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${c['name']}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFFE6E0FA), fontSize: 11.5, height: 1.25),
                ),
              ],
            ),
          );
        },
      );
    });
  }
}

String formatWhen(dynamic iso) {
  final d = DateTime.tryParse('$iso')?.toLocal();
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}  ${two(d.hour)}:${two(d.minute)}';
}

Future<void> showNotifications(BuildContext context, HaStore store) async {
  await store.markNotifsSeen();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: kPanel,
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
            padding: EdgeInsets.all(14),
            child: Text(tr('الإشعارات'), style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          Expanded(
            child: store.notifs.isEmpty
                ?  Center(child: Text(tr('لا توجد إشعارات'), style: TextStyle(color: kMuted)))
                : ListView.separated(
                    controller: scroll,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: store.notifs.length,
                    separatorBuilder: (_, __) => const Divider(color: Colors.white12, height: 22),
                    itemBuilder: (_, i) {
                      final n = store.notifs[i];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${n['title'] ?? ''}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          Text('${n['body'] ?? ''}', style: const TextStyle(color: Color(0xFFC9C1E8), height: 1.6, fontSize: 13.5)),
                          const SizedBox(height: 4),
                          Text(formatWhen(n['created_at']), style: const TextStyle(color: kMuted, fontSize: 11.5)),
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

// cw_card.dart — بطاقة «تابع المشاهدة» المشتركة (الصف الرئيسي + صفحة سجل المشاهدة).
import 'package:flutter/material.dart';

import 'ha_cached_image.dart';
import 'vod_poster.dart';
import 'watch_progress.dart';

/// أحمر شريط التقدّم وإطار التحديد.
const Color kCwRed = Color(0xFFE50914);

/// عنوان البطاقة: «اسم المسلسل S1E3» للحلقات، وإلا الاسم كما هو.
String cwTitle(Map<String, dynamic> m) {
  final series = '${m['series_name'] ?? ''}'.trim();
  final s = m['season'], e = m['episode_num'];
  if (m['kind'] == 'episode' && series.isNotEmpty && s != null && e != null) return '$series S${s}E$e';
  return '${m['name'] ?? ''}';
}

/// ارتفاع النص تحت الصورة (يراعي تكبير الخط).
double cwTextExtra(BuildContext context) => MediaQuery.textScalerOf(context).scale(20) + 10;

class CwCard extends StatelessWidget {
  const CwCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
  });

  final Map<String, dynamic> item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selecting; // وضع التحديد
  final bool selected;

  Widget _box() => const ColoredBox(color: Color(0xFF1B1038), child: Center(child: Icon(Icons.movie_creation_outlined, color: Colors.white24, size: 34)));

  Widget _image() {
    // 1) لقطة آخر مشهد توقفت عنده
    final thumb = WatchProgress.thumbFor(item['id']);
    if (thumb != null) {
      return Image.file(thumb, fit: BoxFit.cover, cacheWidth: 480, gaplessPlayback: true, errorBuilder: (_, _, _) => _box());
    }
    // 2) وإلا صورة الخلفية ثم الملصق
    final urls = <String>[
      normalizeImageUrl(item['backdrop_url']),
      ...getVodPosterCandidates(item),
    ].where((u) => u.isNotEmpty).toSet().toList();
    if (urls.isEmpty) return _box();
    return HaCachedImage(urls.first, fallbackUrls: urls.skip(1).toList(), fit: BoxFit.cover, cacheWidth: 480, errorBuilder: (_, _, _) => _box());
  }

  @override
  Widget build(BuildContext context) {
    final pos = (item['_pos'] as num?)?.toDouble() ?? 0;
    final dur = (item['_dur'] as num?)?.toDouble() ?? 1;
    final frac = (pos / (dur <= 0 ? 1 : dur)).clamp(0.0, 1.0).toDouble();
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: selected ? Border.all(color: kCwRed, width: 2.5) : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(fit: StackFit.expand, children: [
                _image(),
                if (selecting)
                  PositionedDirectional(
                    top: 8,
                    end: 8,
                    child: Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: selected ? kCwRed : Colors.white70, size: 24),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Directionality(
                    textDirection: TextDirection.ltr, // يمتلئ من اليسار دائماً
                    child: LinearProgressIndicator(value: frac, minHeight: 4, color: kCwRed, backgroundColor: Colors.black45),
                  ),
                ),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(cwTitle(item), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

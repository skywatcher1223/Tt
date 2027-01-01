import 'ha_cached_image.dart';
import 'package:flutter/material.dart';

/// شعار القناة: يعرض الصورة من `logo_url`، وإن لم توجد أو فشل تحميلها
/// يعرض بلاطة ملوّنة بالحروف الأولى (بلا أي صورة مكسورة).
///
///   ChannelLogo(name: ch['name'], url: ch['logo_url'], size: 86)
class ChannelLogo extends StatelessWidget {
  const ChannelLogo({super.key, required this.name, this.url, this.size = 86, this.live = false});

  final String name;
  final String? url;
  final double size;

  /// نقطة حمراء صغيرة للبث الحي.
  final bool live;

  static const _palette = [
    [Color(0xFF6A2BFF), Color(0xFFB03DFF)],
    [Color(0xFFFF3DD0), Color(0xFF8A3BFF)],
    [Color(0xFF3B5BFF), Color(0xFF8A3BFF)],
    [Color(0xFFFF6B3D), Color(0xFFFF3DD0)],
    [Color(0xFF1FBF9B), Color(0xFF3B5BFF)],
  ];

  String get _initials {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    if (words.length == 1) return words[0].characters.first.toUpperCase();
    return (words[0].characters.first + words[1].characters.first).toUpperCase();
  }

  Widget _fallback() {
    final pal = _palette[name.codeUnits.fold<int>(0, (a, b) => a + b) % _palette.length];
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: pal),
      ),
      alignment: Alignment.center,
      child: Text(
        _initials,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * .30,
          fontWeight: FontWeight.w900,
          fontStyle: FontStyle.italic,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = url?.trim();
    final valid = u != null && RegExp(r'^https?://', caseSensitive: false).hasMatch(u);

    Widget content;
    if (!valid) {
      content = _fallback();
    } else {
      content = Container(
        color: Colors.white.withValues(alpha: .07),
        padding: EdgeInsets.all(size * .12),
        child: HaCachedImage(
          u,
          fit: BoxFit.contain,
          cacheWidth: (size * 3).round(),
          filterQuality: FilterQuality.medium,
          // أثناء التحميل: بلاطة الحروف بدل فراغ
          loadingBuilder: (_, child, progress) => progress == null ? child : _fallback(),
          errorBuilder: (_, __, ___) => _fallback(),
        ),
      );
    }

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(size * .23),
                border: Border.all(color: Colors.white.withValues(alpha: .12)),
              ),
              clipBehavior: Clip.antiAlias,
              child: content,
            ),
          ),
          if (live)
            Positioned(
              top: size * .09,
              left: size * .09,
              child: Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: Color(0xFFFF2D55),
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: Color(0xFFFF2D55), blurRadius: 8)],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

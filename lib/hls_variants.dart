// hls_variants.dart — جودات البث (HLS): نقرأ القائمة الرئيسية .m3u8 ونعرض ما فيها من دقّات (1080p/720p…).
// يعمل فقط مع روابط HLS ذات الجودات المتعددة؛ ملفات mp4/mkv/ts المباشرة لها جودة واحدة فلا يظهر الزر.
import 'package:http/http.dart' as http;

class HlsVariant {
  const HlsVariant({required this.label, required this.height, required this.bandwidth, required this.url});
  final String label; // مثل 1080p
  final int height;
  final int bandwidth;
  final String url; // رابط هذه الجودة وحدها
}

class HlsVariants {
  HlsVariants._();

  /// قائمة الجودات من الأعلى للأدنى، أو فارغة إن لم يكن الرابط قائمة HLS رئيسية.
  static Future<List<HlsVariant>> fetch(String url) async {
    try {
      final u = Uri.parse(url);
      if (!u.path.toLowerCase().contains('.m3u8')) return const <HlsVariant>[];
      final res = await http.get(u).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const <HlsVariant>[];
      return parse(res.body, u);
    } catch (_) {
      return const <HlsVariant>[];
    }
  }

  static List<HlsVariant> parse(String body, Uri base) {
    const tag = '#EXT-X-STREAM-INF:';
    final lines = body.split(RegExp(r'\r?\n'));
    final best = <String, HlsVariant>{}; // نحتفظ بأعلى معدل بيانات لكل تسمية
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i].trim();
      if (!l.startsWith(tag)) continue;
      final attrs = l.substring(tag.length);
      final bw = int.tryParse(RegExp(r'(?:^|,)BANDWIDTH=(\d+)').firstMatch(attrs)?.group(1) ?? '') ?? 0;
      final h = int.tryParse(RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(attrs)?.group(1) ?? '') ?? 0;
      String? uri;
      for (var j = i + 1; j < lines.length; j++) {
        final n = lines[j].trim();
        if (n.isEmpty || n.startsWith('#')) continue;
        uri = n;
        break;
      }
      if (uri == null) continue;
      final label = h > 0 ? '${h}p' : '${(bw / 1000).round()} kbps';
      final v = HlsVariant(label: label, height: h, bandwidth: bw, url: base.resolve(uri).toString());
      final old = best[label];
      if (old == null || v.bandwidth > old.bandwidth) best[label] = v;
    }
    final out = best.values.toList()
      ..sort((a, b) => b.height != a.height ? b.height.compareTo(a.height) : b.bandwidth.compareTo(a.bandwidth));
    return out;
  }
}

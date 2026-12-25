// Akwam adapter. Search/detail/episode/stream requests are proxied through HA TV backend.
import '../ha_service.dart';
import 'src_net.dart';

class AkwamSource {
  static const String prefix = 'ak:';
  static bool owns(String id) => id.startsWith(prefix);

  static String _url(String id) {
    final raw = id.startsWith(prefix) ? id.substring(prefix.length) : id;
    final u = Uri.tryParse(raw);
    if (u == null || u.scheme != 'https' || u.host.isEmpty || u.userInfo.isNotEmpty) {
      throw const FormatException('Invalid Akwam URL');
    }
    return raw;
  }

  static Map<String, dynamic> _map(Map raw) {
    final url = '${raw['url'] ?? raw['id'] ?? ''}';
    final title = txt(raw, ['title', 'name']);
    final poster = txt(raw, ['posterUrl', 'logo_url', 'poster']);
    return mkItem(
      id: '$prefix$url', name: title, kind: '${raw['kind'] ?? 'movie'}' == 'series' ? 'series' : 'movie',
      logo: poster, backdrop: poster, plot: txt(raw, ['overview', 'plot']),
    );
  }

  // Akwam has no confirmed public catalogue endpoint in the supplied extractor;
  // it is included in cross-source search only, not invented as a home catalogue.
  static Future<List<Map<String, dynamic>>> catalog({required bool series, String q = '', int page = 1}) async {
    if (q.trim().isEmpty) return const [];
    final result = await HaService.akwamSearch(q.trim(), limit: 30);
    final raw = result['items'];
    if (result['success'] != true || raw is! List) return const [];
    return [for (final item in raw) if (item is Map && ('${item['kind'] ?? 'movie'}' == 'series') == series) _map(Map<String, dynamic>.from(item))];
  }

  static Future<Map<String, dynamic>> detail(String id) async {
    final result = await HaService.akwamDetail(_url(id));
    final raw = result['item'];
    if (result['success'] != true || raw is! Map) return const {};
    final out = <String, dynamic>{};
    final plot = txt(raw, ['overview', 'plot']);
    if (plot.isNotEmpty) out['plot'] = plot;
    final poster = txt(raw, ['posterUrl', 'logo_url']);
    if (poster.isNotEmpty) out['logo_url'] = poster;
    return out;
  }

  static Future<List<Map<String, String>>> streams(String id) async {
    final result = await HaService.akwamStreams(_url(id));
    final raw = result['streams'];
    if (result['success'] != true || raw is! List) return const [];
    return [for (final x in raw) if (x is Map && txt(x, ['url']).startsWith('https://'))
      <String, String>{'url': txt(x, ['url']), 'quality': txt(x, ['quality'])}];
  }

  static Future<List<Map<String, dynamic>>> seasons(String id) async {
    final result = await HaService.akwamEpisodes(_url(id));
    final seasons = result['seasons'];
    if (result['success'] != true || seasons is! List) return const [];
    return [for (final s in seasons) if (s is Map) <String, dynamic>{
      'season': s['season'] ?? 1,
      'episodes': [for (final e in (s['episodes'] is List ? s['episodes'] as List : const []))
        if (e is Map) mkItem(id: '$prefix${e['url'] ?? e['id']}', name: txt(e, ['title', 'name']), kind: 'episode', logo: '', backdrop: '')],
    }];
  }
}

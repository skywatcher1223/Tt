// lib/sources/vodu_source.dart — المصدر (ب): صفحات HTML (تتطلب حزمة html).
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as hp;

import 'src_net.dart';

class _Cached {
  final int until;
  final Document doc;
  _Cached(this.until, this.doc);
}

class VoduSource {
  static const String prefix = 'vodu:';
  static String get _host => SourceConfig.host('b') ?? 'movie.vodu.me';
  static String get host => _host;
  static final Map<String, _Cached> _cache = <String, _Cached>{};
  static bool owns(String id) => id.startsWith(prefix);

  static String _parent(String id) {
    if (!RegExp(r'^vodu:[1-9]\d*(?::[1-9]\d*)?$').hasMatch(id)) throw const FormatException('bad id');
    return id.split(':')[1];
  }

  static String _abs(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    final u = Uri.https(_host, '/').resolve(raw.trim());
    return u.scheme == 'https' ? u.toString() : '';
  }

  static Element? _ancestor(Element e, bool Function(Element) test) {
    Element? p = e.parent;
    while (p != null) {
      if (test(p)) return p;
      p = p.parent;
    }
    return null;
  }

  static Future<Document> _page(Map<String, String> q, {bool fresh = false}) async {
    final uri = Uri.https(_host, '/index.php', q);
    final key = uri.toString();
    final now = DateTime.now().millisecondsSinceEpoch;
    final c = _cache[key];
    if (!fresh && c != null && c.until > now) return c.doc;
    final doc = hp.parse(await SrcNet.get(uri));
    if (_cache.length >= 64) _cache.remove(_cache.keys.first);
    _cache[key] = _Cached(now + 300000, doc);
    return doc;
  }

  static Future<Document> _title(String id, {bool fresh = false}) =>
      _page({'do': 'view', 'type': 'post', 'id': _parent(id)}, fresh: fresh);

  static Future<List<Map<String, dynamic>>> catalog({required bool series, String q = '', int page = 1}) async {
    final p = <String, String>{'do': 'list', 'type': series ? '1' : '0', 'page': '$page'};
    if (q.trim().isNotEmpty) p['title'] = q.trim();
    final html = await SrcNet.get(Uri.https(_host, '/index.php', p));
    // تحليل HTML الثقيل في isolate بدل خيط الواجهة.
    return compute(_parseCatalog, <String, Object>{'html': html, 'series': series});
  }

  static Element? _playAnchor(Document doc, String id) {
    final parts = id.split(':');
    if (parts.length == 3) {
      for (final a in doc.querySelectorAll('.episodeitem a.play')) {
        if (a.attributes['data-id'] == parts[2]) return a;
      }
      return null;
    }
    for (final a in doc.querySelectorAll('.postcontent a.play')) {
      if (_ancestor(a, (e) => e.classes.contains('episodeitem')) == null) return a;
    }
    return null;
  }

  static List<Map<String, String>> _streams(Element a) {
    const map = <String, String>{'data-url': '720p', 'data-url1080': '1080p', 'data-url4k': '2160p', 'data-url360': '360p'};
    final seen = <String>{};
    final out = <Map<String, String>>[];
    map.forEach((attr, quality) {
      final u = _abs(a.attributes[attr]);
      if (u.isNotEmpty && seen.add(u)) out.add({'url': u, 'quality': quality});
    });
    return out;
  }

  /// حقول تُدمج في العنصر: وصف، سنة، تقييم، مقطع دعائي...
  static Future<Map<String, dynamic>> detail(String id) async {
    final doc = await _title(id);
    final content = doc.querySelector('.postcontent');
    if (content == null || content.querySelector('h1') == null) throw const FormatException('no content');
    final meta = <String, String>{};
    String synopsis = '';
    for (final h in content.querySelectorAll('h3')) {
      final span = h.querySelector('span');
      if (span == null) continue;
      final label = span.text.trim().replaceAll(RegExp(r':+$'), '');
      meta[label] = h.text.replaceFirst(span.text, '').trim();
      if (label.toLowerCase() == 'synopsis') {
        var n = h.nextElementSibling;
        while (n != null && n.localName != 'h4') {
          n = n.nextElementSibling;
        }
        synopsis = n?.text.trim() ?? '';
      }
    }
    final poster = _abs(content.querySelector('img[src]')?.attributes['src']);
    final out = <String, dynamic>{};
    if (synopsis.isNotEmpty) out['plot'] = synopsis;
    final y = int.tryParse(RegExp(r'\d{4}').firstMatch(meta['Year'] ?? '')?.group(0) ?? '');
    if (y != null) out['year'] = y;
    final r = double.tryParse((meta['IMdB Rating'] ?? '').replaceAll(',', '.'));
    if (r != null && r > 0 && r <= 10) out['rating'] = r;
    if (poster.isNotEmpty) {
      out['logo_url'] = poster;
      out['backdrop_url'] = poster;
    }
    final tr = _abs(content.querySelector('iframe[src]')?.attributes['src']);
    if (tr.isNotEmpty) out['trailer'] = tr;
    return out;
  }

  /// مواسم وحلقات مسلسل؛ روابط التشغيل تأتي من نفس الصفحة فتُملأ مباشرة.
  static Future<List<Map<String, dynamic>>> seasons(String id, {bool fresh = false}) async {
    final parent = _parent(id);
    final doc = await _title(id, fresh: fresh);
    final labels = <String, String>{};
    for (final a in doc.querySelectorAll('.customtabs .nav-tabs a[href]')) {
      labels[(a.attributes['href'] ?? '').replaceFirst('#', '')] = a.text;
    }
    final poster = _abs(doc.querySelector('.postcontent img[src]')?.attributes['src']);
    final by = <int, List<Map<String, dynamic>>>{};
    final seen = <String>{};
    for (final a in doc.querySelectorAll('.episodeitem a.play')) {
      final epId = a.attributes['data-id'] ?? '';
      if (!RegExp(r'^[1-9]\d*$').hasMatch(epId) || !seen.add(epId)) continue;
      final title = a.attributes['data-title'] ?? '';
      final nums = RegExp(r'S(\d+)E(\d+)', caseSensitive: false).firstMatch(title);
      final tab = _ancestor(a, (e) => (e.id).startsWith('tab-'))?.id ?? '';
      final label = RegExp(r'Season\s*(\d+)', caseSensitive: false).firstMatch(labels[tab] ?? '');
      final season = int.tryParse(label?.group(1) ?? '') ?? int.tryParse(nums?.group(1) ?? '') ?? 1;
      final ep = mkItem(
        id: 'vodu:$parent:$epId',
        name: title.isEmpty ? 'الحلقة $epId' : title,
        kind: 'episode',
        logo: poster,
        season: season,
        episode: int.tryParse(nums?.group(2) ?? '') ?? 0,
        seriesId: 'vodu:$parent',
      );
      final url = pickBestUrl(_streams(a));
      if (url != null) {
        ep['primary_url'] = url;
        ep['active_url'] = url;
      }
      (by[season] ??= []).add(ep);
    }
    final out = <Map<String, dynamic>>[];
    for (final n in (by.keys.toList()..sort())) {
      by[n]!.sort((a, b) => (a['episode_num'] as int).compareTo(b['episode_num'] as int));
      out.add({'season': n, 'episodes': by[n]});
    }
    return out;
  }

  static Future<List<Map<String, String>>> streams(String id) async {
    final doc = await _title(id);
    final a = _playAnchor(doc, id);
    return a == null ? const [] : _streams(a);
  }
}

Element? _ancestorOf(Element e, bool Function(Element) test) {
  Element? p = e.parent;
  while (p != null) {
    if (test(p)) return p;
    p = p.parent;
  }
  return null;
}

/// يعمل داخل isolate: يحوّل صفحة قائمة HTML إلى عناصر.
List<Map<String, dynamic>> _parseCatalog(Map<String, Object> args) {
  final series = args['series'] == true;
  final doc = hp.parse(args['html'] as String);
  final out = <String, Map<String, dynamic>>{};
  for (final a in doc.querySelectorAll('.mytitle a[href]')) {
    final m = RegExp(r'[?&]id=(\d+)').firstMatch(a.attributes['href'] ?? '');
    if (m == null) continue;
    final id = '${VoduSource.prefix}${m.group(1)}';
    if (out.containsKey(id)) continue;
    final card = _ancestorOf(a, (e) => e.classes.contains('myitem')) ?? a.parent;
    final raw = card?.querySelector('img[src]')?.attributes['src'];
    var poster = '';
    if (raw != null && raw.trim().isNotEmpty) {
      final u = Uri.https(VoduSource.host, '/').resolve(raw.trim());
      if (u.scheme == 'https') poster = u.toString();
    }
    final name = a.text.trim();
    if (name.isEmpty) continue;
    out[id] = mkItem(id: id, name: name, kind: series ? 'series' : 'movie', logo: poster);
  }
  return out.values.toList();
}

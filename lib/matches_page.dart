// matches_page.dart — قسم الرياضة: مباريات اليوم، والضغط على قناة ناقلة يشغّلها من قنوات التطبيق.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'channel_logo.dart';
import 'theme.dart';

/// الرابط الأساسي لشعارات الفرق.
const kLogoBase = 'https://imgs.ysscores.com/teams/64/';

/// يجلب مباريات اليوم بتوقيت الهاتف. المصدر يقسّم الأيام بتوقيت الرياض،
/// لذلك نطلب اليوم والغد (والأمس بعد منتصف الليل) ثم تُصفّى في القائمة.
Future<List<FootMatch>> fetchMatches() async {
  final now = DateTime.now();
  final days = await Future.wait([
    for (final offset in [if (now.hour < 3) -1, 0, 1])
      _fetchDay(DateTime(now.year, now.month, now.day + offset)),
  ]);
  return days.expand((d) => d).toList();
}

Future<List<FootMatch>> _fetchDay(DateTime d) async {
  String two(int n) => n.toString().padLeft(2, '0');
  final date = '${d.year}-${two(d.month)}-${two(d.day)}';
  final r = await http
      .get(Uri.parse(
      'https://api-ar.ysscores.com/api/matches/matches_date_get/$date/%5B%5D/%5B%5D/%5B%5D/D/180'))
      .timeout(const Duration(seconds: 10));
  if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
  final data = jsonDecode(utf8.decode(r.bodyBytes))['data'] as List;
  return data.map((e) => FootMatch.fromJson(e as Map<String, dynamic>)).toList();
}

String? _channelName(Object? c) {
  if (c is String) return c.trim().isEmpty ? null : c.trim();
  if (c is! Map) return null;
  for (final k in const ['title', 'channel_name', 'name', 'channel']) {
    final n = _channelName(c[k]);
    if (n != null) return n;
  }
  return null;
}

// ---------------- ربط اسم القناة الناقلة بقنوات التطبيق ----------------
final _prefix = RegExp(r'^\s*[\[(]?\s*(arb?|mena|fr|en|uk|us|es|pt|it|de|tr)\s*[\])]?\s*[|:\-]\s*', caseSensitive: false);

const _aliases = <String, String>{
  'بي ان': 'bein', 'بين': 'bein', 'سبورتس': 'sport', 'سبورت': 'sport',
  'الرياضيه': 'sport', 'ثمانيه': 'thmanyah', 'اس اس سي': 'ssc', 'الكاس': 'alkass',
  'ابو ظبي': 'abudhabi', 'ابوظبي': 'abudhabi', 'abu dhabi': 'abudhabi',
  'دبي': 'dubai', 'ماكس': 'max', 'اكسترا': 'xtra', 'بريميوم': 'premium', 'اتش دي': '',
};

const _noise = <String>{'hd', 'fhd', 'uhd', 'sd', '4k', '8k', 'hevc', 'h265', 'raw', 'ar', 'arabic', 'قناه'};

/// مفتاح مقارنة: «AR| beIN SPORTS 1 FHD» و«بي ان سبورت 1» يعطيان المفتاح نفسه.
/// المطابقة تامة، فلا تختلط القناة 1 بالقناة 10.
String channelKey(String name) {
  var s = name.replaceFirst(_prefix, '').toLowerCase();
  const digits = '٠١٢٣٤٥٦٧٨٩';
  for (var i = 0; i < 10; i++) {
    s = s.replaceAll(digits[i], '$i');
  }
  s = s.replaceAll(RegExp('[أإآ]'), 'ا').replaceAll('ة', 'ه').replaceAll('+', ' plus ');
  s = ' ${s.replaceAll(RegExp(r'[^a-z0-9\u0621-\u064A]+'), ' ').trim()} ';
  _aliases.forEach((from, to) => s = s.replaceAll(' $from ', ' $to '));
  return s
      .split(' ')
      .where((w) => w.isNotEmpty && !_noise.contains(w))
      .map((w) => w == 'sports' ? 'sport' : w)
      .join()
      .replaceAll('beinsport', 'bein');
}

/// كل نسخ القناة المتوفرة (جودات/سيرفرات)، العربية أولاً.
List<Map<String, dynamic>> findChannels(String broadcaster, List<Map<String, dynamic>> all) {
  final key = channelKey(broadcaster);
  if (key.isEmpty) return const [];
  int rank(Map<String, dynamic> c) {
    final p = _prefix.firstMatch('${c['name']}')?.group(1)?.toLowerCase();
    return p == null || p.startsWith('ar') || p == 'mena' ? 0 : 1;
  }
  final found = all.where((c) => channelKey('${c['name']}') == key).toList();
  return [...found.where((c) => rank(c) == 0), ...found.where((c) => rank(c) == 1)];
}

typedef PlayChannel = void Function(Map<String, dynamic> channel);

/// تبويب المباريات: تحميل، خطأ، ثم القائمة.
class MatchesTab extends StatefulWidget {
  const MatchesTab({super.key, required this.channels, required this.onPlay});
  final List<Map<String, dynamic>> channels;
  final PlayChannel onPlay;

  @override
  State<MatchesTab> createState() => _MatchesTabState();
}

class _MatchesTabState extends State<MatchesTab> {
  List<FootMatch>? _matches;
  String? _userCountry;
  bool _failed = false;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _load();
    _refresh = Timer.periodic(const Duration(minutes: 1), (_) => _load()); // تحديث النتائج
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final country = userCountry();
      final m = await fetchMatches();
      _userCountry = await country;
      if (mounted) setState(() { _matches = m; _failed = false; });
    } catch (_) {
      if (mounted && _matches == null) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_matches != null) {
      return MatchesPage(country: _userCountry, matches: _matches!, onRefresh: _load, channels: widget.channels, onPlay: widget.onPlay);
    }
    if (!_failed) return const Center(child: CircularProgressIndicator());
    return Center(
      child: TextButton(
        onPressed: () {
          setState(() => _failed = false);
          _load();
        },
        child: const Text('تعذّر تحميل المباريات. اضغط لإعادة المحاولة'),
      ),
    );
  }
}

enum MatchStatus { live, upcoming, finished }

class FootMatch {
  final String league, home, away;
  final String? homeLogo, awayLogo, score;
  final DateTime kickoff;
  final MatchStatus status;
  final List<String> channels; // أسماء القنوات الناقلة، للعرض فقط

  const FootMatch({
    required this.league,
    required this.home,
    required this.away,
    required this.kickoff,
    required this.status,
    this.homeLogo,
    this.awayLogo,
    this.score,
    this.channels = const [],
  });

  factory FootMatch.fromJson(Map<String, dynamic> j) {
    final kickoff = DateTime.fromMillisecondsSinceEpoch(
        (j['match_timestamp'] as int) * 1000,
        isUtc: true);
    // status = 0 لم تبدأ. غير ذلك: نقدّر الحالة من الوقت المنقضي.
    // بعد 150 دقيقة من الانطلاق نعدّها منتهية (تتّسع للأشواط الإضافية غالباً).
    final status = DateTime.now().difference(kickoff).inMinutes >= 150
        ? MatchStatus.finished
        : j['status'] == 0
        ? MatchStatus.upcoming
        : MatchStatus.live;
    String? logo(Object? file) =>
        (kLogoBase.isEmpty || file == null) ? null : '$kLogoBase$file';
    return FootMatch(
      league: '${j['championship']?['title'] ?? ''}',
      home: '${j['home_team']?['title'] ?? ''}',
      away: '${j['away_team']?['title'] ?? ''}',
      homeLogo: logo(j['home_team']?['image']),
      awayLogo: logo(j['away_team']?['image']),
      kickoff: kickoff,
      status: status,
      score: status == MatchStatus.upcoming
          ? null
          : '${j['home_scores']} - ${j['away_scores']}',
      channels: [
        for (final c in (j['channel_commm'] as List? ?? const []))
          if (_channelName(c) case final String n) n,
      ].toSet().toList(),
    );
  }
}

const _ended = Color(0xFF6E6699);

/// الوقت بتوقيت هاتف المستخدم.
String _time(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.hour)}:${two(l.minute)}';
}

(String, Color) _badge(MatchStatus s) => switch (s) {
  MatchStatus.live => ('مباشر', kLive),
  MatchStatus.upcoming => ('لم تبدأ', kMuted),
  MatchStatus.finished => ('انتهت', _ended),
};

// كلمات تدل على منتخب كل بلد ودوريه وأبرز أنديته (الهمزة محذوفة: أ = ا).
const _countryWords = <String, List<String>>{
  'TN': ['تونس', 'الترجي', 'النادي الافريقي', 'النجم الساحلي', 'الصفاقسي', 'المنستيري', 'البنزرتي', 'بن قردان'],
  'MA': ['المغرب', 'الوداد', 'الرجاء', 'الجيش الملكي', 'نهضة بركان'],
  'DZ': ['الجزائر', 'شباب بلوزداد', 'وفاق سطيف', 'شبيبة القبائل'],
  'EG': ['مصر', 'الزمالك', 'بيراميدز', 'الاهلي المصري'],
  'LY': ['ليبي'],
  'SA': ['السعودي', 'الهلال', 'النصر', 'الاتحاد', 'الاهلي', 'روشن'],
  'QA': ['قطر', 'السد', 'الدحيل'],
  'AE': ['الامارات', 'العين', 'شباب الاهلي'],
  'IQ': ['العراق'], 'JO': ['الاردن'], 'KW': ['الكويت'], 'OM': ['عمان'], 'BH': ['البحرين'],
  'LB': ['لبنان'], 'SY': ['سوري'], 'PS': ['فلسطين'], 'YE': ['اليمن'], 'SD': ['السودان'], 'MR': ['موريتاني'],
  'FR': ['فرنس'], 'ES': ['اسبان'], 'IT': ['ايطال'], 'DE': ['المان'], 'GB': ['انجلتر', 'الانجليزي'],
};

String? _country;

/// رمز بلد المستخدم من عنوان IP، وإن تعذّر فمن إعدادات الهاتف.
Future<String?> userCountry() async {
  if (_country != null) return _country;
  try {
    final r = await http.get(Uri.parse('https://api.country.is/')).timeout(const Duration(seconds: 4));
    if (r.statusCode == 200) return _country = jsonDecode(r.body)['country'] as String?;
  } catch (_) {}
  return WidgetsBinding.instance.platformDispatcher.locale.countryCode;
}

bool isLocalMatch(FootMatch m, String? country) {
  final text = '${m.league} ${m.home} ${m.away}'.replaceAll(RegExp('[أإآ]'), 'ا');
  return (_countryWords[country] ?? const []).any(text.contains);
}

class MatchesPage extends StatefulWidget {
  final List<FootMatch> matches;
  final Future<void> Function()? onRefresh;
  final List<Map<String, dynamic>> channels;
  final PlayChannel onPlay;
  final String? country;
  const MatchesPage({super.key, this.country, required this.matches, required this.channels, required this.onPlay, this.onRefresh});

  @override
  State<MatchesPage> createState() => _MatchesPageState();
}

class _MatchesPageState extends State<MatchesPage> {
  @override
  Widget build(BuildContext context) {
    // مباريات اليوم فقط (بتوقيت الهاتف)، والمنتهية تختفي.
    final now = DateTime.now();
    final list = widget.matches
        .where((m) => m.status == MatchStatus.live ||
            (m.status == MatchStatus.upcoming && DateUtils.isSameDay(m.kickoff.toLocal(), now)))
        .toList()
      ..sort((a, b) {
        // مباريات بلد المستخدم أولاً، ثم الجارية، ثم حسب التوقيت.
        final ta = isLocalMatch(a, widget.country), tb = isLocalMatch(b, widget.country);
        if (ta != tb) return ta ? -1 : 1;
        final s = a.status.index.compareTo(b.status.index);
        return s != 0 ? s : a.kickoff.compareTo(b.kickoff);
      });
    final leagues = <String, List<FootMatch>>{};
    for (final m in list) {
      leagues.putIfAbsent(m.league, () => []).add(m);
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        type: MaterialType.transparency, // تظهر خلفية النيون الخاصة بالتطبيق
        child: Column(children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: widget.onRefresh ?? () async {},
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                children: [
                  if (list.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 80),
                      child: Text('لا توجد مباريات متبقية اليوم. اسحب للأسفل للتحديث.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: kMuted, fontSize: 15)),
                    ),
                  for (final e in leagues.entries) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
                      child: Row(children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(shape: BoxShape.circle, color: kSurfaceHi.withValues(alpha: .8)),
                          child: const Icon(Icons.emoji_events_rounded, color: Color(0xFFFFC857), size: 19),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(e.key,
                              style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w800)),
                        ),
                      ]),
                    ),
                    for (final m in e.value) _MatchCard(m, widget.channels, widget.onPlay),
                  ],
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }

}

class _MatchCard extends StatelessWidget {
  final FootMatch m;
  final List<Map<String, dynamic>> channels;
  final PlayChannel onPlay;
  const _MatchCard(this.m, this.channels, this.onPlay);

  @override
  Widget build(BuildContext context) {
    final (label, color) = _badge(m.status);
    final live = m.status == MatchStatus.live;
    final radius = BorderRadius.circular(20);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: live ? const [Color(0xFF2A1450), kPanel, Color(0xFF2B0C36)] : const [kSurface, kPanel],
          ),
          border: Border.all(color: live ? kMagenta.withValues(alpha: .55) : Colors.white10),
          boxShadow: live ? [BoxShadow(color: kViolet.withValues(alpha: .28), blurRadius: 18)] : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: () => _showChannels(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
              child: Row(children: [
                Expanded(child: _Team(m.home, m.homeLogo)),
                SizedBox(
                  width: 96,
                  child: Column(children: [
                    Text(
                      m.status == MatchStatus.upcoming ? _time(m.kickoff) : (m.score ?? 'VS'),
                      style: const TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: live ? kLive : color.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(label,
                          style: TextStyle(color: live ? Colors.white : color, fontSize: 11.5, fontWeight: FontWeight.w800)),
                    ),
                  ]),
                ),
                Expanded(child: _Team(m.away, m.awayLogo)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showChannels(BuildContext context) async {
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('اختر قناة',
                  style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text('${m.home} ضد ${m.away}، الساعة ${_time(m.kickoff)}',
                  style: const TextStyle(color: kMuted, fontSize: 13.5)),
              const SizedBox(height: 16),
              if (m.channels.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('لم تُعلن القناة الناقلة بعد.', style: TextStyle(color: kMuted)),
                ),
              for (final name in m.channels) _tile(sheet, name, findChannels(name, channels)),
              const SizedBox(height: 4),
              OutlinedButton.icon(
                onPressed: () async {
                  final c = await showModalBottomSheet<Map<String, dynamic>>(
                    context: sheet,
                    isScrollControlled: true,
                    showDragHandle: true,
                    useSafeArea: true,
                    builder: (_) => _ChannelSearch(channels),
                  );
                  if (c != null && sheet.mounted) Navigator.pop(sheet, c);
                },
                icon: const Icon(Icons.search_rounded),
                label: const Text('البحث في كل القنوات'),
              ),
            ]),
          ),
        ),
      ),
    );
    if (picked != null) onPlay(picked);
  }

  Widget _tile(BuildContext sheet, String name, List<Map<String, dynamic>> found) {
    final ok = found.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: ok ? kSurfaceHi.withValues(alpha: .65) : Colors.white.withValues(alpha: .04),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: ok ? kViolet.withValues(alpha: .55) : Colors.white10),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: ok ? () => Navigator.pop(sheet, found.first) : null,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                if (ok)
                  ChannelLogo(name: '${found.first['name']}', url: found.first['logo_url'] as String?, size: 42)
                else
                  const SizedBox(width: 42, height: 42, child: Icon(Icons.tv_off_rounded, color: kMuted)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name,
                        style: TextStyle(color: ok ? Colors.white : kMuted, fontSize: 15, fontWeight: FontWeight.w800)),
                    if (!ok) const Text('غير متوفرة في قنواتك', style: TextStyle(color: kMuted, fontSize: 11.5)),
                  ]),
                ),
                if (ok) const Icon(Icons.play_circle_fill_rounded, color: kMagenta, size: 30),
              ]),
              if (found.length > 1) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final c in found)
                    ActionChip(
                      label: Text('${c['name']}', textDirection: TextDirection.ltr),
                      labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
                      backgroundColor: kSurface,
                      onPressed: () => Navigator.pop(sheet, c),
                    ),
                ]),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// بحث يدوي عندما يختلف اسم القناة في قائمتك عن اسمها في جدول المباريات.
class _ChannelSearch extends StatefulWidget {
  const _ChannelSearch(this.channels);
  final List<Map<String, dynamic>> channels;

  @override
  State<_ChannelSearch> createState() => _ChannelSearchState();
}

class _ChannelSearchState extends State<_ChannelSearch> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final list = widget.channels.where((c) => '${c['name']}'.toLowerCase().contains(_q)).toList();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .6,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
              child: TextField(
                onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                decoration: const InputDecoration(hintText: 'اسم القناة', prefixIcon: Icon(Icons.search_rounded)),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) => ListTile(
                  leading: ChannelLogo(name: '${list[i]['name']}', url: list[i]['logo_url'] as String?, size: 38),
                  title: Text('${list[i]['name']}'),
                  onTap: () => Navigator.pop(context, list[i]),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Team extends StatelessWidget {
  final String name;
  final String? logo;
  const _Team(this.name, this.logo);

  @override
  Widget build(BuildContext context) {
    const fallback = Icon(Icons.shield_rounded, color: kMuted, size: 44);
    return Column(children: [
      SizedBox(
        width: 52,
        height: 52,
        child: (logo == null || logo!.isEmpty)
            ? fallback
            : Image.network(logo!, errorBuilder: (_, __, ___) => fallback),
      ),
      const SizedBox(height: 8),
      Text(name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(
              color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
    ]);
  }
}

// matches_page.dart — قسم الرياضة: مباريات اليوم، والضغط على قناة ناقلة يشغّلها من قنوات التطبيق.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'theme.dart';

/// الرابط الأساسي لشعارات الفرق.
const kLogoBase = 'https://imgs.ysscores.com/teams/64/';
const kLeagueLogoBase = 'https://imgs.ysscores.com/championship/48/';

/// يجلب مباريات اليوم بتوقيت الهاتف. المصدر يقسّم الأيام بتوقيت الرياض،
/// لذلك نطلب اليوم والغد (والأمس بعد منتصف الليل) ثم تُصفّى في القائمة.
Future<List<FootMatch>> fetchMatches() async {
  final now = DateTime.now();
  final days = await Future.wait([
    for (final offset in [if (now.hour < 3) -1, 0, 1])
      fetchDay(DateTime(now.year, now.month, now.day + offset)),
  ]);
  // المباراة نفسها قد ترد في يومين متتاليين، فنحذف المكرر حسب رقمها
  final seen = <String>{};
  return [
    for (final m in days.expand((d) => d))
      if (m.id.isEmpty || seen.add(m.id)) m,
  ];
}

Future<List<FootMatch>> fetchDay(DateTime d) async {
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
  'tunisia national': 'watania', 'tunisia nat': 'watania', 'الوطنيه التونسيه': 'watania',
  'المغربيه الرياضيه': 'arryadia', 'الرياضيه المغربيه': 'arryadia', 'الرياضيه': 'sport',
  'arriadia': 'arryadia', 'arryadia tv': 'arryadia', 'arriyadia': 'arryadia', 'al aoula tv': 'al aoula',
  'بي ان': 'bein', 'بين': 'bein', 'سبورتس': 'sport', 'سبورت': 'sport',
  'ثمانيه': 'thmanyah', 'اس اس سي': 'ssc', 'الكاس': 'alkass',
  'ابو ظبي': 'abudhabi', 'ابوظبي': 'abudhabi', 'abu dhabi': 'abudhabi',
  'دبي': 'dubai', 'ماكس': 'max', 'اكسترا': 'xtra', 'بريميوم': 'premium', 'اتش دي': '',
};

const _noise = <String>{'hd', 'fhd', 'uhd', 'sd', '4k', '8k', 'hevc', 'h265', 'raw', 'ar', 'arabic', 'قناه'};

/// مفتاح مقارنة: «AR| beIN SPORTS 1 FHD» و«بي ان سبورت 1» يعطيان المفتاح نفسه.
/// المطابقة تامة، فلا تختلط القناة 1 بالقناة 10.
String channelKey(String name) {
  var s = name.replaceFirst(_prefix, '').toLowerCase();
  // الدقة ليست جزءاً من اسم القناة: (720p) (1080p)
  s = s.replaceAll(RegExp(r'\b\d{3,4}[pi]\b'), ' ');
  // نقرأ الاسم فقط ونتجاهل كل ما يأتي من أول قوس: «beIN Sports 1 (720p)» ← «beIN Sports 1»
  s = s.replaceFirst(RegExp(r'(?<=\S)\s*[(\[].*$'), '');
  const digits = '٠١٢٣٤٥٦٧٨٩';
  for (var i = 0; i < 10; i++) {
    s = s.replaceAll(digits[i], '$i');
  }
  s = s.replaceAll(RegExp('[أإآ]'), 'ا').replaceAll('ة', 'ه').replaceAll('+', ' plus ');
  s = ' ${s.replaceAll(RegExp(r'[^a-z0-9\u0621-\u064A]+'), ' ').trim()} ';
  _aliases.forEach((from, to) => s = s.replaceAll(' $from ', ' $to '));
  // «arriadia tv» بعد توحيد التهجئة
  s = s.replaceAll(' arryadia tv ', ' arryadia ');
  // «HD1» تعامل مثل «HD 1»
  s = s.replaceAllMapped(RegExp(r' (fhd|uhd|hd|sd)(\d+) '), (m) => ' ${m[1]} ${m[2]} ');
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
  // «Watania 1 | الوطنية التونسية 1»: يكفي أن يطابق أحد الاسمين
  bool matches(String n) => channelKey(n) == key || n.split('|').any((p) => channelKey(p) == key);
  final found = all.where((c) => matches('${c['name']}')).toList();
  return [...found.where((c) => rank(c) == 0), ...found.where((c) => rank(c) == 1)];
}

// ---------------- قنوات احتياطية حسب البطولة (منطقة MENA) ----------------
// تُستعمل فقط إذا لم يرسل السيرفر أي قناة. للإضافة: سطر جديد باسم البطولة.
const _beinMain = ['beIN Sports 1', 'beIN Sports 2', 'beIN Sports Premium 1', 'beIN Sports Premium 2'];
const _leagueChannels = <String, List<String>>{
  'الدوري الانجليزي': _beinMain,
  'الدوري الانجليزي الممتاز': _beinMain,
  'الدوري الاسباني': _beinMain,
  'الدوري الفرنسي': _beinMain,
  'دوري ابطال اوروبا': _beinMain,
};

/// مطابقة تامة لاسم البطولة، فلا تختلط بدوري الدرجة الثانية مثلاً.
List<String> fallbackChannels(String league) =>
    _leagueChannels[league.replaceAll(RegExp('[أإآ]'), 'ا').trim()] ?? const [];

// ---------------- القنوات من صفحة المباراة في ysscores ----------------
// قائمة المباريات ترجع channel_commm فارغة، لكن صفحة المباراة تعرض «Channel».
/// يرجع قائمة فارغة عند أي خطأ، فتُستعمل القنوات الاحتياطية.
Future<List<String>> fetchMatchChannels(String id) async {
  if (id.isEmpty) return const [];
  try {
    final r = await http.get(
      Uri.parse('https://www.ysscores.com/en/match/$id/match'),
      headers: const {'User-Agent': 'Mozilla/5.0 (Linux; Android 10) Mobile'},
    ).timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) return const [];
    return parseMatchChannels(utf8.decode(r.bodyBytes, allowMalformed: true));
  } catch (_) {
    return const [];
  }
}

List<String> parseMatchChannels(String html) {
  final lines = html
      .replaceAll(RegExp(r'<(script|style)\b.*?</\1>', caseSensitive: false, dotAll: true), '\n')
      .replaceAll(RegExp(r'<[^>]*>'), '\n')
      .replaceAll('&amp;', '&')
      .replaceAll('&#43;', '+')
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  const stop = {'Commentator', 'Match Time', 'Match Date', 'Fan poll'};
  final found = <String>{};
  for (var i = 0; i < lines.length; i++) {
    if (lines[i] != 'Channel') continue;
    final values = <String>[];
    var j = i + 1;
    while (j < lines.length && values.length < 6 && !stop.contains(lines[j])) {
      values.add(lines[j++]);
    }
    // بلا علامة نهاية واضحة: نأخذ السطر الأول فقط
    final ended = j < lines.length && stop.contains(lines[j]);
    found.addAll((ended ? values : values.take(1)).where((v) => v.length <= 40));
  }
  return found.toList();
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
  final String id; // match_id في ysscores
  final String league, home, away;
  final String? homeLogo, awayLogo, score;
  final String? leagueLogo;
  final DateTime kickoff;
  final MatchStatus status;
  final List<String> channels; // أسماء القنوات الناقلة، للعرض فقط

  const FootMatch({
    this.id = '',
    required this.league,
    required this.home,
    required this.away,
    required this.kickoff,
    required this.status,
    this.leagueLogo,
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
      id: '${j['match_id'] ?? ''}',
      league: '${j['championship']?['title'] ?? ''}',
      home: '${j['home_team']?['title'] ?? ''}',
      away: '${j['away_team']?['title'] ?? ''}',
      leagueLogo: j['championship']?['image'] == null ? null : '$kLeagueLogoBase${j['championship']['image']}',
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
                        _LeagueLogo(e.value.first.leagueLogo),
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
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(canPop: false, child: _Searching()),
    );
    final navigator = Navigator.of(context, rootNavigator: true);
    final fromPage = m.channels.isEmpty ? fetchMatchChannels(m.id) : Future.value(m.channels);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final announced = await fromPage;
    navigator.pop();
    if (!context.mounted) return;
    // المتوفرة أولاً
    final guessed = announced.isEmpty;
    final results = [
      for (final n in (guessed ? fallbackChannels(m.league) : announced)) (n, findChannels(n, channels)),
    ];
    // الاحتياطية: نعرض فقط الموجودة فعلاً في قنوات التطبيق
    if (guessed) results.removeWhere((r) => r.$2.isEmpty);
    final sorted = [...results.where((r) => r.$2.isNotEmpty), ...results.where((r) => r.$2.isEmpty)];
    final picked = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialog) => Directionality(
        textDirection: TextDirection.rtl,
        child: Dialog(
          backgroundColor: kPanel,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: kViolet.withValues(alpha: .45)),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 10),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('اختر قناة',
                  style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900)),
              const SizedBox(height: 18),
              if (guessed && results.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('قنوات محتملة حسب البطولة، وليست مؤكدة.', style: TextStyle(color: kMuted)),
                ),
              if (results.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('لم تُعلن القناة الناقلة بعد.', style: TextStyle(color: kMuted)),
                ),
              for (final r in sorted) _tile(dialog, r.$1, r.$2),
            ]),
          ),
        ),
      ),
    );
    if (picked != null) onPlay(picked);
  }

  Widget _tile(BuildContext dialog, String name, List<Map<String, dynamic>> found) {
    final ok = found.isNotEmpty;
    final radius = BorderRadius.circular(16);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: ok ? kSurfaceHi.withValues(alpha: .75) : kSurface.withValues(alpha: .5),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: ok ? kViolet.withValues(alpha: .6) : Colors.white10),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: ok ? () => Navigator.pop(dialog, found.first) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(textDirection: TextDirection.ltr, children: [
                Icon(ok ? Icons.tv_rounded : Icons.tv_off_rounded, color: ok ? kMagenta : kMuted, size: 24),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(name,
                      textAlign: TextAlign.left,
                      style: TextStyle(color: ok ? Colors.white : kMuted, fontSize: 16, fontWeight: FontWeight.w800)),
                ),
              ]),
              if (found.length > 1) ...[
                const SizedBox(height: 10),
                Wrap(textDirection: TextDirection.ltr, spacing: 6, runSpacing: 6, children: [
                  for (final c in found)
                    ActionChip(
                      label: Text('${c['name']}', textDirection: TextDirection.ltr),
                      labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
                      backgroundColor: kPanel,
                      onPressed: () => Navigator.pop(dialog, c),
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

/// شعار البطولة على خلفية بيضاء (ليظهر الشعار الداكن)، وإلا أيقونة الكأس.
class _LeagueLogo extends StatelessWidget {
  final String? url;
  const _LeagueLogo(this.url);

  @override
  Widget build(BuildContext context) {
    final cup = Container(
      decoration: BoxDecoration(shape: BoxShape.circle, color: kSurfaceHi.withValues(alpha: .8)),
      child: const Icon(Icons.emoji_events_rounded, color: Color(0xFFFFC857), size: 19),
    );
    return SizedBox(
      width: 34,
      height: 34,
      child: url == null
          ? cup
          : Image.network(
              url!,
              frameBuilder: (_, img, frame, __) => frame == null
                  ? cup
                  : Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
                      child: img,
                    ),
              errorBuilder: (_, __, ___) => cup,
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

class _Searching extends StatelessWidget {
  const _Searching();

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: kPanel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: kViolet.withValues(alpha: .6)),
      ),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 22, vertical: 26),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(color: kMagenta),
          SizedBox(height: 18),
          Text('جاري البحث عن قناة بث، يرجى الانتظار',
              textAlign: TextAlign.center,
              textDirection: TextDirection.rtl,
              style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }
}

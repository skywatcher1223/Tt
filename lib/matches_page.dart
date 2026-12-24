// matches_page.dart — قسم المباريات (عرض معلومات فقط، دون تشغيل بث).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// الرابط الأساسي لشعارات الفرق.
const kLogoBase = 'https://imgs.ysscores.com/teams/64/';

/// يجلب مباريات اليوم (اليوم بتوقيت الرياض كما في المصدر).
Future<List<FootMatch>> fetchMatches() async {
  final d = DateTime.now().toUtc().add(const Duration(hours: 3));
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

/// تبويب المباريات: تحميل، خطأ، ثم القائمة.
class MatchesTab extends StatefulWidget {
  const MatchesTab({super.key});

  @override
  State<MatchesTab> createState() => _MatchesTabState();
}

class _MatchesTabState extends State<MatchesTab> {
  List<FootMatch>? _matches;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final m = await fetchMatches();
      if (mounted) setState(() { _matches = m; _failed = false; });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_matches != null) {
      return MatchesPage(matches: _matches!, onRefresh: _load);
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
    final status = j['status'] == 0
        ? MatchStatus.upcoming
        : DateTime.now().difference(kickoff).inMinutes < 130
        ? MatchStatus.live
        : MatchStatus.finished;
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
          if (c is String)
            c
          else if (c is Map && (c['title'] ?? c['channel_name'] ?? c['name']) != null)
            '${c['title'] ?? c['channel_name'] ?? c['name']}',
      ],
    );
  }
}

const _bg = Color(0xFF000000);
const _card = Color(0xFF17171B);
const _line = Color(0xFF2A2A30);
const _muted = Color(0xFF9A9AA2);
const _live = Color(0xFF35C759);
const _ended = Color(0xFFE5484D);

/// الوقت بتوقيت هاتف المستخدم.
String _time(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.hour)}:${two(l.minute)}';
}

(String, Color) _badge(MatchStatus s) => switch (s) {
  MatchStatus.live => ('مباشر', _live),
  MatchStatus.upcoming => ('لم تبدأ', _muted),
  MatchStatus.finished => ('انتهت', _ended),
};

class MatchesPage extends StatefulWidget {
  final List<FootMatch> matches;
  final Future<void> Function()? onRefresh;
  const MatchesPage({super.key, required this.matches, this.onRefresh});

  @override
  State<MatchesPage> createState() => _MatchesPageState();
}

class _MatchesPageState extends State<MatchesPage> {
  MatchStatus? _filter; // null = الكل

  @override
  Widget build(BuildContext context) {
    final list = widget.matches
        .where((m) => _filter == null || m.status == _filter)
        .toList()
      ..sort((a, b) {
        final s = a.status.index.compareTo(b.status.index);
        return s != 0 ? s : a.kickoff.compareTo(b.kickoff);
      });
    final leagues = <String, List<FootMatch>>{};
    for (final m in list) {
      leagues.putIfAbsent(m.league, () => []).add(m);
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: ColoredBox(
        color: _bg,
        child: Column(children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: Row(children: [
              _chip('الكل', null),
              _chip('الجارية', MatchStatus.live),
              _chip('القادمة', MatchStatus.upcoming),
              _chip('المنتهية', MatchStatus.finished),
            ]),
          ),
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
                      child: Text('لا توجد مباريات هنا. اسحب للأسفل للتحديث.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _muted, fontSize: 15)),
                    ),
                  for (final e in leagues.entries) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
                      child: Text(e.key,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w800)),
                    ),
                    for (final m in e.value) _MatchCard(m),
                  ],
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _chip(String label, MatchStatus? value) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 8),
    child: ChoiceChip(
      label: Text(label),
      selected: _filter == value,
      showCheckmark: false,
      backgroundColor: _card,
      selectedColor: Colors.white,
      side: const BorderSide(color: _line),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
          color: _filter == value ? Colors.black : Colors.white,
          fontWeight: FontWeight.w700),
      onSelected: (_) => setState(() => _filter = value),
    ),
  );
}

class _MatchCard extends StatelessWidget {
  final FootMatch m;
  const _MatchCard(this.m);

  @override
  Widget build(BuildContext context) {
    final (label, color) = _badge(m.status);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: _card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
              color: m.status == MatchStatus.live
                  ? _live.withValues(alpha: .45)
                  : _line),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => _showDetails(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
            child: Row(children: [
              Expanded(child: _Team(m.home, m.homeLogo)),
              SizedBox(
                width: 92,
                child: Column(children: [
                  Text(
                    m.status == MatchStatus.upcoming
                        ? _time(m.kickoff)
                        : (m.score ?? 'VS'),
                    textDirection: TextDirection.rtl,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 6),
                  Text(label,
                      style: TextStyle(
                          color: color,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700)),
                ]),
              ),
              Expanded(child: _Team(m.away, m.awayLogo)),
            ]),
          ),
        ),
      ),
    );
  }

  void _showDetails(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF202024),
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${m.home} ضد ${m.away}',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w900)),
                const SizedBox(height: 4),
                Text('${m.league}، الساعة ${_time(m.kickoff)}',
                    style: const TextStyle(color: _muted, fontSize: 14)),
                const SizedBox(height: 18),
                const Text('القنوات الناقلة',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                if (m.channels.isEmpty)
                  const Text('لم تُعلن القناة الناقلة بعد.',
                      style: TextStyle(color: _muted)),
                // صفوف للعرض فقط: لا يوجد onTap.
                for (final c in m.channels)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF34343A),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(children: [
                      const Icon(Icons.tv_rounded, color: Colors.white70),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(c,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700)),
                      ),
                    ]),
                  ),
              ],
            ),
          ),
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
    const fallback = Icon(Icons.shield_rounded, color: _muted, size: 44);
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
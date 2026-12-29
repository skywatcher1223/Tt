import 'ha_cached_image.dart';
// vod_detail_page.dart — تفاصيل فيلم/مسلسل: خلفية، بوستر، وصف، مدة، تقييم، تشغيل/متابعة، قد يعجبك.
// للمسلسلات: المواسم والحلقات يجلبها السيرفر من المزوّد (get_series_info) بطلب منفصل ثم تُخزَّن.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'discover_page.dart';
import 'download_service.dart';
import 'downloads_page.dart';
import 'ha_service.dart';
import 'net_info.dart';
import 'person_page.dart';
import 'vod_player.dart';
import 'sources/vod_sources.dart';
import 'ui_kit.dart';
import 'watch_progress.dart';
import 'vod_poster.dart';
import 'l10n.dart';
import 'tmdb_meta.dart';

class VodDetailPage extends StatefulWidget {
  const VodDetailPage({super.key, required this.item, required this.related, required this.onToggle, this.isSaved});

  final Map<String, dynamic> item;
  final List<Map<String, dynamic>> related;
  final void Function(Map<String, dynamic>) onToggle; // إضافة/إزالة من قائمتي
  final bool Function(Map<String, dynamic>)? isSaved;

  @override
  State<VodDetailPage> createState() => _VodDetailPageState();
}

class _VodDetailPageState extends State<VodDetailPage> {
  late final Map<String, dynamic> _it = Map<String, dynamic>.from(widget.item);
  bool _saved = false;

  // المشغّل المضمّن أعلى الصفحة
  final _sc = ScrollController();
  GlobalKey<VodPlayerState> _pk = GlobalKey<VodPlayerState>();
  bool _showPlayer = false; // المشغّل مبني
  bool _prep = false; // يجهّز رابط التشغيل
  bool _needsData = false; // ننتظر موافقة المستخدم على بيانات الهاتف
    bool _full = false; // ملء الشاشة
  List<Map<String, dynamic>> _queue = <Map<String, dynamic>>[];
  int _startIdx = 0;
  int _curIdx = 0;
  Map<String, dynamic>? _pendingEp;
  bool _mobileEpisodePromptOpen = false;

  // المسلسلات
  bool _epsLoading = false;
  String? _epsErr;
  List<Map<String, dynamic>> _seasons = <Map<String, dynamic>>[]; // [{season, episodes: [...]}]
  int _si = 0;
  Map<String, dynamic>? _target; // الحلقة التي يتابع منها الزر الرئيسي (غير المكتملة أو التالية)
  Set<String> _done = <String>{}; // حلقات اكتملت مشاهدتها
  Map<String, double> _frac = <String, double>{}; // نسبة المشاهدة لكل حلقة

  final _dl = DownloadService.I; // التنزيلات

  // تفاصيل إضافية من السيرفر: الممثلون، المقاطع الدعائية، المصادر…
  Map<String, dynamic> _det = <String, dynamic>{};
  Map<String, dynamic> _meta = <String, dynamic>{}; // معلومات الحلقات من TMDB: موسم -> {episodes:{رقم: {...}}}
  List<Map<String, dynamic>>? _similar; // من السيرفر؛ null = لم تصل بعد (نعرض القائمة العامة مؤقتاً)
  List<Map<String, dynamic>> _list(String k) {
    var v = _det[k];
    // المصادر الخارجية قد تحمل المقطع الدعائي داخل العنصر نفسه.
    if (k == 'trailers' && (v is! List || v.isEmpty)) v = _it[k];
    return (v is List ? v : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  bool get _isSeries => _it['kind'] == 'series';

  List<Map<String, dynamic>> get _allEps => <Map<String, dynamic>>[
        for (final s in _seasons) ...(s['episodes'] as List<Map<String, dynamic>>),
      ];

  @override
  void initState() {
    super.initState();
    _saved = widget.isSaved?.call(_it) ?? false;
    _dl.load();
    _dl.addListener(_onDl);
    _loadDetails();
    _loadSimilar();
    if (_isSeries) {
      _loadEpisodes(); // يبدأ التشغيل تلقائياً بعد وصول الحلقات
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startPlayback(null);
      });
    }
  }

  @override
  void dispose() {
    _sc.dispose();
    _dl.removeListener(_onDl);
    super.dispose();
  }

  void _onDl() {
    if (mounted) setState(() {});
  }

  /// نسخة العمل مع مسار الملف إن كان منزَّلاً (يُشغَّل بلا إنترنت).
  Map<String, dynamic> _withLocal(Map<String, dynamic> m) {
    final lp = _dl.localPath(m['id']);
    return lp == null ? m : <String, dynamic>{...m, 'local_path': lp};
  }

  Future<void> _download(Map<String, dynamic> item) async {
    final st = _dl.status(item['id']);
    if (st == 'done' || st == 'downloading' || st == 'queued') {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DownloadsPage()));
      return;
    }

    // جهّز الرابط من المصدر الأصلي عند الحاجة، ثم اختر رابط ملف مباشر إن توفر.
    if (!await HaService.ensurePlayable(item)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('تعذّر تجهيز التنزيل الآن، حاول لاحقًا'))),
        );
      }
      return;
    }

    final urls = HaService.urlsOf(item);
    final directUrls = urls.where((u) {
      final path = Uri.tryParse(u)?.path.toLowerCase() ?? '';
      return !path.endsWith('.m3u8') && !path.endsWith('.mpd');
    }).toList();
    final selectedUrl = directUrls.isNotEmpty ? directUrls.first : (urls.isNotEmpty ? urls.first : '');
    final err = await _dl.start(item, selectedUrl);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(err ?? tr('بدأ التنزيل — تجده في «التنزيلات»'))),
    );
  }

  (String, IconData) _downloadState(dynamic id) {
    final st = _dl.status(id);
    final prog = _dl.progress['$id'];
    switch (st) {
      case 'done':
        return (tr('التنزيلات'), Icons.download_done_rounded);
      case 'downloading':
        return (prog == null ? tr('جارٍ…') : '${(prog * 100).round()}%', Icons.downloading_rounded);
      case 'queued':
        return (tr('بالانتظار'), Icons.downloading_rounded);
      case 'failed':
        return (tr('أعد المحاولة'), Icons.refresh_rounded);
      default:
        return (tr('تنزيل'), Icons.download_rounded);
    }
  }

  /// عنصر حلقة جاهز للتنزيل مع بيانات المسلسل.
  Map<String, dynamic> _epForDownload(Map<String, dynamic> e) => <String, dynamic>{
        ...e,
        'series_row_id': e['series_row_id'] ?? _it['id'],
        'series_name': e['series_name'] ?? _it['name'],
        if ('${e['logo_url'] ?? ''}'.trim().isEmpty) 'logo_url': _it['logo_url'],
      };

  /// نص وأيقونة زر التنزيل حسب حالة الفيلم أو الحلقة.
  (String, IconData) _movieDl() => _downloadState(_it['id']);

  Future<void> _loadDetails() async {
    try {
      if (VodSources.owns(_it['id'])) {
        // عمل من مصدر خارجي: نكمل الوصف والسنة والتقييم والصور الناقصة فقط.
        final h = await VodSources.hydrate(_it);
        if (mounted && h.isNotEmpty) {
          setState(() {
            for (final e in h.entries) {
              final cur = _it[e.key];
              if (cur == null || '$cur'.isEmpty || cur == 0) _it[e.key] = e.value;
            }
          });
        }
        // أي مصدر: نكمل الناقص من TMDB.
        final t = await TmdbMeta.get(_it);
        if (mounted && t.isNotEmpty) {
          setState(() {
            for (final e in t.entries) {
              final cur = _it[e.key];
              if (e.value != null && (cur == null || '$cur'.isEmpty || cur == 0)) _it[e.key] = e.value;
            }
          });
        }
        // StreamFlix يملك TMDB ID خاصاً به، لذلك نطلب تفاصيل TMDB بمسار خارجي
        // منفصل ولا نمرر معرّف المصدر النصي إلى مسارات قاعدة البيانات القديمة.
        if (mounted) {
          // المسار الخارجي يقبل TMDB ID للفيلم والمسلسل؛ نستخدمه فقط لإكمال البيانات الناقصة.
          final tmdbId = '${_it['tmdb_id'] ?? _it['tmdbId'] ?? ''}'.trim();
          if (tmdbId.isNotEmpty) {
            final meta = await HaService.externalSeriesDetails(tmdbId, movie: _it['kind'] != 'series');
            if (mounted && meta['success'] == true) {
              setState(() {
                for (final key in const ['poster_hd', 'poster_url', 'backdrop_hd', 'backdrop_url', 'plot', 'tagline', 'original_title', 'vote_average', 'vote_count', 'genres', 'companies', 'release_date', 'year', 'rating', 'countries', 'certification', 'directors', 'director_people', 'cast', 'trailers', 'season_numbers']) {
                  final current = _it[key];
                  final value = meta[key];
                  if ((current == null || '$current'.isEmpty || current == 0) && value != null && '$value'.isNotEmpty) _it[key] = value;
                }
                _det = meta;
              });
            }
          }
        }
        return;
      }
      final j = await HaService.vodDetails(_it['id']);
      if (j['success'] == true && mounted) setState(() => _det = j);
    } catch (_) {} // الصفحة تعمل بدون التفاصيل الإضافية
  }

  /// عناوين وصور وأوصاف وتواريخ الحلقات (اختيارية: الصفحة تعمل بدونها).
  Future<void> _loadEpisodeMeta() async {
    try {
      final nums = _seasons.map((s) => s['season']).toList();
      var tmdbId = '${_it['tmdb_id'] ?? _it['tmdbId'] ?? ''}'.trim();
      final external = VodSources.owns(_it['id']);
      if (external && tmdbId.isEmpty) tmdbId = '${(await TmdbMeta.get(_it))['tmdb_id'] ?? ''}';
      final j = await HaService.seriesMeta(
        _it['id'],
        nums,
        externalTmdbId: external ? tmdbId : null,
      );
      if (j['success'] == true && j['seasons'] is Map && mounted) setState(() => _meta = Map<String, dynamic>.from(j['seasons'] as Map));
    } catch (_) {}
  }

  Map<String, dynamic>? _epMeta(Map<String, dynamic> e) {
    final s = _meta['${e['season']}'];
    final eps = s is Map ? s['episodes'] : null;
    final m = eps is Map ? eps['${e['episode_num']}'] : null;
    return m is Map ? Map<String, dynamic>.from(m) : null;
  }

  Future<void> _loadSimilar() async {
    try {
      final j = await HaService.vodSimilar(_it['id']);
      if (j['success'] == true && j['items'] is List && mounted) {
        setState(() => _similar = (j['items'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList());
      }
    } catch (_) {} // نبقى على القائمة العامة
  }

  void _openPerson(Map<String, dynamic> p) {
    if (p['id'] == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PersonPage(personId: p['id'], name: '${p['name']}', photo: p['photo'] as String?, onToggle: widget.onToggle, isSaved: widget.isSaved),
    ));
  }

  Future<void> _openTrailer([int i = 0]) async {
    final t = _list('trailers');
    if (i >= t.length) return;
    final ok = await launchUrl(Uri.parse('${t[i]['url']}'), mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok && mounted) ScaffoldMessenger.of(context).showSnackBar( SnackBar(content: Text(tr('تعذّر فتح المقطع الدعائي'))));
  }

  /// اختيار مصدر التشغيل: المختار أولاً والبقية احتياط تلقائي إن تعطّل.
  Future<void> _pickSource() async {
    final src = _list('sources');
    if (src.length < 2) return _play();
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: const Color(0xFF14102B),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
           Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 18, 8),
            child: Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('مصادر التشغيل'), style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
          ),
          for (var i = 0; i < src.length; i++)
            ListTile(
              leading: const Icon(Icons.play_circle_outline_rounded, color: kRed),
              title: Text('${src[i]['label']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              onTap: () => Navigator.of(c).pop(i),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (picked == null) return;
    final urls = src.map((e) => '${e['url']}').toList();
    final first = urls.removeAt(picked);
    final item = Map<String, dynamic>.from(_it)
      ..['primary_url'] = first
      ..['active_url'] = first
      ..['alt_url_1'] = urls.isNotEmpty ? urls[0] : null
      ..['alt_url_2'] = urls.length > 1 ? urls[1] : null
      ..['alt_url_3'] = urls.length > 2 ? urls[2] : null;
    HaService.countView(_it);
    _scrollTop();
    setState(() {
      // مفتاح جديد = مشغّل جديد بالمصدر المختار
      _pk = GlobalKey<VodPlayerState>();
      _queue = <Map<String, dynamic>>[_withLocal(item)];
      _startIdx = 0;
      _curIdx = 0;
      _showPlayer = true;
      _needsData = false;
    });
  }

  /// يحدّد حلقة المتابعة: آخر حلقة شوهدت إن لم تكتمل، وإلا الحلقة التي تليها، وإلا الأولى.
  Future<void> _resolveProgress() async {
    final all = _allEps;
    if (all.isEmpty) return;
    final done = await WatchProgress.doneSet();
    final frac = await WatchProgress.fractions(all.map((e) => e['id']));
    final last = await WatchProgress.lastEpisode(_it['id']);
    Map<String, dynamic>? target;
    if (last != null) {
      final i = all.indexWhere((e) => '${e['id']}' == '${last['id']}');
      if (i >= 0) {
        if (last['finished'] == true) {
          if (i + 1 < all.length) target = all[i + 1];
        } else {
          target = all[i];
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _done = done;
      _frac = frac;
      _target = target;
      if (target != null) {
        final si = _seasons.indexWhere((s) => (s['episodes'] as List).any((e) => '${(e as Map)['id']}' == '${target!['id']}'));
        if (si >= 0) _si = si;
      }
    });
  }

  Future<void> _loadEpisodes() async {
    setState(() {
      _epsLoading = true;
      _epsErr = null;
    });
    try {
      final j = await HaService.seriesEpisodes(_it['_source_refs'] is List ? _it : _it['id']);
      if (j['success'] != true) throw HaException((j['message'] ?? tr('تعذّر جلب الحلقات')).toString());
      final seasons = <Map<String, dynamic>>[];
      for (final s in (j['seasons'] is List ? j['seasons'] as List : const [])) {
        final m = Map<String, dynamic>.from(s as Map);
        m['episodes'] = (m['episodes'] is List ? m['episodes'] as List : const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        seasons.add(m);
      }
      final info = j['series'];
      if (info is Map) {
        for (final k in const ['plot', 'genres', 'backdrop_url', 'year', 'rating']) {
          if ((_it[k] == null || '${_it[k]}'.isEmpty) && info[k] != null) _it[k] = info[k];
        }
      }
      if (!mounted) return;
      setState(() {
        _seasons = seasons;
        _epsLoading = false;
        _si = 0;
      });
      _loadEpisodeMeta();
      await _resolveProgress();
      if (mounted && !_showPlayer) _startPlayback(null);
    } on HaException catch (e) {
      if (mounted) setState(() { _epsLoading = false; _epsErr = e.message; });
    } catch (_) {
      if (mounted) setState(() { _epsLoading = false; _epsErr = tr('تعذّر جلب الحلقات'); });
    }
  }

  void _toggle() {
    widget.onToggle(_it);
    setState(() => _saved = widget.isSaved?.call(_it) ?? !_saved);
  }

  /// عناصر المصادر الخارجية: يُحلّ رابط التشغيل قبل فتح المشغّل.
  Future<bool> _prepare(Map<String, dynamic> m) async {
    final ok = await HaService.ensurePlayable(m);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar( SnackBar(content: Text(tr('تعذّر تشغيل هذا العمل حاليًا، جرّب لاحقًا'))));
    }
    return ok;
  }

  void _scrollTop() {
    if (_sc.hasClients) _sc.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  /// يجهّز الرابط ثم يبني المشغّل أعلى الصفحة. على بيانات الهاتف ينتظر زر «متابعة».
  Future<void> _startPlayback(Map<String, dynamic>? ep, {bool confirmedMobile = false}) async {
    if (_prep || !mounted) return;
    setState(() {
      _prep = true;
      _needsData = false;
    });
    try {
      List<Map<String, dynamic>> q;
      var i = 0;
      if (_isSeries) {
        final all = _allEps;
        if (all.isEmpty) return;
        final t = ep ?? _target ?? all.first;
        i = all.indexWhere((e) => '${e['id']}' == '${t['id']}');
        if (i < 0) i = 0;
        if (!await _prepare(all[i])) return;
        if (i + 1 < all.length) VodSources.ensureUrl(all[i + 1]); // الحلقة التالية تُجهَّز في الخلفية
        q = all.map(_withLocal).toList();
      } else {
        if (!await _prepare(_it)) return;
        q = <Map<String, dynamic>>[_withLocal(_it)];
      }
      if (!mounted) return;
      final local = '${q[i]['local_path'] ?? ''}'.isNotEmpty;
      if (!confirmedMobile && !local && await NetInfo.needsMobileConfirm()) {
        if (mounted) {
          setState(() {
            _needsData = true;
            _pendingEp = ep;
          });
        }
        return;
      }
      if (!mounted) return;
      HaService.countView(_it);
      setState(() {
        _pk = GlobalKey<VodPlayerState>();
        _queue = q;
        _startIdx = i;
        _curIdx = i;
        _showPlayer = true;
      });
    } finally {
      if (mounted) setState(() => _prep = false);
    }
  }

  Future<void> _play() async {
    _scrollTop();
    if (!_showPlayer) await _startPlayback(null);
  }

  Future<bool> _confirmMobileEpisode() async {
    if (!await NetInfo.needsMobileConfirm()) return true;
    if (_mobileEpisodePromptOpen || !mounted) return false;
    _mobileEpisodePromptOpen = true;
    try {
      final ok = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              backgroundColor: const Color(0xFF171126),
              title: Text(tr('تشغيل الفيديو باستخدام بيانات الهاتف'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              content: Text(tr('قد يستهلك الفيديو كمية كبيرة من باقة الإنترنت.'), style: const TextStyle(color: Colors.white70)),
              actions: [
                TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('إلغاء'))),
                FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(tr('متابعة'))),
              ],
            ),
          ) ??
          false;
      if (ok) await NetInfo.setMobileApproved(true);
      return ok;
    } finally {
      _mobileEpisodePromptOpen = false;
    }
  }

  Future<void> _playEpisode(Map<String, dynamic> ep) async {
    _scrollTop();
    if (_showPlayer) {
      final i = _queue.indexWhere((e) => '${e['id']}' == '${ep['id']}');
      if (i >= 0) {
        // اختيار حلقة جديدة من داخل المشغل يُعد فتح فيديو جديد؛ أعد طلب الموافقة
        // عند بيانات الهاتف، ولا تُظهر التنبيه عند Wi-Fi.
        if (!await _confirmMobileEpisode()) return;
        if (!mounted) return;
        HaService.countView(_it);
        _pk.currentState?.playIndex(i);
        return;
      }
    }
    await _startPlayback(ep);
  }

  String get _curEpId => _showPlayer && _curIdx < _queue.length ? '${_queue[_curIdx]['id']}' : '${_target?['id'] ?? ''}';

  /// تغيّرت الحلقة داخل المشغّل (التالي/السابق/انتهت): نحدّث العنوان والموسم المعروض.
  void _onPlayerIndex(int i) {
    if (!mounted) return;
    setState(() {
      _curIdx = i;
      final id = '${_queue[i]['id']}';
      final si = _seasons.indexWhere((s) => (s['episodes'] as List).any((e) => '${(e as Map)['id']}' == id));
      if (si >= 0) _si = si;
    });
    _resolveProgress();
  }

  static String _runtime(int m) => m >= 60 ? trp('{h}س {m}د', {'h': m ~/ 60, 'm': m % 60}) : trp('{m}د', {'m': m});

  Widget _noPoster() => Container(color: const Color(0xFF1B1038));

  Widget _image(String url, {BoxFit fit = BoxFit.cover, Alignment alignment = Alignment.center, List<String> alts = const <String>[]}) {
    if (url.isEmpty) return _noPoster();
    return HaCachedImage(url, fallbackUrls: alts, fit: fit, alignment: alignment, cacheWidth: 900, errorBuilder: (_, __, ___) => _noPoster());
  }

  Widget _castRow(List<Map<String, dynamic>> cast) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
         Padding(
          padding: EdgeInsets.fromLTRB(18, 22, 18, 10),
          child: Text(tr('طاقم التمثيل'), style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
        ),
        SizedBox(
          height: 130,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: cast.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (_, i) {
              final p = cast[i];
              final photo = '${p['photo'] ?? ''}'.trim();
              final ch = '${p['character'] ?? ''}'.trim();
              return InkWell(
                onTap: () => _openPerson(p),
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                width: 78,
                child: Column(children: [
                  ClipOval(
                    child: SizedBox(
                      width: 66,
                      height: 66,
                      child: photo.isEmpty ? Container(color: const Color(0xFF1B1038), child: const Icon(Icons.person_rounded, color: Colors.white38)) : _image(photo, alignment: Alignment.topCenter),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('${p['name']}', maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, height: 1.2)),
                  if (ch.isNotEmpty) Text(ch, maxLines: 1, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kGrey, fontSize: 11)),
                ]),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _episodes() {
    if (_epsLoading) {
      return const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator(color: kRed)));
    }
    if (_epsErr != null) {
      return Padding(
        padding: const EdgeInsets.all(18),
        child: Column(children: [
          Text(_epsErr!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 10),
          FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: kRed), onPressed: _loadEpisodes, icon: const Icon(Icons.refresh_rounded), label:  Text(tr('إعادة المحاولة'))),
        ]),
      );
    }
    if (_seasons.isEmpty) {
      return  Padding(padding: EdgeInsets.all(18), child: Text(tr('لا توجد حلقات متاحة لهذا المسلسل بعد.'), style: TextStyle(color: kGrey)));
    }
    final eps = _seasons[_si]['episodes'] as List<Map<String, dynamic>>;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
         Padding(
          padding: EdgeInsets.fromLTRB(18, 22, 18, 10),
          child: Text(tr('الحلقات'), style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
        ),
        SizedBox(
          height: 46,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _seasons.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, i) => PillChip(label: trp('الموسم {n}', {'n': _seasons[i]['season']}), on: i == _si, onTap: () => setState(() => _si = i)),
          ),
        ),
        const SizedBox(height: 6),
        for (final e in eps) _episodeTile(e),
      ],
    );
  }

  Widget _episodeTile(Map<String, dynamic> e) {
    final dur = (e['duration_secs'] as num?)?.toInt() ?? 0;
    final m = _epMeta(e);
    final title = ('${e['title'] ?? ''}'.trim().isNotEmpty ? '${e['title']}' : '${m?['title'] ?? ''}').trim();
    final plot = ('${e['plot'] ?? ''}'.trim().isNotEmpty ? '${e['plot']}' : '${m?['overview'] ?? ''}').trim();
    final still = '${m?['still'] ?? ''}'.trim();
    final img = still.isNotEmpty ? still : '${e['logo_url'] ?? ''}'.trim();
    final info = <String>[
      if (dur > 0) trp('{n} دقيقة', {'n': (dur / 60).round()}) else if (m?['runtime'] is num) trp('{n} دقيقة', {'n': (m!['runtime'] as num).round()}),
      if ('${m?['air_date'] ?? ''}'.isNotEmpty) '${m!['air_date']}',
      if (m?['rating'] is num) '★ ${(m!['rating'] as num).toStringAsFixed(1)}',
    ];
    final id = '${e['id']}';
    final isTarget = _curEpId == id;
    final done = _done.contains(id);
    final frac = _frac[id] ?? 0;
    return InkWell(
      onTap: () => _playEpisode(e),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 110,
              height: 64,
              child: Stack(fit: StackFit.expand, children: [
                _image(img),
                if (done) Container(color: Colors.black54, child: const Icon(Icons.check_circle_rounded, color: Colors.white70)),
                if (!done && frac > 0)
                  Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(value: frac, minHeight: 3, color: kRed, backgroundColor: Colors.black54)),
              ]),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                trp('الحلقة {e}', {'e': e['episode_num']}) + (title.isNotEmpty ? ' — $title' : ''),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: isTarget ? kRed : (done ? Colors.white54 : Colors.white), fontWeight: FontWeight.w700, height: 1.3),
              ),
              if (info.isNotEmpty) Text(info.join('  •  '), style: const TextStyle(color: kGrey, fontSize: 12.5)),
              if (plot.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(plot, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 12.5, height: 1.4)),
                ),
            ]),
          ),
          const SizedBox(width: 6),
          Builder(builder: (_) {
            final dst = _dl.status(e['id']);
            final busy = dst == 'downloading' || dst == 'queued';
            return IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: dst == 'done' ? tr('منزَّلة') : (busy ? tr('قيد التنزيل') : tr('تنزيل الحلقة')),
              onPressed: () => _download(_epForDownload(e)),
              icon: Icon(dst == 'done' ? Icons.download_done_rounded : (busy ? Icons.downloading_rounded : Icons.download_rounded), color: dst == 'done' ? kRed : Colors.white54),
            );
          }),
          const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.play_circle_outline_rounded, color: Colors.white70)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = '${_it['name'] ?? ''}';
    final backdrop = normalizeImageUrl('${_det['backdrop_hd'] ?? ''}'.trim().isNotEmpty ? _det['backdrop_hd'] : _it['backdrop_url']);
    final posterCandidates = getVodPosterCandidates(<String, dynamic>{..._it, ..._det});
    final poster = posterCandidates.isEmpty ? '' : posterCandidates.first;
    // نفس الملصق يظهر لاحقاً في كل البطاقات (الرئيسية، المكتبة، البحث…).
    VodPosterRegistry.remember(_it, poster);
    final plot = '${_it['plot'] ?? ''}'.trim();
    final genres = '${_it['genres'] ?? _det['genres'] ?? ''}'.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    final runtime = (_it['runtime'] as num?)?.toInt() ?? 0;
    final meta = <String>[
      _isSeries ? tr('مسلسل') : tr('فيلم'),
      if (_it['year'] != null) '${_it['year']}',
      if (runtime > 0) _runtime(runtime),
      if (_it['rating'] is num && (_it['rating'] as num) > 0) '★ ${(_it['rating'] as num).toStringAsFixed(1)}' else if (_det['vote_average'] is num) '★ ${(_det['vote_average'] as num).toStringAsFixed(1)}',
      if ('${_it['lang'] ?? ''}'.isNotEmpty) '${_it['lang']}'.toUpperCase(),
      if ('${_det['certification'] ?? ''}'.isNotEmpty) '${_det['certification']}',
    ];
    final tagline = '${_det['tagline'] ?? ''}'.trim();
    final companies = (_det['companies'] is List ? _det['companies'] as List : const []).join(tr('، '));
    final dirPeople = _list('director_people');
    final directors = (_det['directors'] is List ? _det['directors'] as List : const []).join(tr('، '));
    final votes = (_det['vote_count'] as num?)?.toInt() ?? 0;
    final trailers = _list('trailers');
    final cast = _list('cast');
    final sources = _list('sources');
    final related = (_similar != null && _similar!.isNotEmpty ? _similar! : widget.related).where((m) => '${m['id']}' != '${_it['id']}').take(16).toList();
    final top = MediaQuery.of(context).padding.top;
    final curEp = (_showPlayer && _curIdx < _queue.length) ? _queue[_curIdx] : _target;
    final subtitle = _isSeries
        ? (curEp != null ? trp('الموسم {s} الحلقة {e}', {'s': curEp['season'], 'e': curEp['episode_num']}) : '')
        : meta.skip(1).join('  •  ');
    final num? rate = (_it['rating'] is num && (_it['rating'] as num) > 0) ? _it['rating'] as num : (_det['vote_average'] is num ? _det['vote_average'] as num : null);
    final chips = <String>[
      if ((_it['year'] ?? _det['year']) != null) '${_it['year'] ?? _det['year']}',
      if (rate != null && rate > 0) '★ ${rate.toStringAsFixed(1)}',
      if (runtime > 0) _runtime(runtime),
      if ('${_it['lang'] ?? ''}'.isNotEmpty) '${_it['lang']}'.toUpperCase(),
      ...genres.take(4),
    ];
    final dl = _movieDl();
    final acts = <_Act>[
      _Act(_saved ? Icons.bookmark_added_rounded : Icons.bookmark_add_outlined, _saved ? tr('في قائمتي') : tr('قائمتي'), _toggle),
      if (trailers.isNotEmpty) _Act(Icons.movie_creation_outlined, tr('مقطع دعائي'), _openTrailer),
      if (!_isSeries) _Act(dl.$2, dl.$1, () => _download(_it)),
      if (_isSeries && _target != null)
        _Act(
          _downloadState(_target!['id']).$2,
          _downloadState(_target!['id']).$1 == tr('تنزيل')
              ? tr('تنزيل الحلقة')
              : _downloadState(_target!['id']).$1,
          () => _download(_epForDownload(_target!)),
        ),
    ];

    final player = _showPlayer
        ? VodPlayer(
            key: _pk,
            channels: _queue,
            index: _startIdx,
            onFullChanged: (f) {
              if (mounted) setState(() => _full = f);
            },
            onIndexChanged: _onPlayerIndex,
          )
        : null;

    // ملء الشاشة: نفس المشغّل (نفس المفتاح) ينتقل لجسم الصفحة فلا يُعاد تحميل الفيديو.
    if (_full && player != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (_, __) => _pk.currentState?.exitFull(),
        child: Scaffold(backgroundColor: Colors.black, body: SizedBox.expand(child: player)),
      );
    }

    return Scaffold(
      backgroundColor: kBlack,
      body: Column(
        children: [
          // المشغّل ثابت أعلى الصفحة (خارج القائمة) كي لا يُهدم عند التمرير.
          Container(
            color: Colors.black,
            padding: EdgeInsets.only(top: top),
            child: AspectRatio(aspectRatio: 16 / 9, child: player ?? _placeholder(backdrop.isNotEmpty ? backdrop : poster)),
          ),
          Expanded(
            child: ListView(
        controller: _sc,
        padding: EdgeInsets.zero,
        children: [
          Container(
            color: const Color(0xFF161226),
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
            child: Row(
              children: [
                ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 56, height: 84, child: _image(poster, alts: posterCandidates.skip(1).toList()))),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900, height: 1.25)),
                      if (subtitle.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(subtitle, style: const TextStyle(color: kGrey, fontSize: 15))),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (chips.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in chips)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(color: const Color(0xFF241F33), borderRadius: BorderRadius.circular(8)),
                      child: Text(c, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
                    ),
                ],
              ),
            ),
          Container(
            margin: const EdgeInsets.fromLTRB(18, 16, 18, 0),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(color: const Color(0xFF140E2B), borderRadius: BorderRadius.circular(20)),
            child: Row(
              children: [
                for (final a in acts)
                  Expanded(
                    child: InkWell(
                      onTap: a.onTap,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(a.icon, color: Colors.white, size: 28),
                          const SizedBox(height: 6),
                          Text(a.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kGrey, fontSize: 13)),
                        ]),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (tagline.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
              child: Text(tagline, style: const TextStyle(color: Colors.white54, fontStyle: FontStyle.italic, fontSize: 14)),
            ),
          if (plot.isNotEmpty)
             Padding(
              padding: EdgeInsets.fromLTRB(18, 20, 18, 0),
              child: Text(tr('القصة'), style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
            ),
          if (plot.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
              child: Text(plot, style: const TextStyle(color: Color(0xFFD7D0F0), height: 1.8, fontSize: 14.5)),
            ),
          if (directors.isNotEmpty || votes > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
              child: Wrap(spacing: 18, runSpacing: 4, children: [
                if (dirPeople.isNotEmpty)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(_isSeries ? tr('المنشئ: ') : tr('الإخراج: '), style: const TextStyle(color: kGrey, fontSize: 13.5)),
                    for (var i = 0; i < dirPeople.length; i++) ...[
                      if (i > 0)  Text(tr('، '), style: TextStyle(color: kGrey, fontSize: 13.5)),
                      GestureDetector(
                        onTap: () => _openPerson(dirPeople[i]),
                        child: Text('${dirPeople[i]['name']}', style: const TextStyle(color: Colors.white, fontSize: 13.5, decoration: TextDecoration.underline, decorationColor: Colors.white38)),
                      ),
                    ],
                  ])
                else if (directors.isNotEmpty)
                  Text(_isSeries ? trp('المنشئ: {d}', {'d': directors}) : trp('الإخراج: {d}', {'d': directors}), style: const TextStyle(color: kGrey, fontSize: 13.5)),
                if (votes > 0) Text(trp('{n} تقييم', {'n': votes}), style: const TextStyle(color: kGrey, fontSize: 13.5)),
              ]),
            ),
          if (companies.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
              child: Text('${tr('الإنتاج')}: $companies', style: const TextStyle(color: kGrey, fontSize: 13.5)),
            ),
          if (cast.isNotEmpty) _castRow(cast),
          if (_isSeries) _episodes(),
          if (related.isNotEmpty) ...[
             Padding(
              padding: EdgeInsets.fromLTRB(18, 24, 18, 10),
              child: Text(tr('قد يعجبك'), style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
            ),
            SizedBox(
              height: 130 * 1.5 + vodTextExtra(context),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: related.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => VodPoster(
                  item: related[i],
                  width: 130,
                  onTap: () => Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
                    builder: (_) => VodDetailPage(item: related[i], related: widget.related, onToggle: widget.onToggle, isSaved: widget.isSaved),
                  )),
                ),
              ),
            ),
          ],
          const SizedBox(height: 30),
        ],
            ),
          ),
        ],
      ),
    );
  }

  /// مكان المشغّل قبل بدء التشغيل: تحضير، أو سؤال بيانات الهاتف، أو زر تشغيل.
  Widget _placeholder(String backdrop) {
    final canPlay = !_prep && !_needsData && !_epsLoading && (!_isSeries || _allEps.isNotEmpty);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (!_needsData && backdrop.isNotEmpty) Opacity(opacity: .5, child: _image(backdrop, alignment: Alignment.topCenter)),
        if (_needsData)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                   Text(tr('تشغيل الفيديو باستخدام بيانات الهاتف'), textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800, height: 1.3)),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton(
                      onPressed: () {
                        NetInfo.setMobileApproved(true); // لا نسأل مجدداً (يمكن إعادة التنبيه من التفضيلات)
                        _startPlayback(_pendingEp, confirmedMobile: true);
                      },
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF455A64), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                      child:  Text(tr('متابعة'), style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (_prep || _epsLoading)
          const Center(child: CircularProgressIndicator(color: kRed))
        else if (canPlay)
          Center(child: IconButton(iconSize: 64, onPressed: () => _startPlayback(null), icon: const Icon(Icons.play_circle_fill_rounded, color: Colors.white70))),
        PositionedDirectional(
          top: 0,
          start: 4,
          child: IconButton(onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 28)),
        ),
      ],
    );
  }
}

class _Act {
  const _Act(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

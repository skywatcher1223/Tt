// search_page.dart — البحث: الأفلام | المسلسلات | القنوات، مع «مرشحات البحث» (سنة الفيلم، سنة المسلسل، +18).
// الأفلام والمسلسلات تُطلب من السيرفر عبر HaService.vod (يدعم q وkind وyear)، والقنوات تُبحث محلياً.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'channel_logo.dart';
import 'discover_page.dart' show VodPoster, vodTextExtra;
import 'ha_widgets.dart';
import 'ha_service.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'l10n.dart';

const Color _kSearchRed = kRed; // لون التمييز البنفسجي للتطبيق
const Color _kFieldBg = kSurface;

// وسوم +18 الظاهرة في الاسم أو الوصف أو التصنيف أو الأنواع. لا نعتمد الرقم 18 وحده (مثل فيلم Apollo 18).
final RegExp _adultRe = RegExp(
  r'(\+\s?18(?!\d)|(?<!\d)18\s?\+|\+\s?١٨|١٨\s?\+|(?<!\d)21\s?\+|\+\s?21(?!\d)|\bTV[-\s]?MA\b|\bNC[-\s]?17\b|\bXXX\b|\badults?\s+only\b|للبالغين|للكبار)',
  caseSensitive: false,
);

/// هل العنوان موسوم بأنه +18؟ يعتمد حقلاً صريحاً إن وُجد (adult/age/certification…)، وإلا الوسوم في النص.
bool isAdultItem(Map<String, dynamic> m) {
  for (final k in const ['adult', 'is_adult', 'isAdult']) {
    final v = m[k];
    if (v == true || v == 1 || '$v'.toLowerCase() == 'true' || '$v' == '1') return true;
  }
  for (final k in const ['age', 'age_rating', 'certification', 'cert', 'mpaa', 'content_rating']) {
    final v = '${m[k] ?? ''}'.trim();
    if (v.isEmpty) continue;
    if (_adultRe.hasMatch(v)) return true;
    final n = int.tryParse(v.replaceAll(RegExp(r'[^0-9]'), ''));
    if (n != null && n >= 18 && v.length <= 6) return true;
  }
  for (final k in const ['name', 'title', 'plot', 'overview', 'description', 'category', 'genres']) {
    final v = '${m[k] ?? ''}';
    if (v.isNotEmpty && _adultRe.hasMatch(v)) return true;
  }
  return false;
}

class _Filters {
  const _Filters({this.adult = false, this.movieYear = 0, this.seriesYear = 0});
  final bool adult;
  final int movieYear; // 0 = أي سنة
  final int seriesYear; // 0 = أي سنة
}

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.channels,
    required this.onOpenVod,
    required this.onPlay,
    this.onVodLongPress,
    this.onChannelLongPress,
    this.isFav,
  });

  final List<Map<String, dynamic>> channels;
  final void Function(List<Map<String, dynamic>> list, int index) onOpenVod;
  final void Function(List<Map<String, dynamic>> list, int index) onPlay;
  final void Function(Map<String, dynamic> item)? onVodLongPress;
  final void Function(Map<String, dynamic> channel)? onChannelLongPress;
  final bool Function(Map<String, dynamic> channel)? isFav;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController _ctl = TextEditingController();
  Timer? _debounce;
  int _gen = 0;

  int _tab = 0; // 0 أفلام، 1 مسلسلات، 2 قنوات
  bool _adult = false;
  int _movieYear = 0;
  int _seriesYear = 0;

  List<Map<String, dynamic>> _movies = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _series = <Map<String, dynamic>>[];
  bool _loadingM = false;
  bool _loadingS = false;
  bool _errM = false;
  bool _errS = false;

  String get _q => _ctl.text.trim();
  bool get _hasQuery => _q.isNotEmpty; // يكفي حرف واحد (مثل «a»)
  bool get _filtersOn => _adult || _movieYear > 0 || _seriesYear > 0;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    try {
      final v = (await SharedPreferences.getInstance()).getBool('search_adult') ?? false;
      if (mounted && v != _adult) setState(() => _adult = v);
    } catch (_) {}
  }

  void _onChanged(String _) {
    setState(() {});
    _debounce?.cancel();
    if (!_hasQuery) {
      _gen++;
      setState(() {
        _movies = <Map<String, dynamic>>[];
        _series = <Map<String, dynamic>>[];
        _loadingM = false;
        _loadingS = false;
        _errM = false;
        _errS = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 450), _run);
  }

  Future<List<Map<String, dynamic>>> _fetch(String kind, int year) async {
    final j = await HaService.vod(kind: kind, q: _q, year: year, limit: 60);
    final data = j['data'] is List ? j['data'] as List : const [];
    return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  void _run() {
    if (!_hasQuery) return;
    final gen = ++_gen;
    setState(() {
      _loadingM = true;
      _loadingS = true;
      _errM = false;
      _errS = false;
    });
    _fetch('movie', _movieYear).then((r) {
      if (mounted && gen == _gen) setState(() {
        _movies = r;
        _loadingM = false;
      });
    }).catchError((Object _) {
      if (mounted && gen == _gen) setState(() {
        _movies = <Map<String, dynamic>>[];
        _loadingM = false;
        _errM = true;
      });
    });
    _fetch('series', _seriesYear).then((r) {
      if (mounted && gen == _gen) setState(() {
        _series = r;
        _loadingS = false;
      });
    }).catchError((Object _) {
      if (mounted && gen == _gen) setState(() {
        _series = <Map<String, dynamic>>[];
        _loadingS = false;
        _errS = true;
      });
    });
  }

  List<Map<String, dynamic>> _vodVisible(List<Map<String, dynamic>> src) => _adult ? src : src.where((m) => !isAdultItem(m)).toList();

  List<Map<String, dynamic>> get _channelsVisible {
    final q = _q.toLowerCase();
    if (q.isEmpty) return <Map<String, dynamic>>[];
    final hits = widget.channels.where((c) => '${c['name']}'.toLowerCase().contains(q));
    return (_adult ? hits : hits.where((c) => !isAdultItem(c))).toList();
  }

  // ------------------------------------------------------------------ المرشحات
  Future<void> _openFilters() async {
    final res = await showDialog<_Filters>(
      context: context,
      builder: (ctx) => _FiltersDialog(initial: _Filters(adult: _adult, movieYear: _movieYear, seriesYear: _seriesYear)),
    );
    if (res == null || !mounted) return;
    final yearsChanged = res.movieYear != _movieYear || res.seriesYear != _seriesYear;
    setState(() {
      _adult = res.adult;
      _movieYear = res.movieYear;
      _seriesYear = res.seriesYear;
    });
    try {
      await (await SharedPreferences.getInstance()).setBool('search_adult', res.adult);
    } catch (_) {}
    if (yearsChanged && _hasQuery) _run();
  }

  // ------------------------------------------------------------------ الواجهة
  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
      child: Row(
        children: [
          // الفلتر على اليمين (الاتجاه من اليمين لليسار) والرجوع على اليسار
          IconButton(
            tooltip: tr('مرشحات البحث'),
            onPressed: _openFilters,
            icon: Stack(clipBehavior: Clip.none, children: [
              const Icon(Icons.filter_alt_rounded, color: Colors.white, size: 30),
              if (_filtersOn) PositionedDirectional(top: -1, end: -1, child: Container(width: 9, height: 9, decoration: const BoxDecoration(color: _kSearchRed, shape: BoxShape.circle))),
            ]),
          ),
          Expanded(
            child: TextField(
              controller: _ctl,
              autofocus: true,
              onChanged: _onChanged,
              textInputAction: TextInputAction.search,
              style: const TextStyle(color: Colors.white, fontSize: 18),
              cursorColor: _kSearchRed,
              decoration: InputDecoration(
                hintText: tr('ابحث عن الأفلام والمسلسلات والقنوات'),
                hintStyle: const TextStyle(color: kGrey, fontSize: 16),
                filled: true,
                fillColor: _kFieldBg,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                prefixIcon: const Icon(Icons.search_rounded, color: kGrey),
                suffixIcon: _ctl.text.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _ctl.clear();
                          _onChanged('');
                        },
                        icon: const Icon(Icons.close_rounded, color: Colors.white),
                      ),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide.none),
              ),
            ),
          ),
          IconButton(
            tooltip: tr('رجوع'),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Directionality(textDirection: TextDirection.ltr, child: Icon(Icons.chevron_left_rounded, color: Colors.white, size: 34)),
          ),
        ],
      ),
    );
  }

  Widget _tabs() {
    // الترتيب البصري كما في التصميم (من اليمين): القنوات، المسلسلات، الأفلام
    final items = <(int, String)>[(2, tr('القنوات')), (1, tr('المسلسلات')), (0, tr('الأفلام'))];
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        children: [
          for (final (idx, label) in items)
            Expanded(
              child: InkWell(
                onTap: () => setState(() => _tab = idx),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: TextStyle(color: _tab == idx ? Colors.white : Colors.white60, fontSize: 20, fontWeight: _tab == idx ? FontWeight.w800 : FontWeight.w600)),
                  const SizedBox(height: 8),
                  Container(height: 3, width: 54, color: _tab == idx ? Colors.white : Colors.transparent),
                ]),
              ),
            ),
        ],
      ),
    );
  }

  Widget _message(IconData icon, String text, {VoidCallback? retry}) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: kGrey.withValues(alpha: .5), size: 56),
        const SizedBox(height: 12),
        Text(text, style: const TextStyle(color: kGrey, fontSize: 15)),
        if (retry != null) ...[
          const SizedBox(height: 12),
          OutlinedButton(onPressed: retry, child:  Text(tr('إعادة المحاولة'))),
        ],
      ]),
    );
  }

  Widget _vodGrid(List<Map<String, dynamic>> list) {
    return LayoutBuilder(builder: (context, box) {
      final cols = box.maxWidth >= 900 ? 7 : box.maxWidth >= 600 ? 5 : 3;
      const gap = 12.0, pad = 16.0;
      final w = (box.maxWidth - pad * 2 - gap * (cols - 1)) / cols;
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(pad, 16, pad, 24),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 14, crossAxisSpacing: gap, childAspectRatio: w / (w * 1.5 + vodTextExtra(context))),
        itemCount: list.length,
        itemBuilder: (_, i) => VodPoster(
          item: list[i],
          width: w,
          onTap: () => widget.onOpenVod(list, i),
          onLongPress: widget.onVodLongPress == null ? null : () => widget.onVodLongPress!(list[i]),
        ),
      );
    });
  }

  Widget _channelGrid(List<Map<String, dynamic>> list) {
    return LayoutBuilder(builder: (context, box) {
      final cols = box.maxWidth >= 900 ? 7 : box.maxWidth >= 600 ? 5 : 3;
      const gap = 12.0, pad = 16.0;
      final size = (box.maxWidth - pad * 2 - gap * (cols - 1)) / cols;
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(pad, 16, pad, 24),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 14, crossAxisSpacing: gap, childAspectRatio: size / (size + 40)),
        itemCount: list.length,
        itemBuilder: (_, i) {
          final c = list[i];
          final fav = widget.isFav?.call(c) ?? false;
          return InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => widget.onPlay(list, i),
            onLongPress: widget.onChannelLongPress == null ? null : () => widget.onChannelLongPress!(c),
            child: Column(children: [
              Stack(children: [
                ChannelLogo(name: '${c['name']}', url: c['logo_url'] as String?, size: size),
                if (fav) const PositionedDirectional(top: 5, end: 5, child: Icon(Icons.star_rounded, color: Color(0xFFFFC857), size: 18)),
              ]),
              const SizedBox(height: 6),
              Text('${c['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.25)),
            ]),
          );
        },
      );
    });
  }

  Widget _content() {
    if (!_hasQuery) return _message(Icons.search_rounded, tr('ابحث عن الأفلام والمسلسلات والقنوات'));
    if (_tab == 2) {
      final list = _channelsVisible;
      return list.isEmpty ? _message(Icons.live_tv_rounded, tr('لا توجد قنوات مطابقة')) : _channelGrid(list);
    }
    final movies = _tab == 0;
    final loading = movies ? _loadingM : _loadingS;
    final err = movies ? _errM : _errS;
    final list = _vodVisible(movies ? _movies : _series);
    if (loading && list.isEmpty) return const Center(child: CircularProgressIndicator(color: Colors.white70));
    if (err) return _message(Icons.cloud_off_rounded, tr('تعذّر البحث'), retry: _run);
    if (list.isEmpty) return _message(movies ? Icons.movie_outlined : Icons.tv_rounded, movies ? tr('لا توجد أفلام مطابقة') : tr('لا توجد مسلسلات مطابقة'));
    return _vodGrid(list);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      // نفس الخلفية البنفسجية المتوهجة المستعملة في الرئيسية
      body: NeonBackground(
        child: SafeArea(
          child: Column(children: [
            _topBar(),
            _tabs(),
            const SizedBox(height: 6),
            Expanded(child: _content()),
          ]),
        ),
      ),
    );
  }
}

// ====================================================================== نافذة «مرشحات البحث»
class _FiltersDialog extends StatefulWidget {
  const _FiltersDialog({required this.initial});
  final _Filters initial;

  @override
  State<_FiltersDialog> createState() => _FiltersDialogState();
}

class _FiltersDialogState extends State<_FiltersDialog> {
  late bool _adult = widget.initial.adult;
  late int _movieYear = widget.initial.movieYear;
  late int _seriesYear = widget.initial.seriesYear;

  Future<int?> _pickYear(int current) {
    return showDialog<int>(context: context, builder: (ctx) => _YearPicker(initial: current));
  }

  Widget _yearField(String label, String hint, int value, ValueChanged<int> onPicked) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
      ),
      InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () async {
          final y = await _pickYear(value);
          if (y != null) onPicked(y); // 0 = مسح
        },
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: BoxDecoration(color: kPanel, borderRadius: BorderRadius.circular(8), border: Border.all(color: kGrey.withValues(alpha: .35))),
          child: Text(value > 0 ? '$value' : hint, style: TextStyle(color: value > 0 ? Colors.white : Colors.white70, fontSize: 17)),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: kSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
           Text(tr('مرشحات البحث'), style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
          const SizedBox(height: 14),
          Row(children: [
            Switch(
              value: _adult,
              thumbColor: WidgetStateProperty.all(Colors.white),
              trackColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? _kSearchRed : kSurfaceHi),
              onChanged: (v) => setState(() => _adult = v),
            ),
            const SizedBox(width: 10),
             Expanded(child: Text(tr('تضمين المحتوى للبالغين'), style: TextStyle(color: Colors.white, fontSize: 18))),
          ]),
          _yearField(tr('سنة إصدار الفيلم'), tr('أي سنة إصدار فيلم'), _movieYear, (y) => setState(() => _movieYear = y)),
          _yearField(tr('سنة عرض المسلسل'), tr('أي سنة عرض أولى للمسلسل'), _seriesYear, (y) => setState(() => _seriesYear = y)),
          const SizedBox(height: 26),
          Row(children: [
            Expanded(
              child: GradientButton(
                label: tr('تطبيق'),
                onPressed: () => Navigator.of(context).pop(_Filters(adult: _adult, movieYear: _movieYear, seriesYear: _seriesYear)),
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: kGrey), minimumSize: const Size.fromHeight(54), shape: const StadiumBorder()),
                // «مسح»: يعيد كل المرشحات إلى الافتراضي ويطبّق فوراً
                onPressed: () => Navigator.of(context).pop(const _Filters()),
                child:  Text(tr('مسح'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

// ====================================================================== منتقي السنة (عجلة)
class _YearPicker extends StatefulWidget {
  const _YearPicker({required this.initial});
  final int initial; // 0 = لا سنة محددة

  @override
  State<_YearPicker> createState() => _YearPickerState();
}

class _YearPickerState extends State<_YearPicker> {
  static const int _first = 1950;
  late final int _last = DateTime.now().year;
  late int _sel = (widget.initial >= _first && widget.initial <= _last) ? widget.initial : _last;
  late final FixedExtentScrollController _ctl = FixedExtentScrollController(initialItem: _sel - _first);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = _last - _first + 1;
    const extent = 52.0;
    const lineW = 84.0;
    return Dialog(
      backgroundColor: kSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 36),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      clipBehavior: Clip.antiAlias,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: 260,
            child: Stack(alignment: Alignment.center, children: [
              ListWheelScrollView.useDelegate(
                controller: _ctl,
                itemExtent: extent,
                physics: const FixedExtentScrollPhysics(),
                perspective: 0.003,
                onSelectedItemChanged: (i) => setState(() => _sel = _first + i),
                childDelegate: ListWheelChildBuilderDelegate(
                  childCount: count,
                  builder: (_, i) => Center(
                    child: Text('${_first + i}', style: TextStyle(color: _first + i == _sel ? Colors.white : kGrey, fontSize: _first + i == _sel ? 24 : 20)),
                  ),
                ),
              ),
              // خطان أحمران حول السنة المحددة
              IgnorePointer(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Container(width: lineW, height: 2, color: _kSearchRed),
                  const SizedBox(height: extent - 2),
                  Container(width: lineW, height: 2, color: _kSearchRed),
                ]),
              ),
            ]),
          ),
          Container(
            color: kSurfaceHi,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(children: [
              TextButton(onPressed: () => Navigator.of(context).pop(0), child:  Text(tr('مسح'), style: TextStyle(color: Colors.white, fontSize: 18))),
              const Spacer(),
              TextButton(onPressed: () => Navigator.of(context).pop(), child:  Text(tr('إلغاء'), style: TextStyle(color: Colors.white, fontSize: 18))),
              TextButton(onPressed: () => Navigator.of(context).pop(_sel), child:  Text(tr('موافق'), style: TextStyle(color: Colors.white, fontSize: 18))),
            ]),
          ),
        ]),
      ),
    );
  }
}

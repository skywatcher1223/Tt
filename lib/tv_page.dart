import 'ha_cached_image.dart';
// tv_page.dart — التلفاز المباشر: مشغّل في الأعلى، عمود الباقات، وقنوات الباقة.
import 'dart:async';

import 'net_info.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import 'channel_logo.dart';
import 'floating_player.dart';
import 'ha_service.dart';
import 'live_loader.dart';
import 'player_page.dart';
import 'ui_kit.dart';
import 'theme.dart';
import 'l10n.dart';

class TvPage extends StatefulWidget {
  const TvPage({super.key, required this.channels, required this.bouquets, this.bouquetLogos = const <String, String>{}, required this.favs, required this.onFav, this.initial});

  final List<Map<String, dynamic>> channels;
  final List<String> bouquets;
  final Map<String, String> bouquetLogos;
  final Set<String> favs;
  final void Function(Map<String, dynamic>) onFav;
  /// قناة تُشغَّل فور فتح الصفحة (من صفحة المباريات).
  final Map<String, dynamic>? initial;

  @override
  State<TvPage> createState() => _TvPageState();
}

class _TvPageState extends State<TvPage> {
  /// باقة خاصة في أول القائمة: القنوات المفضلة للمستخدم.
  static const _mine = 'قائمتي';

  late String _cat = widget.bouquets.isNotEmpty ? widget.bouquets.first : '';
  VideoPlayerController? _c;
  HaHeartbeat? _hb;
  Map<String, dynamic>? _cur;
  bool _loading = false;
  String? _status; // المرحلة الفعلية الجارية (اتصال / فتح البث / رابط احتياطي)
  DateTime? _loadStart;
  bool _failed = false;
  bool _searching = false;
  String _q = '';
  int _token = 0;
  bool _controls = true;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    final ch = widget.initial;
    if (ch == null) return;
    _cat = '${ch['category'] ?? 'عامة'}';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _start(ch); // في المشغّل الصغير دون ملء الشاشة
    });
  }

  List<Map<String, dynamic>> get _list => widget.channels.where((c) {
    if (_q.isNotEmpty) return '${c['name']}'.toLowerCase().contains(_q.toLowerCase());
    if (_cat == _mine) return widget.favs.contains('${c['id']}');
    return _cat.isEmpty || '${c['category'] ?? 'عامة'}' == _cat;
  }).toList();

  @override
  void dispose() {
    _hideTimer?.cancel();
    _token++;
    _hb?.stop();
    _c?.dispose();
    super.dispose();
  }

  Future<void> _start(Map<String, dynamic> ch, {String? only}) async {
    final my = ++_token;
    FloatingPlayer.I.close(); // لا يعمل مشغّلان معاً (حدّ الاتصالات المتزامنة)
    _hb?.stop();
    _hb = null;
    final old = _c;
    setState(() {
      _cur = ch;
      _loading = true;
      _failed = false;
      _c = null;
      _status = tr('جارٍ الاتصال بالبث…');
      _loadStart = DateTime.now();
    });
    await old?.dispose();

    List<String> urls = only != null ? <String>[only] : HaService.urlsOf(ch);
    Map<String, String> providerHeaders = <String, String>{};
    final providerHeadersByUrl = <String, Map<String, String>>{};
    if (only == null && HaService.isProviderLive(ch)) {
      try {
        final resolved = await HaService.resolveLiveSource(ch['id']);
        if (!mounted || my != _token) return;
        final streams = resolved['streams'];
        if (streams is List && streams.isNotEmpty) {
          urls = <String>[];
          for (final item in streams) {
            if (item is Map && item['url'] != null) {
              final u = '${item['url']}'.trim();
              if (u.isNotEmpty && !urls.contains(u)) {
                urls.add(u);
                final h = item['headers'];
                providerHeadersByUrl[u] = h is Map ? Map<String, String>.from(h) : <String, String>{};
              }
            }
          }
        } else {
          urls = <String>[resolved['url'] as String];
          providerHeaders = Map<String, String>.from(resolved['headers'] as Map);
        }
      } on SessionExpired {
        return;
      } catch (_) {
        if (mounted && my == _token) {
          setState(() {
            _loading = false;
            _failed = true;
          });
        }
        return;
      }
    }
    for (var index = 0; index < urls.length; index++) {
      if (mounted && my == _token) {
        setState(() => _status = index == 0 ? tr('جارٍ فتح البث…') : trp('جارٍ تجربة الرابط الاحتياطي {a} من {b}…', {'a': index + 1, 'b': urls.length}));
      }
      VideoPlayerController? c;
      try {
        final parsed = parseStreamSource(urls[index], ch);
        final headers = <String, String>{...parsed.headers, ...providerHeaders, ...?providerHeadersByUrl[urls[index]]};
        c = await initStream(Uri.parse(parsed.url), const Duration(seconds: 15), headers: headers);
        if (!mounted || my != _token) {
          await c.dispose();
          return;
        }
        await c.play();
        setState(() {
          _c = c;
          _loading = false;
        });
        _hb = HaHeartbeat('${ch['name']}')..start();
        _bump();
        return;
      } catch (_) {
        await c?.dispose();
        if (!mounted || my != _token) return;
      }
    }
    if (mounted && my == _token) {
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _fullscreen() async {
    final cur = _cur;
    if (cur == null) return;
    final list = _list;
    final i = list.indexWhere((c) => '${c['id']}' == '${cur['id']}');
    // نغلق المشغّل الصغير تماماً (لا pause فقط): مزوّدو IPTV يحدّون الاتصالات المتزامنة،
    // ويبقى الاتصال الثاني يفشل أحياناً إن بقي الأول مفتوحاً.
    _token++;
    _hb?.stop();
    _hb = null;
    final old = _c;
    setState(() => _c = null);
    await old?.dispose();
    if (!mounted) return;
    // ندوّر الشاشة أفقياً قبل فتح المشغّل (بلا حاجة لتعديل PlayerPage)
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PlayerPage(channels: list, index: i < 0 ? 0 : i, bouquets: widget.bouquets, bouquetLogos: widget.bouquetLogos)),
    );
    // عودة: نرجع للوضع العمودي ونعيد تشغيل القناة في المشغّل الصغير
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    // إن سلّم المشغّل بثّه للنافذة العائمة فلا نعيد فتح القناة (اتصال ثانٍ)
    if (mounted && !FloatingPlayer.I.active) _start(cur);
  }

  // ---------------- التحكم في المشغّل الصغير ----------------
  void _bump() {
    _hideTimer?.cancel();
    if (mounted) setState(() => _controls = true);
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && (_c?.value.isPlaying ?? false)) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    if (_controls) {
      setState(() => _controls = false);
    } else {
      _bump();
    }
  }

  /// القناة السابقة/التالية ضمن القائمة الظاهرة.
  void _step(int d) {
    final list = _list;
    final cur = _cur;
    if (list.isEmpty) return;
    final i = cur == null ? -1 : list.indexWhere((c) => '${c['id']}' == '${cur['id']}');
    final n = list.length;
    _start(list[((i < 0 ? (d > 0 ? -1 : 0) : i) + d + n) % n]);
  }

  Widget _player() {
    final raw = _c;
    final c = (raw != null && raw.value.isInitialized) ? raw : null;
    final fav = _cur != null && widget.favs.contains('${_cur!['id']}');
    final show = _controls || c == null;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleControls,
        child: Container(
          color: Colors.black,
          child: Stack(fit: StackFit.expand, children: [
            if (c != null)
              Center(child: AspectRatio(aspectRatio: c.value.aspectRatio > 0 ? c.value.aspectRatio : 16 / 9, child: VideoPlayer(c)))
            else
              Center(
                child: _loading
                    ? LiveLoader(name: '${_cur?['name'] ?? ''}', message: _status ?? tr('جارٍ الاتصال بالبث…'), since: _loadStart, compact: true)
                    : Text(_failed ? tr('تعذّر تشغيل القناة، جرّب قناة أخرى') : tr('اختر قناة للمشاهدة'), style: const TextStyle(color: kGrey)),
              ),
            AnimatedOpacity(
              opacity: show ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: !show,
                child: Stack(fit: StackFit.expand, children: [
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x99000000), Color(0x00000000), Color(0xAA000000)],
                        stops: [0, .45, 1],
                      ),
                    ),
                  ),
                  // أعلى اليسار: بحث
                  Positioned(
                    top: 4,
                    left: 6,
                    child: IconButton(
                      onPressed: () => setState(() {
                        _searching = !_searching;
                        if (!_searching) _q = '';
                      }),
                      icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded, color: Colors.white, size: 28),
                    ),
                  ),
                  // أعلى اليمين: مفضلة
                  if (_cur != null)
                    Positioned(
                      top: 4,
                      right: 6,
                      child: IconButton(
                        onPressed: () {
                          widget.onFav(_cur!);
                          _bump();
                        },
                        icon: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: fav ? kRed : Colors.white, size: 28),
                      ),
                    ),
                  // الوسط: السابق / تشغيل-إيقاف / التالي
                  if (_cur != null)
                    Center(
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          iconSize: 40,
                          onPressed: () => _step(-1),
                          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
                        ),
                        const SizedBox(width: 26),
                        if (c == null)
                          const SizedBox(width: 64, height: 64)
                        else
                          ValueListenableBuilder<VideoPlayerValue>(
                            valueListenable: c,
                            builder: (_, v, __) => IconButton(
                              iconSize: 64,
                              onPressed: () {
                                v.isPlaying ? c.pause() : c.play();
                                _bump();
                              },
                              icon: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white),
                            ),
                          ),
                        const SizedBox(width: 26),
                        IconButton(
                          iconSize: 40,
                          onPressed: () => _step(1),
                          icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
                        ),
                      ]),
                    ),
                  // الأسفل: شارة «مباشر» + خط البث + ملء الشاشة
                  if (_cur != null)
                    Positioned(
                      left: 14,
                      right: 6,
                      bottom: 4,
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const _LiveBadge(),
                        const SizedBox(height: 6),
                        Row(children: [
                          const Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.all(Radius.circular(2)),
                              child: LinearProgressIndicator(value: 1, minHeight: 3, color: Colors.white, backgroundColor: Colors.white24),
                            ),
                          ),
                          IconButton(onPressed: _fullscreen, icon: const Icon(Icons.fullscreen_rounded, color: Colors.white, size: 32)),
                        ]),
                      ]),
                    ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  /// شعار قناة بلا إطار (يتّسع للشعارات العريضة)؛ وعند الغياب أو الفشل بلاطة الحروف.
  Widget _logo(Map<String, dynamic> ch) {
    final name = '${ch['name']}';
    final u = '${ch['logo_url'] ?? ''}'.trim();
    Widget fallback() => Center(child: ChannelLogo(name: name, url: null, size: 44));
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(u)) return fallback();
    return HaCachedImage(
      u,
      fit: BoxFit.contain,
      cacheWidth: 200,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, __, ___) => fallback(),
    );
  }

  Widget _bouquets() {
    final b = <String>[_mine, ...widget.bouquets];
    return Container(
      color: kBg,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        itemCount: b.length,
        itemBuilder: (_, i) {
          final name = b[i];
          final on = name == _cat && _q.isEmpty;
          final isMine = name == _mine;
          final first = isMine ? <String, dynamic>{} : widget.channels.firstWhere((c) => '${c['category'] ?? 'عامة'}' == name, orElse: () => <String, dynamic>{});
          final bouquetLogo = (widget.bouquetLogos[name] ?? '').trim();
          return Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() {
                _cat = name;
                _q = '';
                _searching = false;
              }),
              child: Container(
                decoration: BoxDecoration(color: on ? kSurfaceHi : null, borderRadius: BorderRadius.circular(12)),
                padding: const EdgeInsets.fromLTRB(8, 10, 6, 10),
                child: Row(children: [
                  if (isMine)
                    Container(
                      width: 36,
                      height: 36,
                      decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [Color(0xFF8A3BFF), Color(0xFFFF3DD0)])),
                      child: const Icon(Icons.bookmark_rounded, color: Colors.white, size: 22),
                    )
                  else
                    ClipOval(
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: bouquetLogo.startsWith('http://') || bouquetLogo.startsWith('https://')
                            ? HaCachedImage(
                          bouquetLogo,
                          key: ValueKey('bouquet-$name-$bouquetLogo'),
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => ChannelLogo(name: name, url: first['logo_url'] as String?, size: 36),
                        )
                            : ChannelLogo(name: name, url: first['logo_url'] as String?, size: 36),
                      ),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        name,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: on ? FontWeight.w800 : FontWeight.w600),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _channelList() {
    final list = _list;
    return Container(
      color: kPanel,
      child: Column(children: [
        if (_searching)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
            child: TextField(
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              cursorColor: kRed,
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(
                hintText: tr('ابحث عن قناة…'),
                hintStyle: const TextStyle(color: kGrey),
                isDense: true,
                filled: true,
                fillColor: Colors.white10,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ),
        Expanded(
          child: list.isEmpty
              ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _cat == _mine && _q.isEmpty ? tr('قائمتك فارغة.\nاضغط على القلب في المشغّل، أو اضغط مطولاً على أي قناة لإضافتها.') : tr('لا توجد قنوات'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: kGrey, height: 1.7),
              ),
            ),
          )
              : ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
            itemCount: list.length,
            itemBuilder: (_, i) {
              final ch = list[i];
              final on = _cur != null && '${_cur!['id']}' == '${ch['id']}';
              return Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _start(ch),
                  onLongPress: () => widget.onFav(ch),
                  child: Container(
                    decoration: BoxDecoration(color: on ? kSurfaceHi : null, borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
                    child: Row(children: [
                      SizedBox(width: 68, height: 48, child: _logo(ch)),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text('${ch['name']}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: on ? FontWeight.w800 : FontWeight.w600)),
                      ),
                      if (widget.favs.contains('${ch['id']}')) const Icon(Icons.star_rounded, color: Color(0xFFFFC857), size: 18),
                      if (on) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.graphic_eq_rounded, color: kRed, size: 22)),
                    ]),
                  ),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.channels.isEmpty) {
      return  Center(child: Text(tr('لا توجد قنوات بعد'), style: TextStyle(color: kGrey)));
    }
    // التصميم المطلوب: الباقات يساراً والقنوات يميناً، فنثبّت اتجاه هذه الصفحة LTR
    return Directionality(
      textDirection: TextDirection.ltr,
      child: LayoutBuilder(builder: (context, box) {
        return Column(children: [
          _player(),
          Expanded(
            child: Row(children: [
              SizedBox(width: box.maxWidth * .38, child: _bouquets()),
              Expanded(child: _channelList()),
            ]),
          ),
        ]);
      }),
    );
  }
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(color: kLive, borderRadius: BorderRadius.circular(4)),
    child:  Text(tr('مباشر'), style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)),
  );
}

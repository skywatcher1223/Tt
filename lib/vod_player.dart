// vod_player.dart — مشغّل الأفلام والمسلسلات (مستقل عن مشغّل القنوات).
// مضمَّن أعلى صفحة التفاصيل (16:9)، وعند التكبير يصير أفقياً بملء الشاشة:
// أعلى: رجوع + العنوان + قفل/تصغير/جودة، وسط: ‎-10 | إيقاف | ‎+10، أسفل: الوقت والشريط ثم نسبة العرض/السرعة/الترجمة والصوت.
import 'floating_player.dart';
import 'pip_service.dart';
import 'net_info.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'error_reporter.dart';
import 'ha_service.dart';
import 'hls_variants.dart';
import 'player_page.dart' show SubsSheet;
import 'security_service.dart';
import 'sources/moviebox_source.dart';
import 'sources/sflix_source.dart';
import 'subtitle_utils.dart';
import 'theme.dart';
import 'url_scrub.dart';
import 'watch_progress.dart';
import 'l10n.dart';

const _kThumb = Color(0xFFFF1F3D);

/// صفحة كاملة بملء الشاشة (تابع المشاهدة، التنزيلات): تدخل الوضع الأفقي مباشرة.
class VodPlayerPage extends StatelessWidget {
  const VodPlayerPage({super.key, required this.channels, required this.index});

  final List<Map<String, dynamic>> channels;
  final int index;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: SizedBox.expand(child: VodPlayer(channels: channels, index: index, standalone: true)),
      );
}

class VodPlayer extends StatefulWidget {
  const VodPlayer({super.key, required this.channels, required this.index, this.standalone = false, this.onFullChanged, this.onIndexChanged});

  /// الأعمال (حلقات المسلسل أو فيلم واحد) والعنصر الحالي.
  final List<Map<String, dynamic>> channels;
  final int index;

  /// صفحة مستقلة: تبدأ بملء الشاشة، وزر التصغير يغلق الصفحة.
  final bool standalone;
  final ValueChanged<bool>? onFullChanged;
  final ValueChanged<int>? onIndexChanged;

  @override
  State<VodPlayer> createState() => VodPlayerState();
}

class VodPlayerState extends State<VodPlayer> {
  late int _i = widget.index;
  VideoPlayerController? _c;
  HaHeartbeat? _hb;
  Timer? _hideTimer;
  Timer? _netTimer; // يراقب تحوّل الشبكة من Wi‑Fi إلى بيانات الهاتف أثناء التشغيل
  bool _mobilePrompt = false; // تنبيه بيانات الهاتف ظاهر فوق الفيديو
  Timer? _saveTimer;
  final GlobalKey _frameKey = GlobalKey(); // لالتقاط آخر لقطة للفيديو
  bool _capturing = false;
  List<String> _urls = <String>[];
  int _u = 0;
  int _gen = 0; // رقم المحاولة: يتجاهل نتائج المحاولات القديمة
  bool _loading = true;
  bool _failed = false;
  final Set<String> _bad = <String>{}; // بصمات السيرفرات التي فشلت لهذا العمل
  String _badFor = '';
  bool _controls = true;
  bool _full = false;
  bool _locked = false;
  bool _panel = false; // لوحة الترجمة والصوت
  bool _ending = false;
  bool _showNext = false; // عدّاد الحلقة التالية ظاهر
  bool _nextCancelled = false; // ألغاه المستخدم لهذه الحلقة
  String? _status;
  int _fit = 0; // 0 ملاءمة، 1 ملء، 2 تمديد
  double _speed = 1.0;
  String _prefSubLang = ''; // لغة الترجمة المفضلة (تُطبَّق تلقائياً)
  double? _drag; // موضع السحب على الشريط (ms)
  double _subScale = 1.0; // حجم الترجمة (محفوظ)
  Timer? _wd; // مراقب التعليق: تخزين مؤقت طويل ← الرابط التالي
  DateTime? _bufSince;

  // الترجمة
  String? _subSrt;
  String? _subLabel;
  String _subFor = '';
  int _subDelayMs = 0;
  String? _subBusy; // لغة قيد التحميل
  String? _subNote;
  // الجودة (HLS)
  List<HlsVariant> _variants = <HlsVariant>[];
  String? _masterUrl;
  String? _qualityLabel;
  // مسارات الصوت
  List<dynamic> _audioTracks = <dynamic>[];

  static const _subLangs = <String, String>{'ar': 'العربية', 'en': 'English', 'es': 'Español', 'fr': 'Français', 'tr': 'Türkçe'};

  Map<String, dynamic> get _ch => widget.channels[_i];
  bool get isFull => _full;
  bool get _multi => widget.channels.length > 1;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    _netTimer = Timer.periodic(const Duration(seconds: 4), (_) => _checkNet());
    FloatingPlayer.I.close(); // يُغلق بث القنوات العائم كي لا يعمل بثّان معاً
    if (widget.standalone) {
      _full = true;
      SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _loadPrefs();
      if (mounted) _open();
    });
  }

  // ---------------------------------------------------------------- التفضيلات المحفوظة
  Future<void> _loadPrefs() async {
    try {
      final p = await SharedPreferences.getInstance();
      _speed = p.getDouble('vp_speed') ?? 1.0;
      _fit = (p.getInt('vp_fit') ?? 0).clamp(0, 2).toInt();
      final l = p.getString('vp_sub_lang') ?? '';
      _prefSubLang = _subLangs.containsKey(l) ? l : '';
      _subScale = (p.getDouble('vp_sub_scale') ?? 1.0).clamp(0.7, 2.0).toDouble();
    } catch (_) {}
  }

  Future<void> _savePref(String k, Object v) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (v is double) {
        await p.setDouble(k, v);
      } else if (v is int) {
        await p.setInt(k, v);
      } else if (v is String) {
        await p.setString(k, v);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _savePos();
    _gen++;
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    _netTimer?.cancel();
    _wd?.cancel();
    _hb?.stop();
    _c?.removeListener(_onVideo);
    _c?.dispose();
    PipService.setReady(false);
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  // ---------------------------------------------------------------- واجهة عامة للأب
  /// يشغّل عنصراً آخر من القائمة (حلقة اختارها المستخدم).
  void playIndex(int i) {
    if (i < 0 || i >= widget.channels.length) return;
    _savePos();
    _i = i;
    widget.onIndexChanged?.call(_i);
    _open();
  }

  void exitFull() => _leaveFull();

  // ---------------------------------------------------------------- فتح وتشغيل
  Future<void> _open({String? preferUrl, bool keepQuality = false}) async {
    final why = await SecurityService.evaluate();
    if (why != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(why)));
        Navigator.of(context).pop();
      }
      return;
    }
    // تشغيل مستقل (متابعة المشاهدة/التنزيلات): لا صفحة تفاصيل سبقته، فنسأل هنا على بيانات الهاتف.
    if (widget.standalone && !_mobilePrompt && !'${_ch['local_path'] ?? ''}'.startsWith('/') && await NetInfo.needsMobileConfirm()) {
      if (mounted) setState(() { _mobilePrompt = true; _loading = false; });
      return;
    }
    final gen = ++_gen;
    String? remembered;
    if (preferUrl == null) {
      try {
        remembered = (await SharedPreferences.getInstance()).getString('srv_${_ch['id']}');
      } catch (_) {}
      if (!mounted || gen != _gen) return;
    }
    if (HaService.urlsOf(_ch).isEmpty) {
      try {
        await HaService.ensurePlayable(_ch);
      } on SessionExpired {
        return;
      } catch (_) {}
      if (!mounted || gen != _gen) return;
    }
    if (_badFor != '${_ch['id']}') {
      _bad.clear();
      _badFor = '${_ch['id']}';
    }
    _ending = false;
    _nextCancelled = false;
    _showNext = false;
    _saveTimer?.cancel();
    _wd?.cancel();
    _bufSince = null;
    _hb?.stop();
    _hb = null;
    final old = _c;
    _c = null;
    old?.removeListener(_onVideo);
    setState(() {
      _loading = true;
      _failed = false;
      _status = null;
      _urls = HaService.urlsOf(_ch);
      if (preferUrl != null && preferUrl.isNotEmpty) {
        final k = _urls.indexOf(preferUrl);
        if (k > 0) {
          _urls.insert(0, _urls.removeAt(k));
        } else if (k < 0) {
          _urls.insert(0, preferUrl);
        }
      } else if (remembered != null && remembered.isNotEmpty) {
        final k = _urls.indexWhere((u) => UrlScrub.fp(u) == remembered);
        if (k > 0) _urls.insert(0, _urls.removeAt(k));
      }
      final lp = '${_ch['local_path'] ?? ''}';
      if (lp.isNotEmpty && File(lp).existsSync()) _urls.insert(0, Uri.file(lp).toString());
      if (!keepQuality) {
        _variants = <HlsVariant>[];
        _masterUrl = null;
        _qualityLabel = null;
      }
      _u = 0;
      _audioTracks = <dynamic>[];
      if (_subFor != '${_ch['id']}') {
        _subSrt = null;
        _subLabel = null;
        _subDelayMs = 0;
      }
    });
    await old?.dispose();
    await _tryPlay(gen);
  }

  Future<void> _tryPlay(int gen) async {
    while (_u < _urls.length) {
      VideoPlayerController? c;
      try {
        final src = parseStreamSource(_urls[_u], _ch);
        final uri = Uri.parse(src.url);
        c = await initStream(uri, const Duration(seconds: 20), headers: src.headers);
        if (!mounted || gen != _gen) {
          await c.dispose();
          return;
        }
        final saved = await WatchProgress.position(_ch['id']); // استئناف من آخر موضع
        final dur = c.value.duration.inMilliseconds;
        if (saved > 30000 && dur > 0 && saved < dur - 90000) await c.seekTo(Duration(milliseconds: saved));
        if (!mounted || gen != _gen) {
          await c.dispose();
          return;
        }
        if (_subSrt != null) {
          try {
            await c.setClosedCaptionFile(Future<ClosedCaptionFile>.value(SubRipCaptionFile(_subSrt!)));
            c.setCaptionOffset(Duration(milliseconds: -_subDelayMs));
          } catch (_) {}
        }
        if (_speed != 1.0) {
          try {
            await c.setPlaybackSpeed(_speed);
          } catch (_) {}
        }
        c.addListener(_onVideo);
        if (!_mobilePrompt) await c.play(); // لا يبدأ الصوت خلف تنبيه بيانات الهاتف
        PipService.setReady(true);
        setState(() {
          _c = c;
          _loading = false;
          _failed = false;
          _status = null;
        });
        _loadAudioTracks(c);
        _loadVariants(_urls[_u]);
        _hb = HaHeartbeat('${_ch['name']}')..start();
        _saveTimer?.cancel(); // عند التبديل لرابط آخر لا نترك مؤقتاً قديماً يعمل
        _saveTimer = Timer.periodic(const Duration(seconds: 6), (_) => _savePos());
        _startWatchdog();
        _bump();
        if (_subSrt == null && _prefSubLang.isNotEmpty) _pickSubLang(_prefSubLang, auto: true); // لغتك المفضلة
        return;
      } catch (_) {
        await c?.dispose();
        if (!mounted || gen != _gen) return;
        if (_u < _urls.length) _bad.add(UrlScrub.fp(_urls[_u]));
        _u++;
        if (_u < _urls.length) setState(() => _status = trp('جارٍ تجربة الرابط الاحتياطي {a} من {b}…', {'a': _u + 1, 'b': _urls.length}));
      }
    }
    if (mounted && gen == _gen) {
      setState(() {
        _loading = false;
        _failed = true;
      });
      _reportPlayback();
    }
  }

  void _reportPlayback() {
    final hosts = _urls.map((u) => Uri.tryParse(u)?.host ?? '').where((h) => h.isNotEmpty).toSet().join(', ');
    ErrorReporter.report('player', 'تعذّر تشغيل المحتوى', context: <String, dynamic>{
      'name': '${_ch['name']}',
      'kind': '${_ch['kind'] ?? 'movie'}',
      'hosts': hosts,
      'links': '${_urls.length}',
    });
  }

  void _onVideo() {
    final c = _c;
    if (c == null) return;
    // آخر 12 ثانية من حلقة لها تالية: نعرض عدّاداً ثم ننتقل تلقائياً ما لم يُلغِ المستخدم.
    final hasNext = _ch['kind'] == 'episode' && _i < widget.channels.length - 1;
    if (hasNext && c.value.isInitialized && c.value.duration.inSeconds > 60) {
      final rem = c.value.duration - c.value.position;
      final show = !_nextCancelled && rem <= const Duration(seconds: 12) && rem > Duration.zero;
      if (show != _showNext && mounted) setState(() => _showNext = show);
      if (!_ending && !_nextCancelled && rem <= const Duration(seconds: 1)) {
        _ending = true;
        _go(1);
        return;
      }
    }
    if (!c.value.hasError || _loading || _failed) return;
    _failover(c);
  }

  /// ينتقل للرابط التالي (أو يعرض الخطأ إن لم يبقَ رابط). savePos: يحفظ الموضع ليُستأنف على الرابط الجديد.
  void _failover(VideoPlayerController c, {bool savePos = false}) {
    if (savePos) _savePos();
    c.removeListener(_onVideo);
    _c = null;
    _hb?.stop();
    _wd?.cancel();
    _bufSince = null;
    final gen = ++_gen;
    if (_u < _urls.length) _bad.add(UrlScrub.fp(_urls[_u]));
    if (_u + 1 < _urls.length) {
      _u++;
      setState(() {
        _loading = true;
        _status = trp('انقطع البث، جارٍ تجربة الرابط {a} من {b}…', {'a': _u + 1, 'b': _urls.length});
      });
      c.dispose();
      _tryPlay(gen);
    } else {
      setState(() => _failed = true);
      c.dispose();
      _reportPlayback();
    }
  }

  /// إن بقي التشغيل في «تخزين مؤقت» أكثر من 25 ثانية وتوجد روابط بديلة ننتقل لها تلقائياً.
  void _startWatchdog() {
    _wd?.cancel();
    _bufSince = null;
    _wd = Timer.periodic(const Duration(seconds: 4), (_) {
      final c = _c;
      if (!mounted || c == null || !c.value.isInitialized || _loading || _failed) return;
      if (c.value.isBuffering) {
        _bufSince ??= DateTime.now();
        if (DateTime.now().difference(_bufSince!) >= const Duration(seconds: 25) && _u + 1 < _urls.length) _failover(c, savePos: true);
      } else {
        _bufSince = null;
      }
    });
  }

  bool get _isLocalFile => _urls.isNotEmpty && _u < _urls.length && _urls[_u].startsWith('file:');

  /// تغيّر الاتصال إلى بيانات الهاتف أثناء الاستخدام: نوقف الفيديو ونسأل (إن لم يوافق المستخدم سابقاً).
  Future<void> _checkNet() async {
    if (!mounted || _mobilePrompt || _isLocalFile) return;
    if (!await NetInfo.needsMobileConfirm() || !mounted || _mobilePrompt) return;
    try {
      await _c?.pause();
    } catch (_) {}
    if (mounted) setState(() => _mobilePrompt = true);
  }

  Future<void> _mobileContinue() async {
    await NetInfo.setMobileApproved(true);
    if (!mounted) return;
    setState(() => _mobilePrompt = false);
    final c = _c;
    if (c != null && c.value.isInitialized) {
      await c.play();
    } else {
      _open();
    }
  }

  void _mobileStop() {
    setState(() => _mobilePrompt = false);
    _back();
  }

  Widget _mobileOverlay() => Positioned.fill(
        child: ColoredBox(
          color: Colors.black.withValues(alpha: .78),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  width: 300,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.signal_cellular_alt_rounded, color: Colors.white, size: 36),
                    const SizedBox(height: 10),
                    Text(tr('تشغيل الفيديو باستخدام بيانات الهاتف'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800, height: 1.3)),
                    const SizedBox(height: 6),
                    Text(tr('قد يستهلك الفيديو كمية كبيرة من باقة الإنترنت.'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                    const SizedBox(height: 16),
                    SizedBox(width: double.infinity, height: 48, child: FilledButton(onPressed: _mobileContinue, child: Text(tr('متابعة')))),
                    const SizedBox(height: 8),
                    TextButton(onPressed: _mobileStop, child: Text(tr('إلغاء'), style: const TextStyle(color: Colors.white70))),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );

  void _savePos() {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;
    final dur = c.value.duration.inMilliseconds;
    if (dur <= 0) return;
    _captureFrame(c.value.position.inMilliseconds, dur);
    WatchProgress.save(_ch, c.value.position.inMilliseconds, dur);
  }

  /// يلتقط الإطار الظاهر الآن ويحفظه كصورة لبطاقة «تابع المشاهدة» (يتجاهل اللقطات السوداء).
  Future<void> _captureFrame(int posMs, int durMs) async {
    if (_capturing || posMs < 30000 || posMs > durMs - 90000) return;
    final ro = _frameKey.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary || !ro.hasSize || ro.size.isEmpty) return;
    _capturing = true;
    final id = _ch['id'];
    try {
      final img = await ro.toImage(pixelRatio: (480 / ro.size.width).clamp(0.1, 1.0).toDouble());
      try {
        final raw = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (raw == null) return;
        var sum = 0, n = 0;
        for (var i = 0; i + 3 < raw.lengthInBytes; i += 4 * 97) {
          sum += raw.getUint8(i) + raw.getUint8(i + 1) + raw.getUint8(i + 2);
          n++;
        }
        if (n == 0 || sum / (n * 3) < 6) return; // إطار أسود (فيديو لم يُرسم بعد أو التقاط غير مدعوم)
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        if (png != null) await WatchProgress.saveThumb(id, png.buffer.asUint8List());
      } finally {
        img.dispose();
      }
    } catch (_) {
      // اللقطة تحسين؛ فشلها لا يؤثر على التشغيل
    } finally {
      _capturing = false;
    }
  }

  void _go(int delta) {
    final n = widget.channels.length;
    if (n < 2) return;
    _savePos();
    _i = (_i + delta + n) % n;
    widget.onIndexChanged?.call(_i);
    _open();
  }

  // ---------------------------------------------------------------- التحكم
  void _bump() {
    _hideTimer?.cancel();
    setState(() => _controls = true);
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && (_c?.value.isPlaying ?? false) && !_panel) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    if (_panel) {
      setState(() => _panel = false);
      return;
    }
    if (_controls) {
      setState(() => _controls = false);
    } else {
      _bump();
    }
  }

  void _togglePlay() {
    final c = _c;
    if (c == null) return;
    c.value.isPlaying ? c.pause() : c.play();
    _bump();
  }

  void _seekBy(int sec) {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;
    final max = c.value.duration;
    var p = c.value.position + Duration(seconds: sec);
    if (p < Duration.zero) p = Duration.zero;
    if (p > max) p = max;
    c.seekTo(p);
    _bump();
  }

  void _setFull(bool f) {
    if (_full == f) return;
    _full = f;
    if (f) {
      SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    setState(() {});
    widget.onFullChanged?.call(f);
  }

  void _leaveFull() {
    if (_panel) {
      setState(() => _panel = false);
      return;
    }
    if (widget.standalone) {
      Navigator.of(context).maybePop();
    } else {
      _setFull(false);
    }
  }

  void _back() {
    // زر الرجوع في الهاتف يغلق المشغّل ويعود للصفحة السابقة؛ زر التصغير المرئي
    // يبقى مسؤولاً عن الرجوع من ملء الشاشة إلى الوضع المضمّن.
    Navigator.of(context).maybePop();
  }

  void _cycleFit() {
    // تغيير نسبة العرض بصمت حتى لا تظهر أي نافذة فوق الفيديو.
    setState(() => _fit = (_fit + 1) % 3);
    _savePref('vp_fit', _fit);
    _bump();
  }

  Future<void> _pickSpeed() async {
    const speeds = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    final v = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: kCardDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
             Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 8),
              child: Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('سرعة التشغيل'), style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
            ),
            for (final s in speeds)
              ListTile(
                leading: Icon(_speed == s ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: kMagenta),
                title: Text(s == 1.0 ? tr('عادي') : '${s}x', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                onTap: () => Navigator.of(ctx).pop(s),
              ),
          ]),
        ),
      ),
    );
    if (v == null || !mounted) return;
    try {
      await _c?.setPlaybackSpeed(v);
    } catch (_) {}
    if (mounted) setState(() => _speed = v);
    _savePref('vp_speed', v);
  }

  // ---------------------------------------------------------------- الصوت
  Future<void> _loadAudioTracks(VideoPlayerController c) async {
    try {
      final raw = await (c as dynamic).getAudioTracks();
      if (!mounted || _c != c) return;
      setState(() => _audioTracks = List<dynamic>.of(raw as List));
    } catch (_) {
      // إصدار video_player لا يدعم مسارات الصوت
    }
  }

  static const _langNames = <String, String>{
    'ar': 'العربية', 'ara': 'العربية', 'en': 'English', 'eng': 'English', 'fr': 'Français', 'fra': 'Français', 'fre': 'Français',
    'tr': 'Türkçe', 'tur': 'Türkçe', 'es': 'Español', 'spa': 'Español', 'de': 'Deutsch', 'ger': 'Deutsch', 'deu': 'Deutsch',
    'it': 'Italian', 'ita': 'Italian', 'ru': 'Русский', 'rus': 'Русский', 'hi': 'हिन्दी', 'fa': 'فارسی', 'ur': 'اردو',
  };

  String _trackLabel(dynamic t, int i) {
    String g(dynamic Function() f) {
      try {
        final v = f();
        return v == null ? '' : '$v'.trim();
      } catch (_) {
        return '';
      }
    }

    final lang = g(() => t.language).toLowerCase(), label = g(() => t.label);
    final name = _langNames[lang] ?? (lang.isNotEmpty && lang != 'und' ? lang : '');
    if (name.isNotEmpty && label.isNotEmpty && !label.toLowerCase().contains(name.toLowerCase())) return '$name — $label';
    return name.isNotEmpty ? name : (label.isNotEmpty ? label : trp('المسار {n}', {'n': i + 1}));
  }

  bool _trackSelected(dynamic t) {
    try {
      return t.isSelected == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _selectAudio(int idx) async {
    final c = _c;
    if (c == null || idx >= _audioTracks.length) return;
    final t = _audioTracks[idx];
    var ok = false;
    try {
      await (c as dynamic).selectAudioTrack(t);
      ok = true;
    } catch (_) {
      try {
        await (c as dynamic).selectAudioTrack((t as dynamic).id);
        ok = true;
      } catch (_) {}
    }
    if (!mounted) return;
    if (ok) {
      _loadAudioTracks(c);
    } else {
      ScaffoldMessenger.of(context).showSnackBar( SnackBar(content: Text(tr('تعذّر تغيير المسار الصوتي'))));
    }
  }

  // ---------------------------------------------------------------- الجودة والمصادر
  Future<void> _loadVariants(String url) async {
    if (Uri.parse(url).scheme == 'file') return;
    if (_masterUrl != null && (url == _masterUrl || _variants.any((v) => v.url == url))) return;
    final v = await HlsVariants.fetch(url);
    if (!mounted || _urls.isEmpty || _urls[_u] != url) return;
    setState(() {
      _variants = v.length > 1 ? v : <HlsVariant>[];
      if (_variants.isNotEmpty) _masterUrl = url;
    });
  }

  Future<void> _openQuality() async {
    if (_variants.length < 2 || _masterUrl == null) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: kCardDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
             Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 8),
              child: Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('جودة التشغيل'), style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
            ),
            ListTile(
              leading: Icon(_qualityLabel == null ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: kMagenta),
              title:  Text(tr('تلقائي'), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              onTap: () => Navigator.of(ctx).pop(''),
            ),
            for (final v in _variants)
              ListTile(
                leading: Icon(_qualityLabel == v.label ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: kMagenta),
                title: Text(v.label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                onTap: () => Navigator.of(ctx).pop(v.url),
              ),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    _savePos();
    if (picked.isEmpty) {
      setState(() => _qualityLabel = null);
      _open(preferUrl: _masterUrl, keepQuality: true);
    } else {
      setState(() => _qualityLabel = _variants.firstWhere((v) => v.url == picked).label);
      _open(preferUrl: picked, keepQuality: true);
    }
  }

  Future<void> _openServers() async {
    final srcs = HaService.urlsOf(_ch);
    if (srcs.length < 2) return;
    final cur = _masterUrl ?? (_urls.isEmpty ? '' : _urls[_u]);
    final labels = _ch['src_labels'] is Map ? _ch['src_labels'] as Map : const {};
    String qOf(String u) {
      final raw = '${labels[UrlScrub.fp(u)] ?? ''}'.trim();
      // أخفِ أسماء المصادر القديمة المحفوظة في البيانات؛ اسم السيرفر لا يظهر.
      final quality = raw.replaceAll(RegExp(r'^(Cinemana|Vodu|Dawwirli|MovieBox|Server)\s*([•·-]\s*)?', caseSensitive: false), '').trim();
      return quality;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: kCardDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
             Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 8),
              child: Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('السيرفرات'), style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
            ),
            ListTile(
              leading: const Icon(Icons.auto_mode_rounded, color: kMagenta),
              title:  Text(tr('تلقائي'), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              onTap: () => Navigator.of(ctx).pop(''),
            ),
            for (var i = 0; i < srcs.length; i++)
              ListTile(
                leading: Icon(srcs[i] == cur ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: kMagenta),
                title: Text(
                  qOf(srcs[i]).isEmpty
                      ? trp('السيرفر {n}', {'n': i + 1})
                      : '${trp('السيرفر {n}', {'n': i + 1})} · ${qOf(srcs[i])}',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
                subtitle: _bad.contains(UrlScrub.fp(srcs[i])) ? Text(tr('تعذّر تشغيله، يمكنك إعادة المحاولة'), style: const TextStyle(color: Color(0xFFFF8FA3), fontSize: 12)) : null,
                onTap: () => Navigator.of(ctx).pop(srcs[i]),
              ),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final prefs = await SharedPreferences.getInstance();
    if (picked.isEmpty) {
      await prefs.remove('srv_${_ch['id']}');
      _savePos();
      _open();
      return;
    }
    if (picked == cur) return;
    await prefs.setString('srv_${_ch['id']}', UrlScrub.fp(picked));
    _savePos();
    _open(preferUrl: picked);
  }

  // ---------------------------------------------------------------- الترجمة
  Future<void> _applySub(String raw, String label) async {
    final c = _c;
    if (c == null) return;
    final srt = SubUtils.toSrt(raw); // يقبل SRT / VTT / ASS / SSA
    if (srt.isEmpty) {
      if (mounted) setState(() => _subNote = tr('تعذّر تحميل هذه الترجمة، جرّب غيرها'));
      return;
    }
    await c.setClosedCaptionFile(Future<ClosedCaptionFile>.value(SubRipCaptionFile(srt)));
    c.setCaptionOffset(Duration(milliseconds: -_subDelayMs));
    if (!mounted) return;
    setState(() {
      _subSrt = srt;
      _subLabel = label;
      _subFor = '${_ch['id']}';
    });
  }

  Future<void> _subsOff() async {
    _prefSubLang = ''; // اختار «بدون ترجمة»: لا نطبّق ترجمة تلقائياً بعد الآن
    _savePref('vp_sub_lang', '');
    try {
      await _c?.setClosedCaptionFile(null);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _subSrt = null;
        _subLabel = null;
        _subNote = null;
      });
    }
  }

  Future<void> _setDelay(int ms) async {
    _subDelayMs = ms;
    try {
      _c?.setCaptionOffset(Duration(milliseconds: -ms));
    } catch (_) {}
    if (mounted) setState(() {});
  }

  bool _isLangActive(String lang) => _subSrt != null && (_subLabel ?? '').startsWith(_subLangs[lang] ?? '\u0000');

  /// اختيار لغة: نبحث ونطبّق أفضل ترجمة بهذه اللغة مباشرة.
  /// auto=true: تطبيق اللغة المفضلة عند بدء العمل (صامت عند الفشل).
  Future<void> _pickSubLang(String lang, {bool auto = false}) async {
    if (_subBusy != null) return;
    final id = '${_ch['id']}';
    setState(() {
      _subBusy = lang;
      if (!auto) _subNote = null;
    });
    try {
      // ترجمات SFlix من المصدر نفسه (الحلقة أو الفيلم أو مرجع SFlix داخل عمل مدموج).
      String sflixId = SflixSource.owns(id) ? id : '';
      if (sflixId.isEmpty && _ch['_source_refs'] is List) {
        for (final r in _ch['_source_refs'] as List) {
          if (r is Map && '${r['source']}' == 'e' && '${r['id']}'.isNotEmpty) {
            sflixId = '${r['id']}';
            break;
          }
        }
      }
      if (sflixId.isNotEmpty && !MovieBoxSource.owns(id)) {
        String? scu;
        try {
          scu = await SflixSource.captionUrl(sflixId, lang);
        } catch (_) {}
        if (scu != null) {
          final raw = await SubUtils.fetch(scu, headers: SflixSource.captionHeaders);
          if (!mounted || '${_ch['id']}' != id) return;
          await _applySub(raw, '${_subLangs[lang]} · ${tr('من المصدر')}');
          if (!auto) {
            _prefSubLang = lang;
            _savePref('vp_sub_lang', lang);
          }
          return;
        }
        // لا ترجمة من SFlix لهذه اللغة: نتابع إلى مزوّدات الترجمة العادية أدناه.
      }
      if (MovieBoxSource.owns(id)) {
        final cu = await MovieBoxSource.captionUrl(id, lang);
        if (cu == null) {
          if (mounted && !auto) setState(() => _subNote = trp('لا توجد ترجمة {l} لهذا العمل', {'l': _subLangs[lang]}));
          return;
        }
        final raw = await SubUtils.fetch(cu);
        if (!mounted || '${_ch['id']}' != id) return;
        await _applySub(raw, '${_subLangs[lang]} · ${tr('من المصدر')}');
        if (!auto) {
          _prefSubLang = lang;
          _savePref('vp_sub_lang', lang);
        }
        return;
      }
      final isEp = _ch['kind'] == 'episode';
      final j = await HaService.subsSearch(
        isEp ? _ch['series_row_id'] : _ch['id'],
        season: int.tryParse('${_ch['season'] ?? 0}') ?? 0,
        episode: isEp ? (int.tryParse('${_ch['episode_num'] ?? 0}') ?? 0) : 0,
        lang: lang,
      );
      final items = (j['items'] is List ? j['items'] as List : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).where((e) => '${e['lang']}' == lang).toList();
      if (items.isEmpty) {
        if (mounted && !auto) setState(() => _subNote = trp('لا توجد ترجمة {l} لهذا العمل', {'l': _subLangs[lang]}));
        return;
      }
      final it = items.first;
      final srt = await HaService.subsFile('${it['provider']}', '${it['ref']}', '${it['lang']}');
      if (!mounted || '${_ch['id']}' != id) return; // انتقل المستخدم لحلقة أخرى أثناء التحميل
      await _applySub(srt, '${_subLangs[lang]} · ${it['provider']}');
      if (!auto) {
        _prefSubLang = lang;
        _savePref('vp_sub_lang', lang);
      }
    } catch (e) {
      if (mounted && !auto) setState(() => _subNote = e is HaException ? e.message : tr('تعذّر تحميل الترجمة، جرّب لغة أخرى'));
    } finally {
      if (mounted) setState(() => _subBusy = null);
    }
  }

  /// قائمة كل الترجمات المتاحة (اختيار يدوي).
  Future<void> _openSubsSheet() async {
    final isEp = _ch['kind'] == 'episode';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kCardDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SubsSheet(
        itemId: isEp ? _ch['series_row_id'] : _ch['id'],
        season: int.tryParse('${_ch['season'] ?? 0}') ?? 0,
        episode: isEp ? (int.tryParse('${_ch['episode_num'] ?? 0}') ?? 0) : 0,
        activeLabel: _subLabel,
        delayMs: _subDelayMs,
        onPick: _applySub,
        onOff: _subsOff,
        onDelay: _setDelay,
      ),
    );
  }

  /// مزامنة الترجمة: تقديم/تأخير بخطوة نصف ثانية.
  Future<void> _openSync() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          String fmt(int ms) => '${ms >= 0 ? '+' : '-'}${(ms.abs() / 1000).toStringAsFixed(1)} ${tr('ث')}';
          Future<void> step(int d) async {
            await _setDelay(_subDelayMs + d);
            setD(() {});
          }

          return AlertDialog(
            backgroundColor: const Color(0xFF1E1E1E),
            title:  Text(tr('مزامنة الترجمة'), style: TextStyle(color: Colors.white)),
            content: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
              IconButton(onPressed: () => step(-500), icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.white70, size: 34)),
              const SizedBox(width: 8),
              Text(fmt(_subDelayMs), style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              IconButton(onPressed: () => step(500), icon: const Icon(Icons.add_circle_outline_rounded, color: Colors.white70, size: 34)),
            ]),
            actions: [
              TextButton(onPressed: () => step(-_subDelayMs), child:  Text(tr('إعادة ضبط'))),
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child:  Text(tr('تم'))),
            ],
          );
        },
      ),
    );
  }

  /// حجم الترجمة (70%–200%) ويُحفظ للمرات القادمة.
  Future<void> _openSubSize() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          void set(double v) {
            if (v < 0.7) v = 0.7;
            if (v > 2.0) v = 2.0;
            setState(() => _subScale = double.parse(v.toStringAsFixed(1)));
            _savePref('vp_sub_scale', _subScale);
            setD(() {});
          }

          return AlertDialog(
            backgroundColor: const Color(0xFF1E1E1E),
            title: Text(tr('حجم الترجمة'), style: const TextStyle(color: Colors.white)),
            content: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
              IconButton(onPressed: () => set(_subScale - 0.1), icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.white70, size: 34)),
              const SizedBox(width: 8),
              Text('${(_subScale * 100).round()}%', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              IconButton(onPressed: () => set(_subScale + 0.1), icon: const Icon(Icons.add_circle_outline_rounded, color: Colors.white70, size: 34)),
            ]),
            actions: [
              TextButton(onPressed: () => set(1.0), child: Text(tr('إعادة ضبط'))),
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(tr('تم'))),
            ],
          );
        },
      ),
    );
  }

  /// ريموت Android TV: موافق = تشغيل/إيقاف، يمين/يسار = ±10 ث، أعلى = إظهار الأزرار، أسفل = لوحة الترجمة والصوت.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (_panel || _locked || _c == null) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter || k == LogicalKeyboardKey.mediaPlayPause) {
      if (e is KeyDownEvent) {
        _togglePlay();
        _bump();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind) {
      _seekBy(-10);
      _bump();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(10);
      _bump();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      _bump();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      if (_controls) {
        _openPanel();
      } else {
        _bump();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _openPanel() {
    if (!_full) _setFull(true); // اللوحة تحتاج مساحة أفقية
    _hideTimer?.cancel();
    setState(() {
      _panel = true;
      _controls = false;
    });
  }

  // ---------------------------------------------------------------- الواجهة
  String _title() {
    final s = '${_ch['series_name'] ?? ''}';
    if (_ch['kind'] == 'episode' && s.isNotEmpty) return '$s — ${trp('م{s} ح{e}', {'s': _ch['season'], 'e': _ch['episode_num']})}';
    return '${_ch['name']}';
  }

  String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    return h > 0 ? '${two(h)}:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    final raw = _c;
    final vc = (raw != null && raw.value.isInitialized) ? raw : null;
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (vc != null) Positioned.fill(child: _video(vc)),
          if (vc != null && _subSrt != null) _caption(vc),
          if (_loading || (vc != null && vc.value.isBuffering)) _loader(),
          Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _toggleControls)),
          if (_failed) _errorPanel(), // فوق طبقة اللمس كي تعمل أزرارها
          _controlsLayer(vc),
          if (_mobilePrompt) _mobileOverlay(),
          if (_showNext && vc != null && !_panel && !_locked) _nextOverlay(vc),
          if (_panel) _panelLayer(),
        ],
      ),
    ));
  }

  Widget _nextOverlay(VideoPlayerController c) {
    final nx = widget.channels[_i + 1];
    return PositionedDirectional(
      end: 16,
      bottom: _full ? 118 : 46,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .85), borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white24)),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: c,
            builder: (_, v, __) {
              final sec = (v.duration - v.position).inSeconds.clamp(0, 99).toInt();
              return Text(trp('الحلقة التالية {e} خلال {s} ث', {'e': nx['episode_num'] ?? '', 's': sec}), style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700));
            },
          ),
          const SizedBox(height: 8),
          Row(mainAxisSize: MainAxisSize.min, children: [
            FilledButton(onPressed: () => _go(1), style: FilledButton.styleFrom(backgroundColor: kMagenta), child:  Text(tr('تشغيل الآن'))),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => setState(() {
                _nextCancelled = true;
                _showNext = false;
              }),
              child:  Text(tr('إلغاء'), style: TextStyle(color: Colors.white70)),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _video(VideoPlayerController c) {
    final s = c.value.size;
    if (s.width <= 0 || s.height <= 0) return Center(child: AspectRatio(aspectRatio: 16 / 9, child: VideoPlayer(c)));
    final fit = _fit == 1 ? BoxFit.cover : (_fit == 2 ? BoxFit.fill : BoxFit.contain);
    return RepaintBoundary(
      key: _frameKey,
      child: SizedBox.expand(
        child: FittedBox(fit: fit, clipBehavior: Clip.hardEdge, child: SizedBox(width: s.width, height: s.height, child: VideoPlayer(c))),
      ),
    );
  }

  Widget _caption(VideoPlayerController vc) => Positioned(
        left: 24,
        right: 24,
        bottom: _full ? (_controls ? 120 : 30) : (_controls ? 40 : 14),
        child: IgnorePointer(
          child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: vc,
            builder: (_, v, __) {
              final t = v.caption.text.trim();
              if (t.isEmpty) return const SizedBox.shrink();
              final rtl = SubUtils.isRtl(t); // العربية من اليمين لليسار؛ غيرها LTR (يمنع انقلاب علامات الترقيم)
              return Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(6)),
                  child: Directionality(
                    textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                    child: Text(t, textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: (_full ? 18.0 : 13.0) * _subScale, height: 1.35, fontWeight: FontWeight.w600)),
                  ),
                ),
              );
            },
          ),
        ),
      );

  Widget _loader() => IgnorePointer(
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(color: kMagenta),
            if (_status != null)
              Padding(padding: const EdgeInsets.only(top: 12), child: Text(_status!, style: const TextStyle(color: Colors.white70, fontSize: 12))),
          ]),
        ),
      );

  Widget _errorPanel() => Center(
        child: Padding(
          padding: EdgeInsets.all(_full ? 24 : 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.signal_wifi_connected_no_internet_4_rounded, color: Color(0xFFFF8FA3), size: 42),
              const SizedBox(height: 10),
               Text(tr('تعذّر تشغيل هذا العمل'), style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
               Text(tr('جرّبنا كل الروابط المتاحة. حاول مجدداً.'), style: TextStyle(color: kMuted, fontSize: 13)),
              const SizedBox(height: 14),
              FilledButton.icon(onPressed: _open, icon: const Icon(Icons.refresh_rounded), label:  Text(tr('إعادة المحاولة'))),
              if (HaService.urlsOf(_ch).length > 1) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _openServers,
                  icon: const Icon(Icons.dns_rounded, color: Colors.white),
                  label: Text(tr('اختيار سيرفر آخر'), style: const TextStyle(color: Colors.white)),
                ),
              ],
            ]),
          ),
        ),
      );

  // ---- أزرار صغيرة
  Widget _icon(IconData i, VoidCallback onTap, {double size = 28}) =>
      IconButton(onPressed: onTap, icon: Icon(i, color: Colors.white, size: size));

  Widget _hd() => GestureDetector(
        onTap: _openQuality,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 2), borderRadius: BorderRadius.circular(6)),
          child: Text(_qualityLabel ?? 'HD', style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
        ),
      );

  Widget _act(IconData i, String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(i, color: Colors.white, size: 26),
              const SizedBox(width: 8),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );

  Widget _timeText(VideoPlayerController? c, {double size = 20}) {
    if (c == null) return const SizedBox.shrink();
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: c,
      builder: (_, v, __) => Text.rich(TextSpan(children: [
        TextSpan(text: _fmt(v.position), style: TextStyle(color: Colors.white, fontSize: size, fontWeight: FontWeight.w800)),
        TextSpan(text: ' / ${_fmt(v.duration)}', style: TextStyle(color: Colors.white70, fontSize: size)),
      ])),
    );
  }

  Widget _seekBar(VideoPlayerController? c) {
    if (c == null) return const SizedBox(height: 24);
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: c,
      builder: (ctx, v, __) {
        final dur = v.duration.inMilliseconds.toDouble();
        final max = dur > 0 ? dur : 1.0;
        final pos = (_drag ?? v.position.inMilliseconds.toDouble()).clamp(0.0, max).toDouble();
        return SliderTheme(
          data: SliderTheme.of(ctx).copyWith(
            trackHeight: 3,
            activeTrackColor: _kThumb,
            inactiveTrackColor: Colors.white24,
            thumbColor: _kThumb,
            overlayColor: _kThumb.withValues(alpha: .2),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
            trackShape: const RectangularSliderTrackShape(),
          ),
          child: Slider(
            value: pos,
            min: 0,
            max: max,
            onChangeStart: (_) => _hideTimer?.cancel(),
            onChanged: (x) => setState(() => _drag = x),
            onChangeEnd: (x) async {
              await c.seekTo(Duration(milliseconds: x.round()));
              if (mounted) setState(() => _drag = null);
              _bump();
            },
          ),
        );
      },
    );
  }

  // ---- طبقة التحكم (دائماً LTR كما في التصميم)
  Widget _controlsLayer(VideoPlayerController? c) {
    if (_locked) {
      return Directionality(
        textDirection: TextDirection.ltr,
        child: IgnorePointer(
          ignoring: !_controls,
          child: AnimatedOpacity(
            opacity: _controls ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: _icon(Icons.lock_rounded, () {
                  setState(() => _locked = false);
                  _bump();
                }, size: 30),
              ),
            ),
          ),
        ),
      );
    }
    final show = _controls && !_panel;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: IgnorePointer(
        ignoring: !show,
        child: AnimatedOpacity(
          opacity: show ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: Container(color: Colors.black.withValues(alpha: .38), child: _full ? _fullControls(c) : _compactControls(c)),
        ),
      ),
    );
  }

  Widget _centerButtons(VideoPlayerController? c, {required double play, required double skip}) {
    final playing = c?.value.isPlaying ?? false;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (_multi) _icon(Icons.skip_previous_rounded, () => _go(-1), size: skip * .8),
      _icon(Icons.replay_10_rounded, () => _seekBy(-10), size: skip),
      SizedBox(width: play * .25),
      if (c != null) _icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, _togglePlay, size: play),
      SizedBox(width: play * .25),
      _icon(Icons.forward_10_rounded, () => _seekBy(10), size: skip),
      if (_multi) _icon(Icons.skip_next_rounded, () => _go(1), size: skip * .8),
    ]);
  }

  Widget _fullControls(VideoPlayerController? c) {
    return SafeArea(
      child: Stack(children: [
        Positioned(
          top: 4,
          left: 4,
          right: 8,
          child: Row(children: [
            _icon(Icons.arrow_back_ios_new_rounded, _back),
            Expanded(child: Text(_title(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800))),
            _icon(Icons.lock_open_rounded, () {
              setState(() => _locked = true);
              _bump();
            }),
            _icon(Icons.fullscreen_exit_rounded, _leaveFull),
            if (_variants.length > 1) _hd(),
          ]),
        ),
        Center(child: _centerButtons(c, play: 84, skip: 46)),
        Positioned(
          left: 16,
          right: 16,
          bottom: 6,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            _timeText(c),
            _seekBar(c),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              _act(Icons.chat_outlined, tr('الترجمة والصوت'), _openPanel),
              const SizedBox(width: 28),
              _act(Icons.speed_rounded, _speed == 1.0 ? tr('عادي') : '${_speed}x', _pickSpeed),
              const SizedBox(width: 28),
              _act(Icons.aspect_ratio_rounded, tr('نسبة العرض'), _cycleFit),
              _act(Icons.picture_in_picture_alt_rounded, 'PiP', () async {
                await PipService.setReady(true);
                final entered = await PipService.enterSystemPip();
                if (!entered && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذّر تشغيل الصورة داخل صورة على هذا الجهاز')));
                }
              }),
              if (HaService.urlsOf(_ch).length > 1) ...[
                const SizedBox(width: 28),
                _act(Icons.dns_rounded, tr('السيرفرات'), _openServers),
              ],
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _compactControls(VideoPlayerController? c) {
    return Stack(children: [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: Row(children: [
          _icon(Icons.arrow_back_ios_new_rounded, _back, size: 24),
          const Spacer(),
          _icon(Icons.chat_outlined, _openPanel, size: 24),
          if (HaService.urlsOf(_ch).length > 1) _icon(Icons.dns_rounded, _openServers, size: 24),
          if (_variants.length > 1) _hd(),
          _icon(Icons.fullscreen_rounded, () => _setFull(true), size: 30),
        ]),
      ),
      Center(child: _centerButtons(c, play: 54, skip: 34)),
      Positioned(
        left: 12,
        right: 4,
        bottom: 0,
        child: Row(children: [
          _timeText(c, size: 12),
          Expanded(child: _seekBar(c)),
        ]),
      ),
    ]);
  }

  // ---- لوحة الترجمة والصوت (جانبية)
  Widget _pill(String label, VoidCallback onTap, {IconData? icon}) => Material(
        color: const Color(0xFF2A2A2A),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, color: Colors.white, size: 20), const SizedBox(width: 8)],
                Text(label, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      );

  Widget _option(String label, bool selected, VoidCallback onTap, {bool busy = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: const Color(0xFF2A2A2A),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: SizedBox(
              height: 52,
              child: Row(children: [
                SizedBox(
                  width: 54,
                  child: busy
                      ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)))
                      : (selected ? const Icon(Icons.check_rounded, color: Colors.white, size: 24) : null),
                ),
                Expanded(
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: selected ? Colors.white : Colors.white70, fontSize: 18, fontWeight: selected ? FontWeight.w700 : FontWeight.w400)),
                ),
              ]),
            ),
          ),
        ),
      );

  Widget _column(String title, List<Widget> items) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(color: Colors.white54, fontSize: 18)),
        const SizedBox(height: 12),
        Expanded(child: ListView(padding: EdgeInsets.zero, children: items)),
      ]);

  Widget _panelLayer() {
    final w = MediaQuery.of(context).size.width;
    final audio = _audioTracks.length < 2
        ? <Widget>[_option(tr('تلقائي'), true, () {})]
        : <Widget>[for (var i = 0; i < _audioTracks.length; i++) _option(_trackLabel(_audioTracks[i], i), _trackSelected(_audioTracks[i]), () => _selectAudio(i))];
    final subs = <Widget>[
      _option(tr('بدون ترجمة'), _subSrt == null, _subsOff),
      for (final e in _subLangs.entries) _option(e.value, _isLangActive(e.key), () => _pickSubLang(e.key), busy: _subBusy == e.key),
    ];
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(children: [
        Positioned.fill(child: GestureDetector(onTap: () => setState(() => _panel = false), child: const ColoredBox(color: Colors.black38))),
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            width: w * .64,
            height: double.infinity,
            color: Colors.black,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 14, 24, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                     Text(tr('إعدادات الترجمة'), style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Wrap(alignment: WrapAlignment.end, spacing: 12, runSpacing: 8, children: [
                        _pill(tr('إضافة ترجمة'), _openSubsSheet),
                        _pill(tr('حجم الترجمة'), _openSubSize, icon: Icons.text_fields_rounded),
                        _pill(tr('مزامنة الترجمة'), _openSync, icon: Icons.sync_rounded),
                      ]),
                    ),
                  ]),
                  if (_subNote != null)
                    Padding(padding: const EdgeInsets.only(top: 8), child: Text(_subNote!, style: const TextStyle(color: Color(0xFFFF8FA3), fontSize: 14))),
                  const SizedBox(height: 14),
                  Expanded(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: _column(tr('المسارات الصوتية'), audio)),
                      const SizedBox(width: 24),
                      Expanded(child: _column(tr('إعدادات الترجمة'), subs)),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

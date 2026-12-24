// player_page.dart — مشغّل القناة مع التبديل التلقائي للروابط الاحتياطية.
// الحزم: flutter pub add video_player wakelock_plus
import 'net_info.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'media_kit_vod_engine.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'channel_logo.dart';

import 'error_reporter.dart';
import 'fav_signal.dart';
import 'floating_player.dart';
import 'ha_service.dart';
import 'hls_variants.dart';
import 'live_loader.dart';
import 'pill_toast.dart';
import 'pip_service.dart';
import 'security_service.dart';
import 'subtitle_utils.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'url_scrub.dart';
import 'watch_progress.dart';
import 'l10n.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.channels, required this.index, this.bouquets = const <String>[], this.bouquetLogos = const <String, String>{}});

  /// قائمة القنوات الحالية (للتنقل بين السابق والتالي).
  final List<Map<String, dynamic>> channels;
  final int index;

  /// ترتيب الباقات وشعاراتها الحقيقية (لقائمة القنوات)؛ اختيارية، وإلا يُستعمل شعار أول قناة.
  final List<String> bouquets;
  final Map<String, String> bouquetLogos;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late int _i = widget.index;
  late List<Map<String, dynamic>> _list = widget.channels; // القائمة العاملة (تتغيّر عند الاختيار من «قائمتي»)
  VideoPlayerController? _c;
  MediaKitVodEngine? _mpd;
  StreamSubscription<String>? _mpdErrorSub;
  StreamSubscription<bool>? _mpdBufferSub;
  bool _mpdActive = false;
  bool _mpdBuffering = false;
  bool _mpdPlaying = false;
  HaHeartbeat? _hb;
  Timer? _hideTimer;
  Timer? _saveTimer;
  Timer? _wd; // مراقب التعليق/الاستقرار
  DateTime? _bufSince;
  DateTime? _stableSince;
  List<String> _urls = <String>[];
  Map<String, String> _streamHeaders = <String, String>{};
  String _streamType = ''; // نوع المصدر المعلن من Backend، حتى لو كان الرابط بلا امتداد
  bool _providerRefreshTried = false;
  int _u = 0;
  int _gen = 0; // رقم المحاولة: يتجاهل نتائج المحاولات القديمة
  bool _loading = true;
  bool _failed = false;
  bool _controls = true;
  bool _full = false;
  String? _status;
  bool _ending = false; // منع تكرار الانتقال للحلقة التالية
  bool _isFavorite = false;

  // الترجمة (تبقى عند تبديل السيرفر وتُصفَّر عند تغيّر العمل)
  String? _subSrt;
  String? _subLabel;
  String _subFor = '';
  int _subDelayMs = 0; // تأخير الترجمة؛ الموجب يؤخّرها
  // جودات البث (HLS متعدد الجودات فقط)
  List<HlsVariant> _variants = <HlsVariant>[];
  String? _masterUrl; // الرابط الرئيسي (تلقائي)
  String? _qualityLabel;
  // مسارات الصوت (تتوفر حسب إصدار video_player ووجود أكثر من مسار في البث)
  List<dynamic> _audioTracks = <dynamic>[];
  String? _externalAudioUrl;
  int _externalAudioDelayMs = 0;
  AudioPlayer? _externalAudioPlayer;
  Timer? _externalAudioSyncTimer;
  bool _videoMutedForExternalAudio = false;

  // واجهة القنوات المباشرة (LIVE PLAYER)
  bool _locked = false; // قفل الشاشة
  bool _prefsOpen = false; // لوحة «التفضيلات» (HD) مفتوحة بجانب المشغّل
  String? _prefsRemembered; // السيرفر المحفوظ لهذه القناة (للعلامة ✓)
  int _aspect = 0; // نسبة العرض: 0 تلقائي، 1 ملاءمة، 2 ملء، 3 16:9، 4 4:3، 5 تكبير
  // تُحسب عند الطلب كي تتبع اللغة الحالية
  static List<String> get _aspectNames => <String>[tr('تلقائي'), tr('ملاءمة'), tr('ملء'), '16:9', '4:3', tr('تكبير')];
  DateTime? _loadStart; // لحظة بدء التحميل (لعدّاد الثواني الحقيقي)
  final FocusNode _focus = FocusNode();

  Map<String, dynamic> get _ch => _list[_i];

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    FloatingPlayer.I.close(); // لا يعمل مشغّلان معاً (حدّ الاتصالات المتزامنة)
    PipService.inPip.addListener(_onPip);
    PipService.setReady(_isLive);
    _loadAspect();
    _loadFavoriteState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open();
    });
  }

  @override
  void dispose() {
    _savePos();
    _gen++;
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    _wd?.cancel();
    _externalAudioSyncTimer?.cancel();
    unawaited(_externalAudioPlayer?.dispose());
    _hb?.stop();
    _c?.removeListener(_onVideo);
    _c?.dispose();
    _mpdErrorSub?.cancel();
    _mpdBufferSub?.cancel();
    unawaited(_mpd?.dispose());
    PipService.inPip.removeListener(_onPip);
    PipService.setReady(FloatingPlayer.I.active); // إن سلّمنا البث للنافذة العائمة يبقى PiP النظام مفعّلاً لها
    _focus.dispose();
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _open({String? preferUrl, bool keepQuality = false}) async {
    _loadStart = DateTime.now();
    _loadFavoriteState();
    await _stopExternalAudio();
    try {
      final prefs = await SharedPreferences.getInstance();
      _externalAudioUrl = prefs.getString('audio_url_${_ch['id']}');
      _externalAudioDelayMs = prefs.getInt('audio_delay_${_ch['id']}') ?? 0;
    } catch (_) {}
    // حماية: لا نشغّل المحتوى إن كشف الفحص أدوات اعتراض (حسب سياسة اللوحة)
    final why = await SecurityService.evaluate();
    if (why != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(why)));
        Navigator.of(context).pop();
      }
      return;
    }
    final gen = ++_gen;
    // السيرفر الذي اختاره المستخدم سابقاً لهذا العمل (يُجرَّب أولاً)
    String? remembered;
    if (preferUrl == null) {
      try {
        remembered = (await SharedPreferences.getInstance()).getString('srv_${_ch['id']}');
      } catch (_) {}
      if (!mounted || gen != _gen) return;
    }
    // عمل محفوظ (تابع المشاهدة/المفضلة) لا يحمل رابطاً: نجلبه من السيرفر الآن
    if (HaService.isVod(_ch) && HaService.urlsOf(_ch).isEmpty) {
      try {
        await HaService.ensurePlayable(_ch);
      } on SessionExpired {
        return; // main.dart ينقل المستخدم لصفحة الكود
      } catch (_) {}
      if (!mounted || gen != _gen) return;
    }
    // مصادر البث الحي (DramaLive وVavoo وOstora) لا تخزّن دائماً رابطاً مباشراً؛ نطلب رابطاً جديداً
    // من Backend في كل فتح للمشغّل.
    List<String>? resolvedUrls;
    Map<String, String> resolvedHeaders = <String, String>{};
    String resolvedStreamType = '';
    if (HaService.isProviderLive(_ch)) {
      try {
        final resolved = await HaService.resolveLiveSource(_ch['id']);
        if (!mounted || gen != _gen) return;
        resolvedUrls = <String>[resolved['url'] as String];
        resolvedHeaders = Map<String, String>.from(resolved['headers'] as Map);
        resolvedStreamType = '${resolved['stream_type'] ?? ''}'.trim().toLowerCase();
      } on SessionExpired {
        return;
      } catch (e) {
        if (!mounted || gen != _gen) return;
        setState(() {
          _loading = false;
          _failed = true;
          _status = '$e';
        });
        return;
      }
    }
    _ending = false;
    _providerRefreshTried = false;
    _saveTimer?.cancel();
    _wd?.cancel();
    _bufSince = null;
    _stableSince = null;
    _hb?.stop();
    _hb = null;
    final old = _c;
    _c = null;
    final oldMpd = _mpd;
    _mpd = null;
    _mpdActive = false;
    _mpdBuffering = false;
    _mpdPlaying = false;
    _mpdErrorSub?.cancel();
    _mpdBufferSub?.cancel();
    old?.removeListener(_onVideo);
    setState(() {
      _loading = true;
      _failed = false;
      _status = _isLive ? tr('جارٍ الاتصال بالبث…') : null;
      _urls = resolvedUrls ?? HaService.urlsOf(_ch);
      _streamHeaders = resolvedHeaders;
      _streamType = resolvedStreamType;
      if (preferUrl != null && preferUrl.isNotEmpty) {
        final k = _urls.indexOf(preferUrl);
        if (k > 0) {
          _urls.insert(0, _urls.removeAt(k)); // السيرفر المختار أولاً والبقية احتياط
        } else if (k < 0) {
          _urls.insert(0, preferUrl); // رابط جودة محددة
        }
      } else if (remembered != null && remembered.isNotEmpty) {
        final k = _urls.indexWhere((u) => UrlScrub.fp(u) == remembered); // نخزّن بصمة لا الرابط
        if (k > 0) _urls.insert(0, _urls.removeAt(k));
      }
      // عمل منزَّل على الجهاز: يُشغَّل من الملف أولاً (بلا إنترنت)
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
    await oldMpd?.dispose();
    await _tryPlay(gen);
  }

  Future<void> _tryPlay(int gen) async {
    while (_u < _urls.length) {
      if (_isLive && _u == 0 && mounted && gen == _gen) setState(() => _status = tr('جارٍ فتح البث…'));
      VideoPlayerController? c;
      try {
        final candidate = _urls[_u];
        if (_isLive && _isMpdUrl(candidate)) {
          final engine = MediaKitVodEngine();
          try {
            final parsedMpd = parseStreamSource(candidate, _ch);
            final mpdHeaders = <String, String>{...parsedMpd.headers, ..._streamHeaders};
            await engine.open(parsedMpd.url, headers: mpdHeaders);
            if (!mounted || gen != _gen) {
              await engine.dispose();
              return;
            }
            _mpd = engine;
            _mpdActive = true;
            _mpdPlaying = engine.player.state.playing;
            _mpdBuffering = engine.player.state.buffering;
            _mpdErrorSub?.cancel();
            _mpdBufferSub?.cancel();
            _mpdErrorSub = engine.errors.listen((message) {
              if (message.trim().isNotEmpty && mounted && gen == _gen && _mpd == engine) {
                _failoverMpd(engine, message);
              }
            });
            _mpdBufferSub = engine.buffering.listen((value) {
              if (mounted && gen == _gen && _mpd == engine) {
                setState(() => _mpdBuffering = value);
              }
            });
            setState(() {
              _loading = false;
              _failed = false;
              _status = null;
            });
            _hb = HaHeartbeat('${_ch['name']}')..start();
            _startMpdWatchdog(gen, engine);
            _bump();
            return;
          } catch (_) {
            await engine.dispose();
            rethrow;
          }
        }
        final parsed = parseStreamSource(candidate, _ch);
        final headers = <String, String>{...parsed.headers, ..._streamHeaders};
        c = await initStream(Uri.parse(parsed.url), const Duration(seconds: 20), headers: headers);
        if (!mounted || gen != _gen) {
          await c.dispose();
          return;
        }
        if (HaService.isVod(_ch)) {
          // استئناف من آخر موضع محفوظ
          final saved = await WatchProgress.position(_ch['id']);
          final dur = c.value.duration.inMilliseconds;
          if (saved > 30000 && dur > 0 && saved < dur - 90000) await c.seekTo(Duration(milliseconds: saved));
          if (!mounted || gen != _gen) {
            await c.dispose();
            return;
          }
        }
        if (_subSrt != null) {
          try {
            await c.setClosedCaptionFile(Future<ClosedCaptionFile>.value(SubRipCaptionFile(_subSrt!)));
            c.setCaptionOffset(Duration(milliseconds: -_subDelayMs));
          } catch (_) {}
        }
        c.addListener(_onVideo);
        await c.play();
        setState(() {
          _c = c;
          _loading = false;
          _failed = false;
          _status = null;
        });
        await _startExternalAudio();
        _loadAudioTracks(c);
        _loadVariants(_urls[_u]);
        _hb = HaHeartbeat('${_ch['name']}')..start();
        if (HaService.isVod(_ch)) {
          _saveTimer?.cancel();
          _saveTimer = Timer.periodic(const Duration(seconds: 10), (_) => _savePos());
        }
        _startWatchdog();
        _bump();
        return;
      } catch (_) {
        await c?.dispose();
        if (!mounted || gen != _gen) return;
        _u++;
        if (_u < _urls.length) {
          setState(() => _status = 'جارٍ تجربة الرابط الاحتياطي ${_u + 1} من ${_urls.length}…');
        }
      }
    }
    // إذا انتهت محاولة رابط المصدر (DramaLive/Vavoo/Ostora)، نطلب رابطاً متجدداً مرة واحدة فقط.
    if (mounted && gen == _gen && HaService.isProviderLive(_ch) && !_providerRefreshTried) {
      _providerRefreshTried = true;
      try {
        final resolved = await HaService.resolveLiveSource(_ch['id']);
        if (!mounted || gen != _gen) return;
        _urls = <String>[resolved['url'] as String];
        _streamHeaders = Map<String, String>.from(resolved['headers'] as Map);
        _streamType = '${resolved['stream_type'] ?? ''}'.trim().toLowerCase();
        _u = 0;
        await _tryPlay(gen);
        return;
      } on SessionExpired {
        return;
      } catch (_) {
        // نعرض حالة الفشل المعتادة بالأسفل.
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

  bool _isMpdUrl(String raw) {
    final uri = Uri.tryParse(raw);
    final path = (uri?.path ?? raw).toLowerCase();
    return _streamType == 'mpd' ||
        _streamType == 'dash' ||
        path.endsWith('.mpd');
  }

  void _startMpdWatchdog(int gen, MediaKitVodEngine engine) {
    _wd?.cancel();
    _bufSince = null;
    _stableSince = null;
    _wd = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || gen != _gen || _mpd != engine || _loading || _failed) return;
      if (_mpdBuffering) {
        _stableSince = null;
        _bufSince ??= DateTime.now();
        if (DateTime.now().difference(_bufSince!) >= const Duration(seconds: 18) && _canFailover) {
          _failoverMpd(engine, 'MPD buffering timeout');
        }
      } else {
        _bufSince = null;
        _stableSince ??= DateTime.now();
        if (DateTime.now().difference(_stableSince!) >= const Duration(seconds: 60)) {
          _providerRefreshTried = false;
        }
      }
    });
  }

  void _failoverMpd(MediaKitVodEngine engine, String reason) {
    if (!mounted || _mpd != engine || _loading || _failed) return;
    _wd?.cancel();
    _hb?.stop();
    _mpdErrorSub?.cancel();
    _mpdBufferSub?.cancel();
    _mpd = null;
    _mpdActive = false;
    _mpdPlaying = false;
    unawaited(engine.dispose());
    final gen = ++_gen;
    if (_u + 1 < _urls.length) {
      _u++;
      setState(() {
        _loading = true;
        _status = 'تعذّر تشغيل MPD، جارٍ تجربة الرابط الاحتياطي ${_u + 1} من ${_urls.length}…';
      });
      unawaited(_tryPlay(gen));
    } else if (HaService.isProviderLive(_ch) && !_providerRefreshTried) {
      _providerRefreshTried = true;
      setState(() {
        _loading = true;
        _failed = false;
        _status = 'انقطع البث، جارٍ تحديث رابط البث…';
      });
      unawaited(_reloadProviderAfterError(gen));
    } else {
      setState(() {
        _loading = false;
        _failed = true;
        _status = reason;
      });
      _reportPlayback();
    }
  }

  /// يجلب رابط المصدر (DramaLive/Vavoo/Ostora) جديداً بعد انقطاع البث أثناء التشغيل.
  Future<void> _reloadProviderAfterError(int gen) async {
    try {
      final resolved = await HaService.resolveLiveSource(_ch['id']);
      if (!mounted || gen != _gen) return;
      _urls = <String>[resolved['url'] as String];
      _streamHeaders = Map<String, String>.from(resolved['headers'] as Map);
      _streamType = '${resolved['stream_type'] ?? ''}'.trim().toLowerCase();
      _u = 0;
      await _tryPlay(gen);
    } on SessionExpired {
      return;
    } catch (_) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
      _reportPlayback();
    }
  }

  /// تقرير تشخيص بلا بيانات دخول: أسماء المضيفين فقط.
  void _reportPlayback() {
    final hosts = _urls.map((u) => Uri.tryParse(u)?.host ?? '').where((h) => h.isNotEmpty).toSet().join(', ');
    ErrorReporter.report('player', tr('تعذّر تشغيل المحتوى'), context: <String, dynamic>{
      'name': '${_ch['name']}',
      'kind': '${_ch['kind'] ?? 'channel'}',
      'hosts': hosts,
      'links': '${_urls.length}',
    });
  }

  /// انقطاع البث أثناء التشغيل: ننتقل للرابط التالي إن وُجد.
  void _onVideo() {
    final c = _c;
    if (c == null) return;
    // انتهت الحلقة: ننتقل إلى التالية تلقائياً (للمسلسلات فقط)
    if (!_ending && c.value.isInitialized && c.value.duration.inSeconds > 60 &&
        c.value.position >= c.value.duration - const Duration(seconds: 1) &&
        _list[_i]['kind'] == 'episode' && _i < _list.length - 1) {
      _ending = true;
      _go(1);
      return;
    }
    if (!c.value.hasError || _loading || _failed) return;
    _failover(c);
  }

  /// الرابط التالي، ثم تجديد رابط المزوّد (VAVOO/DRAMA) إن لم يُجرَّب، وإلا حالة الفشل.
  bool get _canFailover => _u + 1 < _urls.length || (HaService.isProviderLive(_ch) && !_providerRefreshTried);

  void _failover(VideoPlayerController c, {bool savePos = false}) {
    if (savePos && HaService.isVod(_ch)) _savePos();
    unawaited(_stopExternalAudio());
    c.removeListener(_onVideo);
    _c = null;
    _hb?.stop();
    _wd?.cancel();
    _bufSince = null;
    _stableSince = null;
    final gen = ++_gen;
    if (_u + 1 < _urls.length) {
      _u++;
      setState(() {
        _loading = true;
        _status = 'انقطع البث، جارٍ تجربة الرابط ${_u + 1} من ${_urls.length}…';
      });
      c.dispose();
      _tryPlay(gen);
    } else if (HaService.isProviderLive(_ch) && !_providerRefreshTried) {
      _providerRefreshTried = true;
      setState(() {
        _loading = true;
        _failed = false;
        _status = 'انقطع البث، جارٍ تحديث رابط البث…';
      });
      c.dispose();
      _reloadProviderAfterError(gen);
    } else {
      setState(() => _failed = true);
      c.dispose();
      _reportPlayback();
    }
  }

  /// بث «يتجمّد» بلا خطأ: بعد 15 ثانية تخزين مؤقت (25 للأفلام) ننتقل للرابط التالي أو نجدّد رابط المزوّد.
  /// وبعد دقيقة تشغيل مستقر نعيد السماح بتجديد الرابط، فلا يُستنفد بعد أول انقطاع في بث طويل.
  void _startWatchdog() {
    _wd?.cancel();
    _bufSince = null;
    _stableSince = null;
    _wd = Timer.periodic(const Duration(seconds: 3), (_) {
      final c = _c;
      if (!mounted || c == null || !c.value.isInitialized || _loading || _failed) return;
      final limit = _isLive ? const Duration(seconds: 15) : const Duration(seconds: 25);
      if (c.value.isBuffering) {
        _stableSince = null;
        _bufSince ??= DateTime.now();
        if (DateTime.now().difference(_bufSince!) >= limit && _canFailover) _failover(c, savePos: true);
      } else {
        _bufSince = null;
        _stableSince ??= DateTime.now();
        if (DateTime.now().difference(_stableSince!) >= const Duration(seconds: 60)) _providerRefreshTried = false;
      }
    });
  }

  // ---------------------------------------------------------------- الصوت
  Future<void> _stopExternalAudio() async {
    _externalAudioSyncTimer?.cancel();
    _externalAudioSyncTimer = null;
    try {
      await _externalAudioPlayer?.stop();
    } catch (_) {}
    final c = _c;
    if (_videoMutedForExternalAudio && c != null) {
      try {
        await c.setVolume(1.0);
      } catch (_) {}
    }
    _videoMutedForExternalAudio = false;
  }

  Duration _externalTargetPosition(VideoPlayerController c) {
    final ms = c.value.position.inMilliseconds - _externalAudioDelayMs;
    return Duration(milliseconds: math.max(0, ms).toInt());
  }

  Future<void> _startExternalAudio() async {
    final c = _c;
    final url = _externalAudioUrl?.trim();
    if (c == null || url == null || url.isEmpty || !c.value.isInitialized) return;
    try {
      final player = _externalAudioPlayer ??= AudioPlayer();
      // just_audio_background يشترط وسم MediaItem لكل مصدر صوتي (كما يفعل background_audio.dart)
      await player.setAudioSource(AudioSource.uri(Uri.parse(url), tag: MediaItem(id: 'hatv_ext_${_ch['id']}', title: '${_ch['name']}')));
      await player.seek(_externalTargetPosition(c));
      await c.setVolume(0.0);
      _videoMutedForExternalAudio = true;
      if (c.value.isPlaying) await player.play();
      _externalAudioSyncTimer?.cancel();
      _externalAudioSyncTimer = Timer.periodic(const Duration(milliseconds: 500), (_) => _syncExternalAudio());
    } catch (_) {
      await _stopExternalAudio();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar( SnackBar(content: Text(tr('تعذّر تشغيل المسار الصوتي الخارجي، عاد الصوت الأصلي'))));
      }
    }
  }

  Future<void> _syncExternalAudio() async {
    final c = _c;
    final player = _externalAudioPlayer;
    if (c == null || player == null || _externalAudioUrl == null || !c.value.isInitialized) return;
    try {
      final target = _externalTargetPosition(c);
      if ((player.position - target).abs() > const Duration(milliseconds: 900)) await player.seek(target);
      if (c.value.isPlaying && !player.playing) {
        await player.play();
      } else if (!c.value.isPlaying && player.playing) {
        await player.pause();
      }
    } catch (_) {}
  }

  Future<void> _loadAudioTracks(VideoPlayerController c) async {
    try {
      final raw = await (c as dynamic).getAudioTracks();
      if (!mounted || _c != c) return;
      setState(() => _audioTracks = List<dynamic>.of(raw as List));
    } catch (_) {
      // إصدار video_player لا يدعم مسارات الصوت: يختفي الزر
    }
  }

  static const _langNames = <String, String>{
    'ar': 'العربية', 'ara': 'العربية', 'en': 'English', 'eng': 'English', 'fr': 'Français', 'fra': 'Français', 'fre': 'Français',
    'tr': 'Türkçe', 'tur': 'Türkçe', 'es': 'Español', 'spa': 'Español', 'de': 'Deutsch', 'ger': 'Deutsch', 'deu': 'Deutsch',
    'it': 'Italiano', 'ita': 'Italiano', 'ru': 'Русский', 'rus': 'Русский', 'hi': 'हिन्दी', 'fa': 'فارسی', 'ur': 'اردو',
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
    return name.isNotEmpty ? name : (label.isNotEmpty ? label : trp('المسار الصوتي {n}', {'n': i + 1}));
  }

  bool _trackSelected(dynamic t) {
    try {
      return t.isSelected == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _openAudioSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _externalAudioUrl = prefs.getString('audio_url_${_ch['id']}');
    _externalAudioDelayMs = prefs.getInt('audio_delay_${_ch['id']}') ?? 0;
    if (!mounted) return;
    final action = await _sidePanel<String>((ctx) => Directionality(
      textDirection: TextDirection.ltr,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(tr('إعدادات الترجمة'), style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800))),
              FilledButton(
                onPressed: () async {
                  Navigator.of(ctx).pop('add');
                },
                child:  Text(tr('إضافة مسار صوتي')),
              ),
            ]),
            const SizedBox(height: 18),
            Expanded(
              child: SingleChildScrollView(
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Padding(padding: EdgeInsets.only(bottom: 10), child: Text(tr('المسارات الصوتية'), style: TextStyle(color: Colors.white70, fontSize: 15, fontWeight: FontWeight.w700))),
                      _optTile(tr('تلقائي'), _audioTracks.isEmpty && _externalAudioUrl == null, () => Navigator.of(ctx).pop('auto')),
                      for (var i = 0; i < _audioTracks.length; i++)
                        _optTile(_trackLabel(_audioTracks[i], i), _trackSelected(_audioTracks[i]), () => Navigator.of(ctx).pop('track:$i')),
                      if (_externalAudioUrl != null && _externalAudioUrl!.isNotEmpty)
                        _optTile(tr('مسار صوتي مضاف'), true, () => Navigator.of(ctx).pop('external')),
                    ]),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Padding(padding: EdgeInsets.only(bottom: 10), child: Text(tr('إعدادات الترجمة'), style: TextStyle(color: Colors.white70, fontSize: 15, fontWeight: FontWeight.w700))),
                      _optTile(tr('بدون ترجمة'), _subSrt == null, () => Navigator.of(ctx).pop('suboff')),
                    ]),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    ));
    if (!mounted || action == null) return;
    if (action == 'add') {
      await _addExternalAudio();
    } else if (action.startsWith('track:')) {
      final i = int.tryParse(action.substring(6));
      if (i != null) await _selectAudioTrack(i);
    } else if (action == 'external') {
      await _addExternalAudio();
    } else if (action == 'suboff') {
      await _subsOff();
    }
  }

  Future<void> _selectAudioTrack(int picked) async {
    final c = _c;
    if (c == null || picked < 0 || picked >= _audioTracks.length) return;
    final t = _audioTracks[picked];
    try {
      await (c as dynamic).selectAudioTrack(t);
    } catch (_) {
      try {
        await (c as dynamic).selectAudioTrack((t as dynamic).id);
      } catch (_) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar( SnackBar(content: Text(tr('تعذّر تغيير المسار الصوتي'))));
      }
    }
  }

  /// نص زر المزامنة: سطر واحد، يتقلّص عند الضيق، واتجاهه من اليسار لليمين كي تبقى الإشارة أمام الرقم.
  Widget _delayLabel(String text) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, textDirection: TextDirection.ltr));

  Future<void> _addExternalAudio() async {
    final input = TextEditingController(text: _externalAudioUrl ?? '');
    var delay = _externalAudioDelayMs;
    final action = await showDialog<String>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(
        scrollable: true, // لا تجاوز في الشاشة الأفقية أو مع لوحة المفاتيح
        backgroundColor: kSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title:  Text(tr('إضافة مسار صوتي'), style: TextStyle(color: Colors.white)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: input,
            keyboardType: TextInputType.url,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(hintText: 'https://example.com/audio.m3u8', hintStyle: TextStyle(color: Colors.white54)),
          ),
          const SizedBox(height: 18),
          Text('${delay > 0 ? '+' : ''}${(delay / 1000).toStringAsFixed(1)} ${tr('ث')}', textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.white, fontSize: 18)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: FilledButton(onPressed: () => setLocal(() => delay -= 60000), child: _delayLabel(tr('−1 د')))),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: () => setLocal(() => delay += 60000), child: _delayLabel(tr('+1 د')))),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: FilledButton(onPressed: () => setLocal(() => delay -= 1000), child: _delayLabel(tr('−1 ث')))),
            const SizedBox(width: 10),
            Expanded(flex: 2, child: FilledButton(onPressed: () => setLocal(() => delay = 0), child: _delayLabel(tr('إعادة ضبط المزامنة')))),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: () => setLocal(() => delay += 1000), child: _delayLabel(tr('+1 ث')))),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop('delete'), child:  Text(tr('حذف'))),
          TextButton(onPressed: () => Navigator.of(ctx).pop('cancel'), child:  Text(tr('إلغاء'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop('save'), child:  Text(tr('حفظ'))),
        ],
      )),
    );
    if (!mounted || action == null) return;
    final prefs = await SharedPreferences.getInstance();
    final key = 'audio_url_${_ch['id']}';
    final delayKey = 'audio_delay_${_ch['id']}';
    if (action == 'delete') {
      await prefs.remove(key);
      await prefs.remove(delayKey);
      setState(() {
        _externalAudioUrl = null;
        _externalAudioDelayMs = 0;
      });
      await _stopExternalAudio();
    } else if (action == 'save' && input.text.trim().isNotEmpty) {
      final url = input.text.trim();
      await prefs.setString(key, url);
      await prefs.setInt(delayKey, delay);
      setState(() {
        _externalAudioUrl = url;
        _externalAudioDelayMs = delay;
      });
      await _stopExternalAudio();
      await _startExternalAudio();
    }
    input.dispose();
  }

  Future<void> _openAudio() async {
    final c = _c;
    if (c == null || _audioTracks.length < 2) return;
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: kCardDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 18, 8),
            child: Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('لغة الصوت'), style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
          ),
          for (var i = 0; i < _audioTracks.length; i++)
            ListTile(
              leading: Icon(_trackSelected(_audioTracks[i]) ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: kMagenta),
              title: Text(_trackLabel(_audioTracks[i], i), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              onTap: () => Navigator.of(ctx).pop(i),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (picked == null || !mounted) return;
    final t = _audioTracks[picked];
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

  // ---------------------------------------------------------------- الجودة
  Future<void> _loadVariants(String url) async {
    if (Uri.parse(url).scheme == 'file') return;
    // الرابط الحالي جودة مختارة أو الرئيسي نفسه: القائمة محفوظة، لا نعيد الجلب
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
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 18, 8),
            child: Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('جودة التشغيل'), style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
          ),
          ListTile(
            leading: Icon(_qualityLabel == null ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: kMagenta),
            title:  Text(tr('تلقائي'), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            subtitle:  Text(tr('يختار التطبيق الأنسب لسرعة إنترنتك'), style: TextStyle(color: kMuted, fontSize: 12)),
            onTap: () => Navigator.of(ctx).pop(''),
          ),
          for (final v in _variants)
            ListTile(
              leading: Icon(_qualityLabel == v.label ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: kMagenta),
              title: Text(v.label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              onTap: () => Navigator.of(ctx).pop(v.url),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (picked == null || !mounted) return;
    _savePos(); // نكمل من نفس الموضع بالجودة الجديدة
    if (picked.isEmpty) {
      setState(() => _qualityLabel = null);
      _open(preferUrl: _masterUrl, keepQuality: true);
    } else {
      setState(() => _qualityLabel = _variants.firstWhere((v) => v.url == picked).label);
      _open(preferUrl: picked, keepQuality: true);
    }
  }

  // ---------------------------------------------------------------- السيرفر (مصادر التشغيل)
  Future<void> _openServers() async {
    final srcs = HaService.urlsOf(_ch);
    if (srcs.length < 2) return;
    final cur = _masterUrl ?? (_urls.isEmpty ? '' : _urls[_u]);
    String hostOf(String u) => Uri.tryParse(u)?.host ?? '';
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: kCardDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 18, 8),
            child: Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('مصادر التشغيل'), style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
          ),
          ListTile(
            leading: const Icon(Icons.auto_mode_rounded, color: kMagenta),
            title:  Text(tr('تلقائي'), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            subtitle:  Text(tr('نجرّب المصادر بالترتيب عند أي تعطّل'), style: TextStyle(color: kMuted, fontSize: 12)),
            onTap: () => Navigator.of(ctx).pop(''),
          ),
          for (var i = 0; i < srcs.length; i++)
            ListTile(
              leading: Icon(srcs[i] == cur ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: kMagenta),
              title: Text(trp('السيرفر {n}', {'n': i + 1}), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              subtitle: Text(hostOf(srcs[i]), style: const TextStyle(color: kMuted, fontSize: 12)), // المضيف فقط
              onTap: () => Navigator.of(ctx).pop(srcs[i]),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (picked == null || !mounted) return;
    final prefs = await SharedPreferences.getInstance();
    if (picked.isEmpty) {
      await prefs.remove('srv_${_ch['id']}'); // العودة للترتيب التلقائي
      _savePos();
      _open();
      return;
    }
    if (picked == cur) return;
    await prefs.setString('srv_${_ch['id']}', UrlScrub.fp(picked)); // نتذكّر اختيارك لهذا العمل (بصمة فقط)
    _savePos(); // نكمل من نفس الموضع على المصدر الجديد
    _open(preferUrl: picked);
  }

  // ---------------------------------------------------------------- الترجمة
  Future<void> _applySub(String srt, String label) async {
    final c = _c;
    if (c == null) return;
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
    final c = _c;
    try {
      await c?.setClosedCaptionFile(null);
    } catch (_) {}
    if (mounted) setState(() {
      _subSrt = null;
      _subLabel = null;
    });
  }

  Future<void> _setDelay(int ms) async {
    _subDelayMs = ms;
    try {
      _c?.setCaptionOffset(Duration(milliseconds: -ms));
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _openSubs() async {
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

  void _bump() {
    _hideTimer?.cancel();
    setState(() => _controls = true);
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && ((_mpdActive && _mpdPlaying) || (_c?.value.isPlaying ?? false))) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    if (_controls) {
      setState(() => _controls = false);
    } else {
      _bump();
    }
  }

  Future<void> _toggleVideoPlayback() async {
    final mpd = _mpd;
    if (_mpdActive && mpd != null) {
      if (_mpdPlaying) {
        await mpd.pause();
        _mpdPlaying = false;
      } else {
        await mpd.play();
        _mpdPlaying = true;
      }
      if (mounted) setState(() {});
      return;
    }
    final c = _c;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
      await _externalAudioPlayer?.pause();
    } else {
      await c.play();
      if (_externalAudioUrl != null && _externalAudioUrl!.isNotEmpty) {
        await _externalAudioPlayer?.play();
      }
    }
    if (mounted) setState(() {});
  }

  /// يحفظ موضع المشاهدة للأفلام والمسلسلات (لصف «تابع المشاهدة»).
  void _savePos() {
    final c = _c;
    if (c == null || !c.value.isInitialized || !HaService.isVod(_ch)) return;
    final dur = c.value.duration.inMilliseconds;
    if (dur <= 0) return;
    WatchProgress.save(_ch, c.value.position.inMilliseconds, dur);
  }

  void _go(int delta) {
    final n = _list.length;
    if (n < 2) return;
    _savePos();
    _i = (_i + delta + n) % n;
    if (_isLive) {
      setState(() {
        _loading = true;
        _failed = false;
        _prefsOpen = false;
        _status = tr('جارٍ الاتصال بالبث…');
      });
    }
    _open();
  }

  void _toggleFull() {
    _full = !_full;
    if (_full) {
      SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    setState(() {});
  }

  void _back() {
    if (_locked) return;
    if (_prefsOpen) {
      _closePrefs();
      return;
    }
    if (_full) {
      _toggleFull();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _report() async {
    final ok = await HaService.report(_ch['kind'] == 'episode' ? _ch['series_row_id'] : _ch['id']);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? tr('تم إرسال البلاغ، شكراً لك') : tr('تعذّر إرسال البلاغ، حاول لاحقاً'))),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_locked && !_prefsOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _prefsOpen) _closePrefs(); // زر الرجوع يغلق اللوحة أولاً
      },
      child: Focus(autofocus: true, focusNode: _focus, onKeyEvent: _onKey, child: _buildCore(context)),
    );
  }

  Widget _buildCore(BuildContext context) {
    final raw = _c;
    final vc = (raw != null && raw.value.isInitialized) ? raw : null;
    if (_mpdActive && _mpd != null) return _buildMpdLiveView();
    return Scaffold(
      backgroundColor: Colors.black,
      body: Row(
        textDirection: TextDirection.ltr,
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _prefsOpen ? _closePrefs : _toggleControls,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (vc != null) _videoView(vc),
                  if (vc != null && _subSrt != null)
                    Positioned(
                      left: 24,
                      right: 24,
                      bottom: _controls ? 70 : 26,
                      child: IgnorePointer(
                        child: ValueListenableBuilder<VideoPlayerValue>(
                          valueListenable: vc,
                          builder: (_, v, __) {
                            final t = v.caption.text.trim();
                            if (t.isEmpty) return const SizedBox.shrink();
                            return Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(6)),
                                child: Text(t, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18, height: 1.35, fontWeight: FontWeight.w600)),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  if (_loading || (vc != null && vc.value.isBuffering)) (_isLive ? _liveLoader(vc) : _loader()),
                  if (_failed) _errorPanel(),
                  _controlsLayer(vc),
                ],
              ),
            ),
          ),
          if (_prefsOpen) _prefsPanel(context),
        ],
      ),
    );
  }

  Widget _buildMpdLiveView() {
    final pad = MediaQuery.of(context).padding;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleControls,
        child: Stack(fit: StackFit.expand, children: [
          _mpd!.buildVideo(fit: _aspect == 2 || _aspect == 5 ? BoxFit.cover : BoxFit.contain),
          if (_mpdBuffering) _liveLoader(null),
          if (_controls && !PipService.inPip.value)
            Positioned(
              top: pad.top + 10,
              left: pad.left + 14,
              right: pad.right + 14,
              child: Row(children: [
                _cbtn(Icons.arrow_back_rounded, tr('رجوع'), _back, bump: false),
                const SizedBox(width: 12),
                Expanded(child: Text('${_ch['name']}', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800))),
                Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: const Color(0xFFFF2D55), borderRadius: BorderRadius.circular(5)),
                  child: const Text('LIVE · MPD', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900))),
              ]),
            ),
          if (_controls && !PipService.inPip.value)
            Align(alignment: Alignment.bottomCenter, child: Padding(
              padding: EdgeInsets.fromLTRB(pad.left + 20, 12, pad.right + 20, pad.bottom + 22),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                _cbtn(Icons.skip_previous_rounded, tr('القناة السابقة'), () => _go(-1), box: 48),
                const SizedBox(width: 24),
                _cbtn(_mpdPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  _mpdPlaying ? tr('إيقاف مؤقت') : tr('تشغيل'), _toggleVideoPlayback, size: 30, box: 58),
                const SizedBox(width: 24),
                _cbtn(Icons.skip_next_rounded, tr('القناة التالية'), () => _go(1), box: 48),
              ]),
            )),
          if (_loading) _liveLoader(null),
          if (_failed) _errorPanel(),
        ]),
      ),
    );
  }

  Widget _loader() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(color: kMagenta),
        if (_status != null)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text(_status!, style: const TextStyle(color: Colors.white70, fontSize: 13)),
          ),
      ],
    ),
  );

  Widget _errorPanel() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.signal_wifi_connected_no_internet_4_rounded, color: Color(0xFFFF8FA3), size: 46),
          const SizedBox(height: 12),
          Text(tr('تعذّر تشغيل هذه القناة'),
              style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(tr('جرّبنا كل الروابط المتاحة. حاول مجدداً أو أبلغ عن القناة.'),
              textAlign: TextAlign.center, style: TextStyle(color: kMuted, fontSize: 13)),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            children: [
              FilledButton.icon(onPressed: _open, icon: const Icon(Icons.refresh_rounded), label:  Text(tr('إعادة المحاولة'))),
              OutlinedButton.icon(
                onPressed: _report,
                icon: const Icon(Icons.flag_outlined),
                label:  Text(tr('إبلاغ')),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  // ====================================================================== واجهة القنوات المباشرة (LIVE PLAYER)
  bool get _isLive => !HaService.isVod(_ch);
  bool get _isProviderSource => HaService.isProviderLive(_ch);

  void _onPip() {
    if (mounted) setState(() {
      if (PipService.inPip.value) _prefsOpen = false; // نافذة PiP صغيرة: لا مكان للّوحة
    });
  }

  Future<void> _loadAspect() async {
    try {
      final v = (await SharedPreferences.getInstance()).getInt('live_aspect') ?? 0;
      if (mounted && v >= 0 && v < _aspectNames.length) setState(() => _aspect = v);
    } catch (_) {}
  }

  Future<void> _loadFavoriteState() async {
    try {
      final p = await SharedPreferences.getInstance();
      final ids = p.getStringList('favs') ?? <String>[];
      if (mounted) setState(() => _isFavorite = ids.contains('${_ch['id']}'));
    } catch (_) {}
  }

  Future<void> _toggleFavorite() async {
    final p = await SharedPreferences.getInstance();
    final ids = p.getStringList('favs') ?? <String>[];
    final id = '${_ch['id']}';
    if (_isFavorite) {
      ids.remove(id);
    } else if (!ids.contains(id)) {
      ids.add(id);
    }
    await p.setStringList('favs', ids);
    FavSignal.notify(); // HomePage يعيد قراءة المفضلة فوراً
    if (mounted) {
      setState(() => _isFavorite = !_isFavorite);
      _favToast(_isFavorite ? tr('تم الحفظ في المفضلة') : tr('تمت الإزالة من المفضلة'));
    }
  }

  /// رسالة المفضلة: حبّة رمادية فاتحة فوق صف الأزرار (pill_toast.dart).
  void _favToast(String text) => showPillToast(context, text, bottom: 72);

  /// يبدّل نسبة العرض مباشرة عند كل ضغطة، من دون فتح قائمة.
  Future<void> _cycleAspect() async {
    final next = (_aspect + 1) % _aspectNames.length;
    // تغيير صامت: يتبدّل الشكل مباشرة دون أي رسالة أو عنصر فوق الشاشة
    if (mounted) setState(() => _aspect = next);
    try {
      await (await SharedPreferences.getInstance()).setInt('live_aspect', next);
    } catch (_) {}
  }

  /// يدخل PiP النظام ويبقي القناة عائمة عند مغادرة التطبيق.
  /// مخفي لقنوات DRAMA: تجديد رابطها عند الانقطاع يعمل داخل هذه الصفحة فقط.
  Future<void> _toFloating() async {
    final c = _c;
    if (_locked || !_isLive) return;
    final ready = c != null && c.value.isInitialized && !c.value.hasError;
    if (_isProviderSource || !ready) {
      // DRAMA، أو البث لم يبدأ بعد: نبقي هذه الصفحة حيّة ونكتفي بـPiP النظام
      final ok = await PipService.enterSystemPip();
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الصورة المصغّرة غير مدعومة على هذا الجهاز')));
      }
      return;
    }
    // نعيد الصوت الأصلي أولاً (المسار الصوتي الخارجي يكتم الفيديو ويتبع الصفحة التي ستُغلق)
    await _stopExternalAudio();
    if (!mounted || c == null || _c != c) return;
    // تسليم المشغّل الجاري للنافذة العائمة داخل التطبيق دون فتح اتصال جديد
    c.removeListener(_onVideo);
    _c = null;
    _gen++;
    _saveTimer?.cancel();
    final hb = _hb;
    _hb = null;
    FloatingPlayer.I.show(controller: c, channel: _ch, channels: _list, index: _i, heartbeat: hb, bouquets: widget.bouquets, bouquetLogos: widget.bouquetLogos);
    Navigator.of(context).maybePop();
  }

  /// المشغّل الخارجي يتطلب رابطاً مباشراً بلا ترويسات خاصة (Referer / User-Agent…) لأن التطبيق الآخر لا يستقبلها.
  bool get _canExternal {
    if (_isProviderSource || _urls.isEmpty || _u < 0 || _u >= _urls.length) return false;
    final raw = _urls[_u];
    if (!raw.toLowerCase().startsWith('http')) return false;
    final parsed = parseStreamSource(raw, _ch);
    return parsed.headers.isEmpty && _streamHeaders.isEmpty;
  }

  Future<void> _openExternal() async {
    if (!_canExternal) return;
    final parsed = parseStreamSource(_urls[_u], _ch);
    _c?.pause(); // لا نبقي اتصالين مفتوحين على نفس المزوّد
    await _externalAudioPlayer?.pause();
    final ok = await PipService.openExternal(parsed.url, '${_ch['name']}');
    if (!ok && mounted) {
      _c?.play();
      if (_externalAudioUrl != null && _externalAudioUrl!.isNotEmpty) await _externalAudioPlayer?.play();
      ScaffoldMessenger.of(context).showSnackBar( SnackBar(content: Text(tr('لا يوجد تطبيق مشغّل مناسب على الجهاز'))));
    }
  }

  /// عرض الفيديو حسب نسبة العرض المختارة (للقنوات المباشرة فقط؛ غيرها يبقى تلقائياً).
  Widget _videoView(VideoPlayerController vc) {
    final v = vc.value;
    final native = v.aspectRatio > 0 ? v.aspectRatio : 16 / 9;
    final sz = (v.size.width > 0 && v.size.height > 0) ? v.size : const Size(16, 9);
    switch (_isLive ? _aspect : 0) {
      case 1: // ملاءمة: من الحجم الفعلي للإطار
        return Center(child: AspectRatio(aspectRatio: sz.width / sz.height, child: VideoPlayer(vc)));
      case 2: // ملء: تمديد الصورة لتملأ الشاشة
        return SizedBox.expand(child: VideoPlayer(vc));
      case 3:
        return Center(child: AspectRatio(aspectRatio: 16 / 9, child: VideoPlayer(vc)));
      case 4:
        return Center(child: AspectRatio(aspectRatio: 4 / 3, child: VideoPlayer(vc)));
      case 5: // تكبير: تملأ الشاشة مع قص الأطراف دون تشويه
        return ClipRect(
          child: SizedBox.expand(
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(width: sz.width, height: sz.height, child: VideoPlayer(vc)),
            ),
          ),
        );
      default:
        return Center(child: AspectRatio(aspectRatio: native, child: VideoPlayer(vc)));
    }
  }

  Future<void> _openAspect() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kCardDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: EdgeInsets.fromLTRB(18, 18, 18, 8),
              child: Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('نسبة العرض'), style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
            ),
            for (var i = 0; i < _aspectNames.length; i++)
              ListTile(
                leading: Icon(_aspect == i ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: kMagenta),
                title: Text(_aspectNames[i], style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                onTap: () => Navigator.of(ctx).pop(i),
              ),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _aspect = picked);
    try {
      await (await SharedPreferences.getInstance()).setInt('live_aspect', picked);
    } catch (_) {}
  }

  /// لوحة جانبية (يمين الشاشة) بدل النافذة السفلية.
  Future<T?> _sidePanel<T>(WidgetBuilder builder) {
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: tr('إغلاق'),
      barrierColor: Colors.black45,
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (ctx, _, __) {
        final w = MediaQuery.of(ctx).size.width;
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: kCardDark.withValues(alpha: .97),
            child: SizedBox(
              width: math.min(math.max(w * .53, 300.0), 720.0),
              height: double.infinity,
              child: builder(ctx),
            ),
          ),
        );
      },
    );
  }

  Widget _optTile(String label, bool selected, VoidCallback onTap, {bool autofocus = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: selected ? kSurfaceHi : kSurface,
        borderRadius: BorderRadius.circular(28),
        child: InkWell(
          borderRadius: BorderRadius.circular(28),
          autofocus: autofocus,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(children: [
              SizedBox(width: 24, child: selected ? const Icon(Icons.check_rounded, color: Colors.white, size: 20) : null),
              const SizedBox(width: 6),
              Expanded(
                child: Text(label, style: TextStyle(color: selected ? Colors.white : Colors.white70, fontSize: 15, fontWeight: selected ? FontWeight.w800 : FontWeight.w600)),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// لوحة «التفضيلات» (زر HD): المصدر + جودة الفيديو. جزء من الصفحة: يتقلّص المشغّل بجانبها.
  /// تظهر الأعمدة المدعومة فعلاً فقط، فلا تُفتح إن لم يوجد سيرفر ثانٍ ولا جودات.
  Future<void> _openPrefs() async {
    String? remembered;
    try {
      remembered = (await SharedPreferences.getInstance()).getString('srv_${_ch['id']}');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _prefsRemembered = remembered;
      _prefsOpen = true;
    });
  }

  void _closePrefs() {
    if (_prefsOpen && mounted) setState(() => _prefsOpen = false);
  }

  Widget _prefsPanel(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    final panelW = w < 600 ? w * .8 : math.min(math.max(w * .53, 300.0), 720.0);
    final srcs = HaService.urlsOf(_ch);
    final remembered = _prefsRemembered;
    final auto = remembered == null || remembered.isEmpty;
    final multiSrv = srcs.length > 1;
    final multiQ = _variants.length > 1 && _masterUrl != null;
    Widget col(String title, List<Widget> items) => Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(title, style: const TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w700)),
        ),
        ...items,
      ]),
    );
    return SizedBox(
      width: panelW,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Material(
          color: kBg,
          child: SafeArea(
            left: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('التفضيلات'), style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 16),
                Expanded(
                  child: SingleChildScrollView(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      col(tr('المصدر'), multiSrv
                          ? [
                        _optTile(tr('تلقائي'), auto, () {
                          _closePrefs();
                          _applyServer('');
                        }, autofocus: true),
                        for (var i = 0; i < srcs.length; i++)
                          _optTile('Server ${i + 1}', !auto && remembered == UrlScrub.fp(srcs[i]), () {
                            _closePrefs();
                            _applyServer(srcs[i]);
                          }),
                      ]
                      // مصدر واحد فقط: نعرضه كما هو دون خيارات وهمية
                          : [_optTile('Server 1', true, _closePrefs, autofocus: true)]),
                      const SizedBox(width: 14),
                      col(tr('اختر جودة الفيديو'), multiQ
                          ? [
                        _optTile(tr('تلقائي'), _qualityLabel == null, () {
                          _closePrefs();
                          _applyQuality('');
                        }, autofocus: !multiSrv),
                        for (final v in _variants)
                          _optTile(v.label, _qualityLabel == v.label, () {
                            _closePrefs();
                            _applyQuality(v.url);
                          }),
                      ]
                      // لا جودات متعددة في هذا الرابط: تلقائي فقط
                          : [_optTile(tr('تلقائي'), true, _closePrefs)]),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _applyServer(String picked) async {
    final cur = _masterUrl ?? (_urls.isEmpty ? '' : _urls[_u]);
    final prefs = await SharedPreferences.getInstance();
    if (picked.isEmpty) {
      await prefs.remove('srv_${_ch['id']}'); // العودة للترتيب التلقائي
      _savePos();
      await _open();
      return;
    }
    if (picked == cur) return;
    await prefs.setString('srv_${_ch['id']}', UrlScrub.fp(picked)); // نتذكّر الاختيار (بصمة فقط)
    _savePos();
    await _open(preferUrl: picked);
  }

  Future<void> _applyQuality(String picked) async {
    if (_masterUrl == null) return;
    _savePos();
    if (picked.isEmpty) {
      setState(() => _qualityLabel = null);
      await _open(preferUrl: _masterUrl, keepQuality: true);
    } else {
      final v = _variants.where((x) => x.url == picked);
      if (v.isEmpty) return;
      setState(() => _qualityLabel = v.first.label);
      await _open(preferUrl: picked, keepQuality: true);
    }
  }

  /// «قائمتي»: قنوات القائمة الحالية + المفضلة، مع الانتقال لأي قناة منها.
  Future<void> _openMyList() async {
    List<String> favIds = <String>[];
    List<Map<String, dynamic>> all = <Map<String, dynamic>>[];
    try {
      favIds = (await SharedPreferences.getInstance()).getStringList('favs') ?? <String>[];
    } catch (_) {}
    try {
      all = await HaService.channels();
    } catch (_) {}
    if (!mounted) return;
    final favSet = favIds.toSet();
    final favs = all.where((c) => favSet.contains('${c['id']}')).toList();
    final curId = '${_ch['id']}';
    final res = await showDialog<_ListPick>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black87,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: kBg,
        child: _ChannelPanel(
          current: all.isNotEmpty ? all : _list,
          favorites: favs,
          currentId: curId,
          previewController: _c,
          bouquets: widget.bouquets,
          bouquetLogos: widget.bouquetLogos,
          onPick: (l, i) => Navigator.of(ctx).pop(_ListPick(l, i)),
        ),
      ),
    );
    if (res == null || !mounted) return;
    if (res.index < 0 || res.index >= res.list.length) return;
    if ('${res.list[res.index]['id']}' == curId) return; // القناة الحالية: نبقيها كما هي
    _savePos();
    setState(() {
      _list = res.list;
      _i = res.index;
      _loading = true;
      _failed = false;
      _status = tr('جارٍ الاتصال بالبث…');
    });
    _open();
  }

  /// مفاتيح الريموت (Android TV): تشغيل/إيقاف، قناة +/−، وأسهم أعلى/أسفل لتغيير القناة عند إخفاء الأدوات.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!_isLive || e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.mediaPlayPause || k == LogicalKeyboardKey.mediaPlay || k == LogicalKeyboardKey.mediaPause) {
      final c = _c;
      if (!_locked && _mpdActive && _mpd != null) {
        unawaited(_toggleVideoPlayback());
        _bump();
      } else if (!_locked && c != null && c.value.isInitialized) {
        c.value.isPlaying ? c.pause() : c.play();
        _bump();
      }
      return KeyEventResult.handled;
    }
    if (_prefsOpen) return KeyEventResult.ignored; // اللوحة مفتوحة: التنقل بالأسهم داخلها
    if (_locked) {
      if (!_controls) {
        _bump(); // أي زر يُظهر زر فك القفل
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.channelUp || k == LogicalKeyboardKey.mediaTrackNext) {
      _go(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.channelDown || k == LogicalKeyboardKey.mediaTrackPrevious) {
      _go(-1);
      return KeyEventResult.handled;
    }
    if (!_controls) {
      if (k == LogicalKeyboardKey.arrowDown) {
        _go(1);
      } else if (k == LogicalKeyboardKey.arrowUp) {
        _go(-1);
      } else {
        _bump(); // موافق / يمين / يسار: إظهار الأدوات
      }
      return KeyEventResult.handled;
    }
    _bump();
    return KeyEventResult.ignored;
  }

  Widget _liveLoader(VideoPlayerController? vc) {
    final msg = _loading ? (_status ?? tr('جارٍ الاتصال بالبث…')) : tr('جارٍ التخزين المؤقت…');
    return IgnorePointer(
      child: LiveLoader(name: '${_ch['name']}', message: msg, since: _loading ? _loadStart : null),
    );
  }

  Widget _pill(String text, VoidCallback onTap) {
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(7), side: const BorderSide(color: Colors.white70, width: 1.3));
    return Material(
      color: Colors.black.withValues(alpha: .45),
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: () {
          onTap();
          if (mounted) _bump();
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 30),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _labelBtn(IconData icon, String label, VoidCallback onTap) {
    // أزرار سفلية بلا خلفية (أيقونة + نص أبيض) كالتصميم المرجعي
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          onTap();
          if (mounted) _bump();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: Colors.white, size: 24),
            const SizedBox(width: 9),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }

  Widget _liveControls(VideoPlayerController? c) {
    if (PipService.inPip.value) return const SizedBox.shrink(); // PiP النظام: الفيديو فقط
    final pad = MediaQuery.of(context).padding;
    if (_locked) {
      // القفل: كل الأزرار معطّلة؛ لمس الشاشة يُظهر زر فك القفل فقط
      return IgnorePointer(
        ignoring: !_controls,
        child: AnimatedOpacity(
          opacity: _controls ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.only(left: pad.left + 28),
              child: _cbtn(Icons.lock_rounded, tr('فك القفل'), () => setState(() => _locked = false), size: 28, box: 58, autofocus: true),
            ),
          ),
        ),
      );
    }
    final playing = c?.value.isPlaying ?? false;
    final buffering = c?.value.isBuffering ?? false;
    final multi = _list.length > 1;
    final canExt = _canExternal;
    final status = _failed
        ? tr('تعذّر الاتصال بالبث')
        : _loading
        ? (_status ?? tr('جارٍ الاتصال بالبث…'))
        : buffering
        ? tr('جارٍ التخزين المؤقت…')
        : (c != null && !playing)
        ? tr('متوقف مؤقتاً')
        : tr('متصل');
    return IgnorePointer(
      ignoring: !_controls,
      child: AnimatedOpacity(
        opacity: _controls ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: [
              // ---- الشريط العلوي: رجوع + اسم القناة + قفل / Cast / قائمة / PiP / HD
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: EdgeInsets.fromLTRB(pad.left + 12, pad.top + 8, pad.right + 12, 28),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black.withValues(alpha: .8), Colors.transparent],
                    ),
                  ),
                  child: Row(
                    children: [
                      _topIcon(Icons.chevron_left_rounded, tr('رجوع'), _back, bump: false, size: 38),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${_ch['name']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _topIcon(Icons.lock_outline_rounded, tr('قفل الشاشة'), () => setState(() {
                        _locked = true;
                        _prefsOpen = false;
                      })),
                      if (canExt) ...[
                        const SizedBox(width: 6),
                        // مشغّل خارجي (ليس Cast): أيقونة Cast تُضاف فقط عند وجود إرسال حقيقي لجهاز
                        _topIcon(Icons.open_in_new_rounded, tr('مشغّل خارجي'), _openExternal),
                      ],
                      if (multi) ...[
                        const SizedBox(width: 6),
                        _topIcon(Icons.video_library_outlined, tr('قائمة القنوات'), _openMyList),
                      ],
                      const SizedBox(width: 6),
                      _topBtn(const CustomPaint(size: Size(28, 28), painter: _PipIconPainter()), 'Picture in Picture', _toFloating, bump: false),
                      const SizedBox(width: 10),
                      _pill(_qualityLabel ?? 'HD', _openPrefs),
                    ],
                  ),
                ),
              ),
              // ---- الوسط: القناة السابقة / تشغيل-إيقاف (أو المؤشر أثناء التحميل) / القناة التالية، أيقونات بلا إطار
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (multi) _topIcon(Icons.skip_previous_rounded, tr('القناة السابقة'), () => _go(-1), size: 36),
                    if (multi) const SizedBox(width: 24),
                    SizedBox(
                      width: 96,
                      height: 76,
                      child: (c != null && !_loading && !buffering)
                          ? _topIcon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, playing ? tr('إيقاف مؤقت') : tr('تشغيل'), _toggleVideoPlayback, size: 60)
                          : null,
                    ),
                    if (multi) const SizedBox(width: 24),
                    if (multi) _topIcon(Icons.skip_next_rounded, tr('القناة التالية'), () => _go(1), size: 36),
                  ],
                ),
              ),
              // ---- الأسفل: شارة مباشر + حالة الاتصال، ثم الأزرار النصية
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: EdgeInsets.fromLTRB(pad.left + 16, 30, pad.right + 16, pad.bottom + 12),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black.withValues(alpha: .8)],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: kLive, borderRadius: BorderRadius.circular(6)),
                          child:  Text(tr('مباشر'), style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900)),
                        ),
                        // حالة الاتصال الفعلية تظهر فقط أثناء التحميل أو التخزين المؤقت أو الفشل
                        if (_failed || _loading || buffering) ...[
                          const SizedBox(width: 10),
                          Expanded(child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12))),
                        ],
                      ]),
                      const SizedBox(height: 14),
                      ClipRRect(
                        borderRadius: const BorderRadius.all(Radius.circular(2)),
                        child: const LinearProgressIndicator(value: 1, minHeight: 4, color: Colors.white, backgroundColor: Colors.white24),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 22,
                              runSpacing: 8,
                              children: [
                                _labelBtn(Icons.comment_outlined, tr('الترجمة والصوت'), _openAudioSettings),
                                _labelBtn(Icons.aspect_ratio_outlined, tr('نسبة العرض'), _cycleAspect),
                                _labelBtn(_isFavorite ? Icons.bookmark_remove_outlined : Icons.bookmark_add_outlined, tr('قائمتي'), _toggleFavorite),
                                if (!_full) _topIcon(Icons.flag_outlined, tr('إبلاغ'), _report, size: 26),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          if (!_full && MediaQuery.of(context).orientation == Orientation.portrait) _topIcon(Icons.fullscreen_rounded, tr('ملء الشاشة'), _toggleFull, size: 30, bump: false),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// زر دائري شبه شفاف موحّد الشكل لكل أزرار التحكم.
  /// أيقونة علوية بلا خلفية (أبيض خالص كالتصميم المرجعي)، بمساحة لمس 44 للهاتف والريموت.
  Widget _topIcon(IconData icon, String tip, VoidCallback onTap, {bool bump = true, double size = 28}) =>
      _topBtn(Icon(icon, color: Colors.white, size: size), tip, onTap, bump: bump);

  Widget _topBtn(Widget child, String tip, VoidCallback onTap, {bool bump = true}) {
    return Tooltip(
      message: tip,
      child: InkResponse(
        radius: 24,
        onTap: () {
          onTap();
          if (bump && mounted) _bump();
        },
        child: SizedBox(width: 44, height: 44, child: Center(child: child)),
      ),
    );
  }

  Widget _cbtn(IconData icon, String tip, VoidCallback onTap, {double size = 22, double box = 44, Color? bg, bool bump = true, bool autofocus = false}) {
    return Tooltip(
      message: tip,
      child: Material(
        color: bg ?? Colors.black.withValues(alpha: .45),
        shape: const CircleBorder(side: BorderSide(color: Colors.white24, width: 1)),
        child: InkWell(
          customBorder: const CircleBorder(),
          autofocus: autofocus,
          onTap: () {
            onTap();
            if (bump && mounted) _bump();
          },
          child: SizedBox(width: box, height: box, child: Icon(icon, color: Colors.white, size: size)),
        ),
      ),
    );
  }

  Widget _controlsLayer(VideoPlayerController? c) {
    if (_isLive) return _liveControls(c); // القنوات المباشرة: الواجهة الجديدة (الأفلام تبقى كما هي)
    final pad = MediaQuery.of(context).padding;
    final playing = c?.value.isPlaying ?? false;
    final live = !HaService.isVod(_ch);
    final hasSeek = !live && c != null && c.value.duration.inSeconds > 0;
    final multi = _list.length > 1;
    return IgnorePointer(
      ignoring: !_controls,
      child: AnimatedOpacity(
        opacity: _controls ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: Stack(
          children: [
            // ---- الشريط العلوي: رجوع + اسم القناة + شارة مباشر
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(pad.left + 12, pad.top + 8, pad.right + 12, 28),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black.withValues(alpha: .8), Colors.transparent],
                  ),
                ),
                child: Row(
                  children: [
                    _cbtn(Icons.arrow_back_rounded, tr('رجوع'), _back, bump: false),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '${_ch['name']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (live) ...[
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: const Color(0xFFFF2D55), borderRadius: BorderRadius.circular(5)),
                        child: const Text('LIVE', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: .5)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            // ---- الأزرار الوسطى: السابق / تشغيل-إيقاف / التالي
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (multi) _cbtn(Icons.skip_previous_rounded, tr('السابق'), () => _go(-1), size: 30, box: 52),
                  if (multi) const SizedBox(width: 28),
                  if (c != null)
                    _cbtn(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      playing ? tr('إيقاف مؤقت') : tr('تشغيل'),
                      _toggleVideoPlayback,
                      size: 44,
                      box: 74,
                      bg: kViolet.withValues(alpha: .85),
                    ),
                  if (multi) const SizedBox(width: 28),
                  if (multi) _cbtn(Icons.skip_next_rounded, tr('التالي'), () => _go(1), size: 30, box: 52),
                ],
              ),
            ),
            // ---- الشريط السفلي: شريط التقدم (للأفلام) + أزرار الخيارات + ملء الشاشة
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(pad.left + 16, 30, pad.right + 16, pad.bottom + 12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black.withValues(alpha: .8)],
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasSeek)
                      VideoProgressIndicator(
                        c!,
                        allowScrubbing: true,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        colors: const VideoProgressColors(playedColor: kMagenta, bufferedColor: Colors.white24, backgroundColor: Colors.white12),
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              if (!live) _cbtn(_subSrt != null ? Icons.closed_caption_rounded : Icons.closed_caption_off_rounded, tr('الترجمة'), _openSubs),
                              if (_audioTracks.length > 1) _cbtn(Icons.audiotrack_rounded, tr('لغة الصوت'), _openAudio),
                              if (_variants.length > 1) _cbtn(Icons.high_quality_rounded, tr('الجودة'), _openQuality),
                              if (HaService.urlsOf(_ch).length > 1) _cbtn(Icons.dns_rounded, tr('مصادر التشغيل'), _openServers),
                              _cbtn(Icons.flag_outlined, tr('إبلاغ'), _report),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        _cbtn(_full ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, tr('ملء الشاشة'), _toggleFull, size: 26, bump: false),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


// ====================================================================== نافذة اختيار الترجمة
class SubsSheet extends StatefulWidget {
  const SubsSheet({
    required this.itemId,
    required this.season,
    required this.episode,
    required this.activeLabel,
    required this.delayMs,
    required this.onPick,
    required this.onOff,
    required this.onDelay,
  });

  final dynamic itemId; // الفيلم، أو صف المسلسل للحلقات
  final int season;
  final int episode;
  final String? activeLabel;
  final int delayMs;
  final Future<void> Function(String srt, String label) onPick;
  final Future<void> Function() onOff;
  final Future<void> Function(int ms) onDelay;

  @override
  State<SubsSheet> createState() => _SubsSheetState();
}

class _SubsSheetState extends State<SubsSheet> {
  static const _langs = <String, String>{'ar': 'العربية', 'en': 'English', 'fr': 'Français', 'tr': 'Türkçe', 'es': 'Español'};
  static const _providers = <String, String>{'opensubtitles': 'OpenSubtitles', 'subdl': 'SubDL', 'wyzie': 'Wyzie'};

  Set<String> _sel = <String>{'ar', 'en'};
  List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  bool _loading = true;
  String? _note;
  String? _busy; // مرجع الملف قيد التنزيل
  late int _delay = widget.delayMs;
  late String? _active = widget.activeLabel;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final p = await SharedPreferences.getInstance();
    final saved = (p.getString('sub_langs') ?? 'ar,en').split(',').where(_langs.containsKey).toSet();
    if (saved.isNotEmpty) _sel = saved;
    await _search();
  }

  Future<void> _search() async {
    if (_sel.isEmpty) return;
    setState(() {
      _loading = true;
      _note = null;
    });
    try {
      final order = _langs.keys.where(_sel.contains).join(',');
      final j = await HaService.subsSearch(widget.itemId, season: widget.season, episode: widget.episode, lang: order);
      if (!mounted) return;
      final items = (j['items'] is List ? j['items'] as List : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      String? note = j['success'] == true ? '${j['note'] ?? ''}' : '${j['message'] ?? tr('تعذّر البحث عن الترجمة')}';
      if (items.isEmpty && (note ?? '').isEmpty) {
        final failed = (j['providers'] is List ? j['providers'] as List : const []).whereType<Map>().where((m) => m['ok'] != true).length;
        note = failed > 0 ? tr('تعذّر الوصول لبعض المصادر ولم تُوجد ترجمة') : tr('لا توجد ترجمة لهذا العمل باللغات المختارة');
      }
      setState(() {
        _items = items;
        _note = (note ?? '').isEmpty ? null : note;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() {
        _loading = false;
        _note = e is HaException ? e.message : tr('تعذّر البحث عن الترجمة');
      });
    }
  }

  Future<void> _toggleLang(String k) async {
    setState(() {
      if (!_sel.remove(k)) _sel.add(k);
    });
    final p = await SharedPreferences.getInstance();
    await p.setString('sub_langs', _sel.join(','));
    _search();
  }

  Future<void> _pickLocalFile() async {
    try {
      // file_picker 12+ API: single-file selection returns PlatformFile?
      // Read bytes on demand (withData was removed in file_picker 13).
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['srt', 'vtt', 'ass', 'ssa', 'txt'],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        setState(() => _note = tr('تعذّر قراءة ملف الترجمة'));
        return;
      }
      final converted = SubUtils.toSrt(SubUtils.decodeBytes(bytes));
      if (converted.trim().isEmpty) {
        setState(() => _note = tr('ملف الترجمة فارغ أو غير مدعوم'));
        return;
      }
      await widget.onPick(converted, file.name);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _note = tr('تعذّر فتح ملف الترجمة'));
    }
  }

  Future<void> _pick(Map<String, dynamic> it) async {
    if (_busy != null) return;
    setState(() {
      _busy = '${it['ref']}';
      _note = null;
    });
    try {
      final srt = await HaService.subsFile('${it['provider']}', '${it['ref']}', '${it['lang']}');
      final label = '${_langs['${it['lang']}'] ?? it['lang']} · ${_providers['${it['provider']}'] ?? it['provider']}';
      await widget.onPick(srt, label);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() {
        _busy = null;
        _note = e is HaException ? e.message : tr('تعذّر تحميل هذه الترجمة، جرّب غيرها');
      });
    }
  }

  String _fmt(int ms) => '${ms >= 0 ? '+' : '-'}${(ms.abs() / 1000).toStringAsFixed(1)} ${tr('ث')}';

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .72),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 18, 6),
            child: Text(tr('الترجمة'), style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _pickLocalFile,
                icon: const Icon(Icons.folder_open_rounded),
                label: Text(tr('اختيار ملف ترجمة من الجهاز')),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Wrap(spacing: 8, children: [
              for (final e in _langs.entries)
                FilterChip(
                  label: Text(e.value),
                  selected: _sel.contains(e.key),
                  onSelected: (_) => _toggleLang(e.key),
                  selectedColor: kMagenta.withValues(alpha: .35),
                  labelStyle: const TextStyle(color: Colors.white),
                  backgroundColor: Colors.white10,
                  checkmarkColor: Colors.white,
                ),
            ]),
          ),
          if (_active != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
              child: Row(children: [
                Expanded(child: Text(trp('الحالية: {x}', {'x': _active}), style: const TextStyle(color: kMuted, fontSize: 13))),
                IconButton(
                  tooltip: tr('أبكر 0.5 ث'),
                  onPressed: () async {
                    _delay -= 500;
                    await widget.onDelay(_delay);
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.white70),
                ),
                Text(_fmt(_delay), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                IconButton(
                  tooltip: tr('أبطأ 0.5 ث'),
                  onPressed: () async {
                    _delay += 500;
                    await widget.onDelay(_delay);
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.add_circle_outline_rounded, color: Colors.white70),
                ),
                TextButton(
                  onPressed: () async {
                    await widget.onOff();
                    if (mounted) setState(() => _active = null);
                  },
                  child:  Text(tr('إيقاف')),
                ),
              ]),
            ),
          if (_note != null)
            Padding(padding: const EdgeInsets.fromLTRB(18, 10, 18, 0), child: Text(_note!, style: const TextStyle(color: Color(0xFFFF8FA3), fontSize: 13, height: 1.5))),
          const SizedBox(height: 6),
          Flexible(
            child: _loading
                ? const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator(color: kMagenta)))
                : ListView.builder(
              shrinkWrap: true,
              itemCount: _items.length,
              itemBuilder: (_, i) {
                final it = _items[i];
                final busy = _busy == '${it['ref']}';
                final label = '${it['label'] ?? ''}'.trim();
                return ListTile(
                  dense: true,
                  leading: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(8)),
                    child: Text(_langs['${it['lang']}'] ?? '${it['lang']}', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  ),
                  title: Text(label.isEmpty ? trp('ترجمة {n}', {'n': i + 1}) : label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13.5)),
                  subtitle: Text(_providers['${it['provider']}'] ?? '${it['provider']}', style: const TextStyle(color: kMuted, fontSize: 12)),
                  trailing: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: kMagenta)) : null,
                  onTap: () => _pick(it),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }
}


// ====================================================================== «قائمتي»: القنوات والمفضلة
class _ListPick {
  const _ListPick(this.list, this.index);
  final List<Map<String, dynamic>> list;
  final int index;
}

class _ChannelPanel extends StatefulWidget {
  const _ChannelPanel({
    required this.current,
    required this.favorites,
    required this.currentId,
    required this.previewController,
    required this.bouquets,
    required this.bouquetLogos,
    required this.onPick,
  });
  final List<Map<String, dynamic>> current;
  final List<Map<String, dynamic>> favorites;
  final String currentId;
  final VideoPlayerController? previewController;
  final List<String> bouquets; // ترتيب الباقات كما في صفحة التلفاز
  final Map<String, String> bouquetLogos; // شعارات الباقات الحقيقية
  final void Function(List<Map<String, dynamic>> list, int index) onPick;

  @override
  State<_ChannelPanel> createState() => _ChannelPanelState();
}

class _ChannelPanelState extends State<_ChannelPanel> {
  static const double _chExtent = 74;
  static const double _catExtent = 62; // عنصر 54 + هامش 4 فوق وتحت

  final Map<String, List<Map<String, dynamic>>> _byCat = <String, List<Map<String, dynamic>>>{};
  final Map<String, String> _catLogo = <String, String>{};
  List<String> _cats = <String>[];
  String? _category;
  bool _favoritesOnly = false;
  bool _searching = false;
  String _q = '';
  Map<String, dynamic>? _currentCh;
  late final ScrollController _chCtrl;
  late final ScrollController _catCtrl;

  static String _catOf(Map<String, dynamic> c) {
    final v = '${c['category'] ?? ''}'.trim();
    return v.isEmpty ? 'عامة' : v;
  }

  @override
  void initState() {
    super.initState();
    // تجميع القنوات بحسب الباقة مرة واحدة (لا في كل إعادة رسم)
    for (final ch in widget.current) {
      _byCat.putIfAbsent(_catOf(ch), () => <Map<String, dynamic>>[]).add(ch);
      if ('${ch['id']}' == widget.currentId) _currentCh = ch;
    }
    final ordered = <String>[
      for (final b in widget.bouquets)
        if (_byCat.containsKey(b)) b,
    ];
    for (final k in _byCat.keys) {
      if (!ordered.contains(k)) ordered.add(k);
    }
    _cats = ordered;
    for (final cat in _cats) {
      final given = (widget.bouquetLogos[cat] ?? '').trim();
      if (given.startsWith('http://') || given.startsWith('https://')) {
        _catLogo[cat] = given;
      } else {
        final withLogo = _byCat[cat]!.where((c) => '${c['logo_url'] ?? ''}'.trim().isNotEmpty);
        _catLogo[cat] = withLogo.isEmpty ? '' : '${withLogo.first['logo_url']}';
      }
    }
    // نفتح على باقة القناة الجارية ونمرّر القائمة إليها
    final cur = _currentCh;
    _category = cur != null ? _catOf(cur) : (_cats.isEmpty ? null : _cats.first);
    final list = _byCat[_category] ?? const <Map<String, dynamic>>[];
    final ci = list.indexWhere((c) => '${c['id']}' == widget.currentId);
    final catIdx = _category == null ? 0 : _cats.indexOf(_category!) + 1; // +1 لعنصر «قائمتي»
    _chCtrl = ScrollController(initialScrollOffset: math.max(0, ci - 2) * _chExtent);
    _catCtrl = ScrollController(initialScrollOffset: math.max(0, catIdx - 2) * _catExtent);
  }

  @override
  void dispose() {
    _chCtrl.dispose();
    _catCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _source => _favoritesOnly ? widget.favorites : (_byCat[_category] ?? const <Map<String, dynamic>>[]);

  void _pickCategory(String? name, {required bool favorites}) {
    setState(() {
      _favoritesOnly = favorites;
      _category = name;
      _q = '';
      _searching = false;
    });
    if (_chCtrl.hasClients) _chCtrl.jumpTo(0);
  }

  Widget _catTile(String name, {required bool selected, required bool favorites}) {
    final logo = _catLogo[name] ?? '';
    return _PanelTile(
      height: 54,
      selected: selected,
      onTap: () => _pickCategory(favorites ? null : name, favorites: favorites),
      child: Row(children: [
        if (favorites)
          const SizedBox(width: 48, height: 42, child: Icon(Icons.favorite_rounded, color: Colors.white, size: 28))
        else
          ChannelLogo(name: name, url: logo.isEmpty ? null : logo, size: 48),
        const SizedBox(width: 12),
        Expanded(child: Text(favorites ? tr('قائمتي') : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700))),
      ]),
    );
  }

  Widget _chTile(Map<String, dynamic> ch, List<Map<String, dynamic>> source) {
    final selected = '${ch['id']}' == widget.currentId;
    return _PanelTile(
      height: 66,
      selected: selected,
      autofocus: selected,
      onTap: () => widget.onPick(source, source.indexOf(ch)),
      child: Row(children: [
        ChannelLogo(name: '${ch['name']}', url: ch['logo_url'] as String?, size: 54),
        const SizedBox(width: 14),
        Expanded(
          child: Text('${ch['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: selected ? FontWeight.w800 : FontWeight.w600)),
        ),
        if (selected) Container(width: 9, height: 9, decoration: const BoxDecoration(color: kRed, shape: BoxShape.circle)),
      ]),
    );
  }

  Widget _channelsColumn(List<Map<String, dynamic>> source, List<Map<String, dynamic>> filtered) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
        child: Row(children: [
          Expanded(
            child: _searching
                ? TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _q = v),
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: tr('بحث في القنوات'),
                hintStyle: const TextStyle(color: Colors.white54),
                isDense: true,
                filled: true,
                fillColor: Colors.white10,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
              ),
            )
                : Text(_favoritesOnly ? tr('قائمتي') : (_category ?? ''), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 15, fontWeight: FontWeight.w700)),
          ),
          IconButton(
            tooltip: tr('بحث'),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _q = '';
            }),
            icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded, color: Colors.white70),
          ),
        ]),
      ),
      Expanded(
        child: filtered.isEmpty
            ? Center(child: Text(_favoritesOnly ? tr('لا توجد قنوات مفضلة') : tr('لا توجد قنوات'), style: const TextStyle(color: Colors.white54)))
            : ListView.builder(
          controller: _chCtrl,
          itemExtent: _chExtent,
          itemCount: filtered.length,
          itemBuilder: (_, i) => _chTile(filtered[i], source),
        ),
      ),
    ]);
  }

  Widget _previewColumn() {
    final c = widget.previewController;
    final cur = _currentCh;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ColoredBox(
              color: Colors.black,
              child: (c != null && c.value.isInitialized)
                  ? Center(child: AspectRatio(aspectRatio: c.value.aspectRatio > 0 ? c.value.aspectRatio : 16 / 9, child: VideoPlayer(c)))
                  : const Center(child: Icon(Icons.live_tv_rounded, color: Colors.white24, size: 56)),
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (cur != null) ...[
          Text('${cur['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(color: kLive, borderRadius: BorderRadius.circular(5)),
              child:  Text(tr('مباشر'), style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900)),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(_catOf(cur), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 13))),
          ]),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    final q = _q.trim().toLowerCase();
    final filtered = q.isEmpty
        ? source
        : <Map<String, dynamic>>[
      for (final ch in source)
        if ('${ch['name']}'.toLowerCase().contains(q)) ch,
    ];
    return SafeArea(
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          children: [
            Expanded(
              flex: 22,
              child: ListView(
                controller: _catCtrl,
                itemExtent: _catExtent,
                padding: const EdgeInsets.only(top: 8),
                children: [
                  _catTile(tr('قائمتي'), selected: _favoritesOnly, favorites: true),
                  for (final cat in _cats) _catTile(cat, selected: !_favoritesOnly && _category == cat, favorites: false),
                ],
              ),
            ),
            const VerticalDivider(width: 1, color: Colors.white24),
            Expanded(flex: 34, child: _channelsColumn(source, filtered)),
            Expanded(flex: 36, child: _previewColumn()),
          ],
        ),
      ),
    );
  }
}

/// عنصر قائمة بحلقة تركيز بيضاء للريموت وتحديد ناعم.
class _PanelTile extends StatefulWidget {
  const _PanelTile({required this.height, required this.selected, required this.onTap, required this.child, this.autofocus = false});
  final double height;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_PanelTile> createState() => _PanelTileState();
}

class _PanelTileState extends State<_PanelTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        autofocus: widget.autofocus,
        onTap: widget.onTap,
        onFocusChange: (f) => setState(() => _focused = f),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: widget.height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: (widget.selected || _focused) ? kSurfaceHi : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _focused ? Colors.white : Colors.transparent, width: 2),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// أيقونة PiP كما في التصميم المرجعي: مستطيل بنافذة صغيرة في الزاوية السفلية اليسرى وسهم يتجه إليها.
class _PipIconPainter extends CustomPainter {
  const _PipIconPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * .085
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // الإطار الخارجي
    canvas.drawRRect(RRect.fromLTRBR(w * .06, h * .16, w * .94, h * .84, Radius.circular(w * .12)), paint);
    // النافذة الصغيرة (أسفل اليسار)
    canvas.drawLine(Offset(w * .06, h * .56), Offset(w * .46, h * .56), paint);
    canvas.drawLine(Offset(w * .46, h * .56), Offset(w * .46, h * .84), paint);
    // السهم (أعلى اليمين نحو النافذة الصغيرة)
    canvas.drawLine(Offset(w * .80, h * .30), Offset(w * .58, h * .52), paint);
    canvas.drawLine(Offset(w * .58, h * .52), Offset(w * .58, h * .35), paint);
    canvas.drawLine(Offset(w * .58, h * .52), Offset(w * .75, h * .52), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
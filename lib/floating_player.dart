// floating_player.dart — نافذة البث العائمة (PiP داخل التطبيق).
// يتسلّم الـcontroller الجاري من PlayerPage دون فتح اتصال جديد، ويبقيه يعمل فوق كل الصفحات.
// لا يحتوي أي منطق خاص بـDRAMA: قنوات DRAMA/VAVOO/GENRAL لا تُرسَل إلى هنا (الزر مخفي لها في PlayerPage).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'ha_service.dart';
import 'main.dart' show navKey;
import 'pip_service.dart';
import 'player_page.dart';
import 'l10n.dart';

class FloatingPlayer extends ChangeNotifier {
  FloatingPlayer._();
  static final FloatingPlayer I = FloatingPlayer._();

  VideoPlayerController? controller;
  Map<String, dynamic>? channel;
  List<Map<String, dynamic>> channels = <Map<String, dynamic>>[];
  int index = 0;
  List<String> bouquets = <String>[];
  Map<String, String> bouquetLogos = <String, String>{};
  HaHeartbeat? _hb;

  /// 0 صغير، 1 متوسط، 2 كبير
  int sizeStep = 1;
  Offset? pos; // أعلى-يسار النافذة؛ null = الموضع الافتراضي (أسفل اليمين)

  bool get active => controller != null;

  /// يتسلّم المشغّل الجاري. المسؤولية عن إتلاف الـcontroller تنتقل إلى هنا.
  void show({
    required VideoPlayerController controller,
    required Map<String, dynamic> channel,
    required List<Map<String, dynamic>> channels,
    required int index,
    HaHeartbeat? heartbeat,
    List<String> bouquets = const <String>[],
    Map<String, String> bouquetLogos = const <String, String>{},
  }) {
    _release(notify: false);
    this.controller = controller;
    this.channel = channel;
    this.channels = channels;
    this.index = index;
    this.bouquets = bouquets;
    this.bouquetLogos = bouquetLogos;
    _hb = heartbeat;
    WakelockPlus.enable();
    PipService.setReady(true); // الخروج من التطبيق والنافذة تعمل → PiP النظام
    notifyListeners();
  }

  /// يغلق النافذة ويُتلف المشغّل. آمن للنداء أثناء البناء.
  void close() => _release(notify: true);

  void _release({required bool notify}) {
    final c = controller;
    controller = null;
    channel = null;
    _hb?.stop();
    _hb = null;
    if (c == null) return;
    WakelockPlus.disable();
    PipService.setReady(false);
    // نؤجّل الإتلاف والإشعار لما بعد الإطار كي لا يُستعمل controller بعد إتلافه ولا نستدعي setState أثناء البناء
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (notify) notifyListeners();
      c.dispose();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// العودة إلى المشغّل بملء الشاشة (يُغلق العائم ثم يفتح PlayerPage على نفس القناة).
  Future<void> expand() async {
    final ch = channel;
    if (ch == null) return;
    final list = channels;
    final i = index;
    final bq = bouquets;
    final bl = bouquetLogos;
    close();
    // ننتظر إطاراً واحداً ليُتلَف الـcontroller القديم قبل فتح اتصال جديد
    await WidgetsBinding.instance.endOfFrame;
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    navKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => PlayerPage(channels: list, index: i, bouquets: bq, bouquetLogos: bl)));
  }

  void cycleSize() {
    sizeStep = (sizeStep + 1) % 3;
    notifyListeners();
  }

  void moveTo(Offset p) {
    pos = p;
    notifyListeners();
  }
}

/// يوضع فوق الـNavigator في MaterialApp.builder.
class FloatingPlayerHost extends StatelessWidget {
  const FloatingPlayerHost({super.key});

  // عرض النافذة: نسبة من عرض الشاشة مع حدّ أقصى (صغير / متوسط / كبير)
  static const _fracs = <double>[.45, .62, .85];
  static const _caps = <double>[260, 340, 440];

  static double _cl(double v, double lo, double hi) => v < lo ? lo : (v > hi ? hi : v);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[FloatingPlayer.I, PipService.inPip]),
      builder: (context, _) {
        final fp = FloatingPlayer.I;
        final c = fp.controller;
        if (c == null) return const SizedBox.shrink();
        if (PipService.inPip.value) {
          // نافذة PiP الخاصة بالنظام: الفيديو وحده يغطي كل شيء
          return Positioned.fill(
            child: ColoredBox(
              color: Colors.black,
              child: ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: c,
                builder: (context, v, _) => v.isInitialized
                    ? Center(child: AspectRatio(aspectRatio: v.aspectRatio > 0 ? v.aspectRatio : 16 / 9, child: VideoPlayer(c)))
                    : const Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70))),
              ),
            ),
          );
        }
        final mq = MediaQuery.of(context);
        // احسب المساحة الآمنة أولاً؛ قد تكون الشاشة قصيرة بسبب أشرطة النظام
        // أو بسبب تغيّر الاتجاه. نقيّد العرض والارتفاع معاً حتى لا تتجاوز
        // نافذة PiP حدود الشاشة ولو بفارق كسري صغير.
        final safeWidth = math.max(120.0, mq.size.width - 16.0);
        final minY = mq.padding.top + 4.0;
        final availableHeight = math.max(68.0, mq.size.height - minY - mq.padding.bottom - 24.0);
        final desiredWidth = math.min(mq.size.width * _fracs[fp.sizeStep], _caps[fp.sizeStep]);
        final w = _cl(math.min(desiredWidth, math.min(safeWidth, availableHeight * 16 / 9)), 120, safeWidth);
        final h = w * 9 / 16;
        final maxX = _cl(mq.size.width - w - 8, 8, double.infinity);
        final maxY = _cl(mq.size.height - h - mq.padding.bottom - 8, minY, double.infinity);
        // الموضع الافتراضي: الزاوية السفلية اليمنى كما في التصميم المرجعي
        final def = Offset(maxX, maxY);
        final p = fp.pos ?? def;
        final left = _cl(p.dx, 8, maxX);
        final top = _cl(p.dy, minY, maxY);
        return Positioned(
          left: left,
          top: top,
          width: w,
          height: h,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: _Window(controller: c, onDrag: (d) => fp.moveTo(Offset(left + d.dx, top + d.dy))),
          ),
        );
      },
    );
  }
}

class _Window extends StatefulWidget {
  const _Window({required this.controller, required this.onDrag});
  final VideoPlayerController controller;
  final void Function(Offset delta) onDrag;

  @override
  State<_Window> createState() => _WindowState();
}

class _WindowState extends State<_Window> {
  bool _controls = true; // تظهر لحظة الفتح ثم تختفي لتبقى الصورة نظيفة
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _arm() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  void _toggle() {
    setState(() => _controls = !_controls);
    if (_controls) _arm();
  }

  Widget _btn(IconData icon, String tip, VoidCallback onTap) => Semantics(
        label: tip,
        button: true,
        child: InkWell(
          onTap: () {
            onTap();
            if (mounted && _controls) _arm();
          },
          customBorder: const CircleBorder(),
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: .6), shape: BoxShape.circle),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final fp = FloatingPlayer.I;
    final controller = widget.controller;
    return Material(
      color: Colors.black,
      elevation: 10,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (d) => widget.onDrag(d.delta),
        onTap: _toggle, // لمسة: إظهار/إخفاء الأزرار؛ التكبير بزر ملء الشاشة
        child: ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: controller,
          builder: (context, v, _) {
            return Stack(
              fit: StackFit.expand,
              children: [
                if (v.isInitialized && !v.hasError)
                  Center(
                    child: AspectRatio(
                      aspectRatio: v.aspectRatio > 0 ? v.aspectRatio : 16 / 9,
                      child: VideoPlayer(controller),
                    ),
                  ),
                if (v.hasError)
                   Center(
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(tr('انقطع البث'), textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, fontSize: 12)),
                    ),
                  )
                else if (!v.isInitialized || v.isBuffering)
                  const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70))),
                IgnorePointer(
                  ignoring: !_controls,
                  child: AnimatedOpacity(
                    opacity: _controls ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Stack(fit: StackFit.expand, children: [
                      Positioned(top: 4, right: 4, child: _btn(Icons.close_rounded, tr('إغلاق'), fp.close)),
                      Positioned(top: 4, left: 4, child: _btn(Icons.open_in_full_rounded, tr('ملء الشاشة'), fp.expand)),
                      Positioned(
                        bottom: 4,
                        left: 4,
                        child: _btn(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, v.isPlaying ? tr('إيقاف مؤقت') : tr('تشغيل'),
                            () => v.isPlaying ? controller.pause() : controller.play()),
                      ),
                      Positioned(bottom: 4, right: 4, child: _btn(Icons.aspect_ratio_rounded, tr('تغيير الحجم'), fp.cycleSize)),
                    ]),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

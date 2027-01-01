import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'l10n.dart';

/// شاشة بداية HA TV — نيون بنفسجي سينمائي، بدون أي حزم خارجية.
///
///   home: HaTvSplash(
///     next: const HomePage(),
///     onInit: () async { /* تحميل الإعدادات / التحقق من الكود */ },
///   )
class HaTvSplash extends StatefulWidget {
  const HaTvSplash({super.key, this.next, this.resolveNext, this.onInit})
      : assert(next != null || resolveNext != null, 'مرّر next أو resolveNext');

  /// صفحة ثابتة تُفتح بعد الشاشة.
  final Widget? next;

  /// أو دالة تحدد الصفحة بعد عمل غير متزامن (مثل التحقق من كود التفعيل).
  final Future<Widget> Function()? resolveNext;

  final Future<void> Function()? onInit;

  @override
  State<HaTvSplash> createState() => _HaTvSplashState();
}

const _kBg = Color(0xFF05020D);
const _kViolet = Color(0xFF8A3BFF);
const _kMagenta = Color(0xFFFF3DD0);
const _kBlue = Color(0xFF3B5BFF);
const _kIntro = 3.4; // أقل مدة للشاشة بالثواني

/// يحوّل الزمن (ثوانٍ) إلى تقدّم 0..1 بين a و b مع منحنى.
double _iv(double v, double a, double b, [Curve c = Curves.easeOutCubic]) =>
    c.transform(((v - a) / (b - a)).clamp(0.0, 1.0));

class _HaTvSplashState extends State<HaTvSplash> with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _t = ValueNotifier<double>(0);
  late final Ticker _ticker;
  bool _initDone = false;
  bool _navigated = false;
  Widget? _resolved;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: _kBg,
      systemNavigationBarIconBrightness: Brightness.light,
    ));
    Future<void>(() async {
      await widget.onInit?.call();
      if (widget.resolveNext != null) _resolved = await widget.resolveNext!();
    }).catchError((Object _) {}).whenComplete(() => _initDone = true);
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration d) {
    final s = d.inMicroseconds / 1e6;
    _t.value = s;
    if (!_navigated && _initDone && s >= _kIntro) {
      _navigated = true;
      _go();
    }
  }

  void _go() {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 650),
      pageBuilder: (_, __, ___) => _resolved ?? widget.next ?? const SizedBox.shrink(),
      transitionsBuilder: (_, anim, __, child) => FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
        child: child,
      ),
    ));
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBg,
      body: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth, h = c.maxHeight;
        return Stack(
          children: [
            Positioned.fill(child: CustomPaint(painter: _BackdropPainter(_t))),
            Positioned.fill(child: _AnimatedMoviePosters(t: _t)),
            Positioned.fill(child: CustomPaint(painter: _WavePainter(_t))),
            Positioned.fill(child: CustomPaint(painter: _LogoPainter(_t))),
            Positioned.fill(child: CustomPaint(painter: _SpinnerPainter(_t))),
            Positioned.fill(
              child: ValueListenableBuilder<double>(
                valueListenable: _t,
                builder: (_, s, __) => _texts(w, h, s),
              ),
            ),
          ],
        );
      }),
    );
  }

  Widget _texts(double w, double h, double s) {
    final word = _iv(s, .9, 1.6);
    final tag = _iv(s, 1.2, 1.8);
    final load = _iv(s, 1.4, 1.9, Curves.easeOut);
    final pulse = .65 + .35 * math.sin(s * 4);
    final credit = _iv(s, 2.2, 2.9, Curves.easeOut);

    return Stack(
      children: [
        // الاسم
        Positioned(
          top: h * .50,
          left: 0,
          right: 0,
          child: Center(
            child: Opacity(
              opacity: word,
              child: Transform.translate(
                offset: Offset(0, 26 * (1 - word)),
                child: Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'Ha ', style: TextStyle(color: Colors.white)),
                    TextSpan(
                      text: 'tv',
                      style: TextStyle(
                        foreground: Paint()
                          ..shader = const LinearGradient(
                            colors: [Color(0xFFC06BFF), Color(0xFF6A2BFF)],
                          ).createShader(const Rect.fromLTWH(0, 0, 120, 70)),
                      ),
                    ),
                  ]),
                  style: TextStyle(
                    fontSize: w * .19,
                    fontWeight: FontWeight.w900,
                    fontStyle: FontStyle.italic,
                    letterSpacing: -1,
                    height: 1,
                    shadows: [Shadow(color: _kViolet.withValues(alpha: .55), blurRadius: 26)],
                  ),
                ),
              ),
            ),
          ),
        ),
        // الشعار النصي
        Positioned(
          top: h * .625,
          left: 0,
          right: 0,
          child: Center(
            child: Opacity(
              opacity: tag,
              child: Transform.translate(
                offset: Offset(0, 12 * (1 - tag)),
                child: Text(
                  'Watch  •  Enjoy  •  Anytime',
                  style: TextStyle(
                    color: const Color(0xFFD3CBF0),
                    fontSize: w * .05,
                    fontStyle: FontStyle.italic,
                    letterSpacing: .6,
                  ),
                ),
              ),
            ),
          ),
        ),
        // Loading
        Positioned(
          top: h * .79,
          left: 0,
          right: 0,
          child: Center(
            child: Opacity(
              opacity: load * pulse,
              child: Text(
                'Loading...',
                style: TextStyle(color: Colors.white, fontSize: w * .042, letterSpacing: .4),
              ),
            ),
          ),
        ),
        // أيقونات سينمائية
        Positioned(
          top: h * .895,
          left: 0,
          right: 0,
          child: _iconsRow(w, s),
        ),
        // التوقيع
        Positioned(
          bottom: h * .022,
          left: 0,
          right: 0,
          child: Opacity(
            opacity: credit,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              textDirection: TextDirection.rtl,
              children:  [
                Text(tr('تطوير'), style: TextStyle(color: Color(0xFF8C82B3), fontSize: 11.5)),
                SizedBox(width: 8),
                Text(
                  'CHAOUKI HAMMAMI',
                  style: TextStyle(
                    color: Color(0xFFE6E0FA),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 2.8,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _iconsRow(double w, double s) {
    const icons = [
      Icons.movie_creation_outlined,
      Icons.tv_outlined,
      Icons.local_activity_outlined,
      Icons.play_circle_outline_rounded,
    ];
    Widget line() => Container(
          width: w * .15,
          height: 1.4,
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [
              _kViolet.withValues(alpha: 0),
              _kViolet.withValues(alpha: .7),
            ]),
          ),
        );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        line(),
        const SizedBox(width: 14),
        for (var i = 0; i < icons.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Builder(builder: (_) {
              final k = _iv(s, 1.7 + i * .16, 2.3 + i * .16, Curves.easeOutBack);
              return Opacity(
                opacity: k.clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(0, 14 * (1 - k)),
                  child: Icon(icons[i], size: w * .085, color: const Color(0xFF9D78FF)),
                ),
              );
            }),
          ),
        const SizedBox(width: 14),
        Transform.flip(flipX: true, child: line()),
      ],
    );
  }
}

/* ============================ الخلفية ============================ */
class _BackdropPainter extends CustomPainter {
  _BackdropPainter(this.t) : super(repaint: t);
  final ValueNotifier<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final s = t.value, w = size.width, h = size.height;
    final k = _iv(s, 0, .9, Curves.easeOut);
    canvas.drawRect(Offset.zero & size, Paint()..color = _kBg);

    void blob(Offset c, double r, Color col, double o) {
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [col.withValues(alpha: (o * k).clamp(0.0, 1.0)), col.withValues(alpha: 0)],
          ).createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }

    blob(Offset(w * (.02 + .03 * math.sin(s * .8)), h * .80), w * .85, const Color(0xFF7B2CFF), .50);
    blob(Offset(w * 1.0, h * .04), w * .75, const Color(0xFF7B2CFF), .42);
    blob(Offset(w * .5, h * .36), w * .70, const Color(0xFF5B2BFF), .26);
    blob(Offset(w * (1.0 - .03 * math.cos(s * .8)), h * .97), w * .75, _kMagenta, .26);
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => false;
}

/* ============================ صور الأفلام السينمائية المتحركة ============================ */
class _AnimatedMoviePosters extends StatelessWidget {
  const _AnimatedMoviePosters({required this.t});
  final ValueNotifier<double> t;

  // صور ترويجية ثابتة لأفلام سينمائية حديثة. لا تعتمد على كتالوج التطبيق أو TMDB.
  static const _posters = <String>[
    'https://resizing.flixster.com/27pswdU1at5-EVqt4OqMCo4usAw%3D/ems.cHJkLWVtcy1hc3NldHMvbW92aWVzLzcxY2VkMjVjLTBjOTQtNDRmYi05Mzg2LWI5YWE0ZDViZDFiMC5qcGc%3D',
    'https://hebdenbridgepicturehouse.co.uk/images/4010.jpg',
    'https://res.cloudinary.com/jerrick/image/upload/d_642250b563292b35f27461a7.png%2Cf_jpg%2Cfl_progressive%2Cq_auto%2Cw_1024/690704bf62574b001eda41a6.jpg',
    'https://lumiere-a.akamaihd.net/v1/images/screenshot_2025-09-02_at_14_898ebc1e.png?region=0%2C0%2C984%2C1460',
    'https://www.impawards.com/2025/posters/jurassic_world_rebirth_ver8_xxlg.jpg',
  ];

  static const _names = <String>[
    'SUPERMAN', 'F1 THE MOVIE', 'SINNERS', 'AVATAR: FIRE AND ASH', 'JURASSIC WORLD',
  ];

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: t,
      builder: (context, _) {
        final s = t.value;
        return LayoutBuilder(builder: (context, constraints) {
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          final cardW = w * .285;
          final cardH = math.min(cardW * 1.48, h * .285).toDouble();
          final centerX = (w - cardW) / 2;
          final top = h * .025;
          final spread = cardW * .79;
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: List.generate(_posters.length, (i) {
              final offset = i - 2;
              final reveal = _iv(s, .08 + offset.abs() * .09, .85 + offset.abs() * .10);
              final drift = math.sin(s * .72 + i * .88);
              final bob = math.sin(s * 1.05 + i * 1.17) * 5;
              final x = centerX + offset * spread + drift * 3;
              final y = top + offset.abs() * h * .018 + bob + (1 - reveal) * 32;
              final angle = offset * .105 + math.sin(s * .45 + i) * .012;
              final scale = (1 - offset.abs() * .055) * (.985 + .015 * math.sin(s * 1.3 + i));
              final radius = BorderRadius.circular(w * .035);

              return Positioned(
                left: x,
                top: y,
                width: cardW,
                height: cardH,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: reveal.clamp(0.0, 1.0).toDouble(),
                    child: Transform.rotate(
                      angle: angle,
                      child: Transform.scale(
                        scale: scale,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: radius,
                            boxShadow: [
                              BoxShadow(
                                color: _kViolet.withValues(alpha: .30),
                                blurRadius: 22,
                                spreadRadius: 1,
                              ),
                              BoxShadow(
                                color: Colors.black.withValues(alpha: .48),
                                blurRadius: 16,
                                offset: const Offset(0, 9),
                              ),
                            ],
                            border: Border.all(color: Colors.white.withValues(alpha: .28), width: 1),
                          ),
                          child: ClipRRect(
                            borderRadius: radius,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                CachedNetworkImage(
                                  imageUrl: _posters[i],
                                  fit: BoxFit.cover,
                                  fadeInDuration: const Duration(milliseconds: 450),
                                  placeholder: (_, __) => _posterFallback(i),
                                  errorWidget: (_, __, ___) => _posterFallback(i),
                                ),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.black.withValues(alpha: .03),
                                        Colors.black.withValues(alpha: .02),
                                        const Color(0xFF080313).withValues(alpha: .78),
                                      ],
                                      stops: const [0, .48, 1],
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: 5,
                                  right: 5,
                                  bottom: 7,
                                  child: Text(
                                    _names[i],
                                    maxLines: 2,
                                    textAlign: TextAlign.center,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: (w * .021).clamp(7.0, 10.0).toDouble(),
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: .7,
                                      shadows: const [Shadow(color: Colors.black, blurRadius: 8)],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          );
        });
      },
    );
  }

  Widget _posterFallback(int index) {
    const colors = [
      Color(0xFF174A8A), Color(0xFF8B3B24), Color(0xFF7A241D),
      Color(0xFF6A3B83), Color(0xFF234A37),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors[index], const Color(0xFF090414)],
        ),
      ),
      child: const Center(
        child: Icon(Icons.movie_creation_outlined, color: Colors.white54, size: 28),
      ),
    );
  }
}

/* ============================ الموجة السفلية ============================ */
class _WavePainter extends CustomPainter {
  _WavePainter(this.t) : super(repaint: t);
  final ValueNotifier<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final s = t.value, w = size.width, h = size.height;
    final k = _iv(s, .3, 1.4);
    if (k <= 0) return;
    final base = h * .895 + (1 - k) * 80;
    final ph = s * .9;

    Path wave(double amp, double yOff, double phase, double freq) {
      final p = Path();
      for (double x = 0; x <= w; x += 4) {
        final y = base + yOff + amp * math.sin(x / w * math.pi * 2 * freq + phase) - (x / w) * h * .03;
        if (x == 0) {
          p.moveTo(x, y);
        } else {
          p.lineTo(x, y);
        }
      }
      return p;
    }

    final region = Rect.fromLTWH(0, base - 50, w, h - base + 50);

    // موجة خلفية
    final back = wave(h * .022, h * .018, ph + 1.6, 1.1);
    final backFill = Path.from(back)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      backFill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [const Color(0xFF3B14A8).withValues(alpha: .55 * k), const Color(0xFF0A0420).withValues(alpha: 0)],
        ).createShader(region),
    );

    // موجة أمامية
    final front = wave(h * .028, 0, ph, 0.9);
    final frontFill = Path.from(front)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      frontFill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [const Color(0xFF7B2CFF).withValues(alpha: .50 * k), const Color(0xFF12062E).withValues(alpha: 0)],
        ).createShader(region),
    );

    final line = LinearGradient(
      colors: [_kViolet.withValues(alpha: k), _kMagenta.withValues(alpha: k)],
    ).createShader(Rect.fromLTWH(0, 0, w, 1));
    canvas.drawPath(
      front,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..shader = line
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
    );
    canvas.drawPath(
      front,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..shader = line,
    );
  }

  @override
  bool shouldRepaint(_WavePainter old) => false;
}

/* ============================ الشعار ============================ */
Path _roundedPoly(List<Offset> p, double r) {
  final path = Path();
  final n = p.length;
  for (var i = 0; i < n; i++) {
    final prev = p[(i - 1 + n) % n], cur = p[i], next = p[(i + 1) % n];
    final v1 = prev - cur, v2 = next - cur;
    final l1 = v1.distance, l2 = v2.distance;
    final rr = math.min(r, math.min(l1, l2) / 2);
    final a = cur + v1 / l1 * rr, b = cur + v2 / l2 * rr;
    if (i == 0) {
      path.moveTo(a.dx, a.dy);
    } else {
      path.lineTo(a.dx, a.dy);
    }
    path.quadraticBezierTo(cur.dx, cur.dy, b.dx, b.dy);
  }
  path.close();
  return path;
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.t) : super(repaint: t);
  final ValueNotifier<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final s = t.value, w = size.width, h = size.height;
    final fade = _iv(s, .25, .8, Curves.easeOut);
    if (fade <= 0) return;
    final u = w * .56;
    final sc = .55 + .45 * _iv(s, .25, 1.15, Curves.easeOutBack);
    final float = 4 * math.sin(s * 1.7) * _iv(s, 1.2, 1.8);

    Offset o(double x, double y) => Offset(x * u, y * u);

    canvas.save();
    canvas.translate(w / 2, h * .33 + float);
    canvas.scale(sc);

    // توهج خلف الشعار
    canvas.drawCircle(
      Offset.zero,
      u * .85,
      Paint()
        ..shader = RadialGradient(
          colors: [_kViolet.withValues(alpha: .50 * fade), _kViolet.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: u * .85)),
    );

    // الهوائي
    final pop = _iv(s, .9, 1.45, Curves.easeOutBack);
    final bob = math.sin(s * 2.4) * .012;
    final aBase = o(.02, -.10);
    final aL = Offset.lerp(aBase, o(-.16, -.38 + bob), pop)!;
    final aR = Offset.lerp(aBase, o(.18, -.38 - bob), pop)!;
    final antenna = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .036 * u
      ..strokeCap = StrokeCap.round
      ..shader = const LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [_kBlue, Color(0xFFB36BFF)],
      ).createShader(Rect.fromPoints(o(-.2, -.42), o(.22, -.08)));
    canvas.drawLine(aBase, aL, antenna);
    canvas.drawLine(aBase, aR, antenna);

    // المدار — النصف الخلفي
    final ringC = o(.02, .17);
    final rx = .58 * u, ry = .19 * u;
    const rot = -.38;
    final ringP = _iv(s, .5, 1.7, Curves.easeInOutCubic);
    final total = ringP * 2 * math.pi;
    final oval = Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2);

    canvas.save();
    canvas.translate(ringC.dx, ringC.dy);
    canvas.rotate(rot);
    canvas.drawArc(
      oval,
      math.pi,
      math.min(total, math.pi),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .018 * u
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF9B5BFF).withValues(alpha: .6),
    );
    canvas.restore();

    // مثلث التشغيل
    final tri = _roundedPoly([o(-.30, -.22), o(-.30, .36), o(.36, .07)], .075 * u);
    final tb = tri.getBounds();
    canvas.drawPath(
      tri,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [_kBlue, _kViolet, Color(0xFFE23DFF)],
          stops: [0, .5, 1],
        ).createShader(tb),
    );
    canvas.drawPath(
      tri,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.center,
          colors: [Colors.white.withValues(alpha: .28), Colors.white.withValues(alpha: 0)],
        ).createShader(tb),
    );

    // حرف H
    final lb = Rect.fromLTRB(-.22 * u, -.12 * u, -.115 * u, .26 * u);
    final rb = Rect.fromLTRB(-.01 * u, -.12 * u, .095 * u, .26 * u);
    final cb = Rect.fromLTRB(-.12 * u, .03 * u, -.005 * u, .12 * u);
    void bars(Paint p) {
      for (final r in [lb, rb, cb]) {
        canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(.014 * u)), p);
      }
    }

    canvas.save();
    canvas.translate(.012 * u, .022 * u);
    bars(Paint()
      ..color = const Color(0xFF2A0F80).withValues(alpha: .5)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, .02 * u));
    canvas.restore();
    bars(Paint()..color = Colors.white);

    // لمعة تمرّ على المثلث كل بضع ثوانٍ
    final sp = (s - 1.5) % 3.2;
    if (s > 1.5 && sp < 1.0) {
      canvas.save();
      canvas.clipPath(tri);
      final x = -.45 * u + (.95 * u) * Curves.easeInOutCubic.transform(sp);
      final band = Rect.fromLTWH(x, -.4 * u, .22 * u, .9 * u);
      canvas.translate(0, 0);
      canvas.drawRect(
        band,
        Paint()
          ..shader = LinearGradient(
            colors: [Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: .30), Colors.white.withValues(alpha: 0)],
          ).createShader(band),
      );
      canvas.restore();
    }

    // المدار — النصف الأمامي
    canvas.save();
    canvas.translate(ringC.dx, ringC.dy);
    canvas.rotate(rot);
    final frontSweep = math.max(total - math.pi, 0.0);
    if (frontSweep > 0) {
      canvas.drawArc(
        oval,
        0,
        frontSweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .052 * u
          ..strokeCap = StrokeCap.round
          ..shader = const LinearGradient(
            colors: [Color(0xFF6A3BFF), Color(0xFFB03DFF), _kMagenta],
          ).createShader(oval),
      );
    }
    canvas.restore();

    // نقطة مضيئة تدور على المدار
    if (s > 1.7) {
      final th = math.pi + (s - 1.7) * 2.6;
      final lx = rx * math.cos(th), ly = ry * math.sin(th);
      final px = ringC.dx + lx * math.cos(rot) - ly * math.sin(rot);
      final py = ringC.dy + lx * math.sin(rot) + ly * math.cos(rot);
      final front = math.sin(th) > 0;
      final a = (front ? 1.0 : .35) * _iv(s, 1.7, 2.1, Curves.easeOut);
      canvas.drawCircle(
        Offset(px, py),
        .05 * u,
        Paint()
          ..color = _kMagenta.withValues(alpha: .6 * a)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, .03 * u),
      );
      canvas.drawCircle(Offset(px, py), .016 * u, Paint()..color = Colors.white.withValues(alpha: a));
    }

    // كرتا الهوائي
    for (final p in [aL, aR]) {
      canvas.drawCircle(
        p,
        .075 * u * pop,
        Paint()
          ..color = const Color(0xFFC890FF).withValues(alpha: .55 * pop.clamp(0.0, 1.0))
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, .03 * u),
      );
      canvas.drawCircle(p, .046 * u * pop, Paint()..color = const Color(0xFFC890FF));
      canvas.drawCircle(p.translate(-.012 * u, -.012 * u), .014 * u * pop,
          Paint()..color = Colors.white.withValues(alpha: .8));
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_LogoPainter old) => false;
}

/* ============================ دائرة التحميل ============================ */
class _SpinnerPainter extends CustomPainter {
  _SpinnerPainter(this.t) : super(repaint: t);
  final ValueNotifier<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final s = t.value, w = size.width, h = size.height;
    final k = _iv(s, 1.4, 1.9, Curves.easeOut);
    if (k <= 0) return;
    final c = Offset(w / 2, h * .735);
    final r = w * .052;
    final rect = Rect.fromCircle(center: Offset.zero, radius: r);

    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..color = Colors.white.withValues(alpha: .07 * k),
    );
    canvas.rotate(s * 5.2);
    canvas.drawArc(
      rect,
      0,
      math.pi * 1.55,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.6
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: math.pi * 1.55,
          colors: [_kViolet.withValues(alpha: 0), _kMagenta.withValues(alpha: k)],
        ).createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SpinnerPainter old) => false;
}

import 'dart:math' as math;
import 'package:flutter/material.dart';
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
            Positioned.fill(child: CustomPaint(painter: _PostersPainter(_t))),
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

/* ============================ شريط البوسترات المنحني ============================ */
class _PostersPainter extends CustomPainter {
  _PostersPainter(this.t) : super(repaint: t);
  final ValueNotifier<double> t;

  static const _palette = [
    [Color(0xFF4B2A9E), Color(0xFF120A33)],
    [Color(0xFF3A2F9E), Color(0xFF0E0A33)],
    [Color(0xFF5A2A8E), Color(0xFF140A30)],
    [Color(0xFF2F3F9E), Color(0xFF0A1033)],
    [Color(0xFF7A2A8E), Color(0xFF1A0A33)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final s = t.value, w = size.width, h = size.height;
    final r = h * .55;
    final cx = w / 2, cy = h * .16 + r;
    final cw = w * .30, ch = w * .43;
    final dth = cw * 1.08 / r;
    final drift = s * .10; // بطاقة كل 10 ثوانٍ
    final base = drift.floor();
    final frac = drift - base;

    final bounds = Rect.fromLTWH(0, 0, w, h * .36);
    canvas.saveLayer(bounds, Paint());
    for (var i = -4; i <= 5; i++) {
      final th = (i - frac) * dth;
      final idx = ((i + base) % 5 + 5) % 5;
      final k = _iv(s, .10 + i.abs() * .07, .90 + i.abs() * .07);
      final edge = (1 - ((th.abs() - .36) / .30).clamp(0.0, 1.0));
      final alpha = (k * edge).clamp(0.0, 1.0);
      if (alpha <= 0) continue;

      canvas.save();
      canvas.translate(cx + r * math.sin(th), cy - r * math.cos(th) - (1 - k) * 46);
      canvas.rotate(th);
      final rect = Rect.fromCenter(center: Offset.zero, width: cw, height: ch);
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(14));
      canvas.clipRRect(rrect);
      final pal = _palette[idx];
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [pal[0].withValues(alpha: .78 * alpha), pal[1].withValues(alpha: .90 * alpha)],
          ).createShader(rect),
      );
      _figure(canvas, rect, idx, alpha);
      canvas.restore();

      // إطار خفيف
      canvas.save();
      canvas.translate(cx + r * math.sin(th), cy - r * math.cos(th) - (1 - k) * 46);
      canvas.rotate(th);
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white.withValues(alpha: .10 * alpha),
      );
      canvas.restore();
    }

    // قناع: يتلاشى الشريط تدريجياً نحو الأسفل
    canvas.drawRect(
      bounds,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Colors.white, Color(0x00FFFFFF)],
          stops: [0, .55, 1],
        ).createShader(bounds),
    );
    canvas.restore();
  }

  /// شخصيات أصلية عامة (ظلال) — لا تمثّل أي عمل أو شخص معروف.
  void _figure(Canvas c, Rect r, int type, double a) {
    final w = r.width, h = r.height;
    final body = Paint()..color = const Color(0xFF0C0626).withValues(alpha: .85 * a);
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = const Color(0xFF9D78FF).withValues(alpha: .45 * a);

    final shoulders = Path()
      ..moveTo(-w * .5, h * .5)
      ..quadraticBezierTo(-w * .46, h * .12, 0, h * .10)
      ..quadraticBezierTo(w * .46, h * .12, w * .5, h * .5)
      ..close();

    switch (type) {
      case 0: // درع وخوذة
        c.drawPath(shoulders, body);
        c.drawPath(shoulders, rim);
        final head = Rect.fromCenter(center: Offset(0, -h * .08), width: w * .42, height: h * .30);
        c.drawRRect(RRect.fromRectAndRadius(head, Radius.circular(w * .14)), body);
        c.drawRRect(RRect.fromRectAndRadius(head, Radius.circular(w * .14)), rim);
        for (final sx in [-1.0, 1.0]) {
          c.drawCircle(Offset(sx * w * .07, -h * .08), 3.2,
              Paint()..color = const Color(0xFFFF3B5C).withValues(alpha: a));
        }
        break;
      case 1: // قبعة عريضة
        c.drawPath(shoulders, body);
        c.drawPath(shoulders, rim);
        c.drawOval(Rect.fromCenter(center: Offset(0, -h * .06), width: w * .36, height: h * .28), body);
        final brim = Rect.fromCenter(center: Offset(0, -h * .17), width: w * .70, height: h * .07);
        c.drawOval(brim, Paint()..color = const Color(0xFF5A3D8A).withValues(alpha: .9 * a));
        c.drawArc(Rect.fromCenter(center: Offset(0, -h * .19), width: w * .38, height: h * .22),
            math.pi, math.pi, true, Paint()..color = const Color(0xFF6B4AA0).withValues(alpha: .9 * a));
        break;
      case 2: // رداء بغطاء رأس
        final hood = Path()
          ..moveTo(-w * .34, h * .16)
          ..quadraticBezierTo(-w * .26, -h * .36, 0, -h * .36)
          ..quadraticBezierTo(w * .26, -h * .36, w * .34, h * .16)
          ..close();
        c.drawPath(hood, body);
        c.drawPath(hood, rim);
        c.drawOval(Rect.fromCenter(center: Offset(0, -h * .06), width: w * .26, height: h * .24),
            Paint()..color = const Color(0xFF030110).withValues(alpha: a));
        break;
      case 3: // بدلة وربطة عنق
        c.drawPath(shoulders, body);
        c.drawPath(shoulders, rim);
        c.drawOval(Rect.fromCenter(center: Offset(0, -h * .07), width: w * .34, height: h * .30), body);
        final shirt = Path()
          ..moveTo(-w * .09, h * .105)
          ..lineTo(w * .09, h * .105)
          ..lineTo(0, h * .34)
          ..close();
        c.drawPath(shirt, Paint()..color = const Color(0xFFD9D4F2).withValues(alpha: .75 * a));
        final tie = Path()
          ..moveTo(-w * .025, h * .13)
          ..lineTo(w * .025, h * .13)
          ..lineTo(w * .04, h * .30)
          ..lineTo(0, h * .34)
          ..lineTo(-w * .04, h * .30)
          ..close();
        c.drawPath(tie, Paint()..color = const Color(0xFF3A1F7A).withValues(alpha: a));
        break;
      default: // قميص رياضي
        c.drawPath(shoulders, Paint()..color = const Color(0xFF8A2F8F).withValues(alpha: .85 * a));
        c.drawPath(shoulders, rim);
        c.drawOval(Rect.fromCenter(center: Offset(0, -h * .07), width: w * .34, height: h * .30), body);
        c.drawRect(Rect.fromLTWH(-w * .06, h * .16, w * .12, h * .3),
            Paint()..color = Colors.white.withValues(alpha: .22 * a));
    }
  }

  @override
  bool shouldRepaint(_PostersPainter old) => false;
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

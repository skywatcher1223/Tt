import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ha_service.dart';
import 'l10n.dart';

const _bg = Color(0xFF05020D);
const _violet = Color(0xFF8A3BFF);
const _magenta = Color(0xFFFF3DD0);
const _blue = Color(0xFF3B5BFF);
const _grad = LinearGradient(
  begin: Alignment.centerLeft,
  end: Alignment.centerRight,
  colors: [_violet, _magenta],
);

/// صفحة إدخال كود التفعيل.
///
///   ActivationPage(next: const HomePage())
class ActivationPage extends StatefulWidget {
  const ActivationPage({super.key, required this.next, this.initialMessage});

  /// الصفحة التي تُفتح بعد نجاح التفعيل.
  final Widget next;

  /// رسالة تظهر عند الفتح (مثلاً: «انتهت صلاحية الاشتراك»).
  final String? initialMessage;

  @override
  State<ActivationPage> createState() => _ActivationPageState();
}

class _ActivationPageState extends State<ActivationPage> with SingleTickerProviderStateMixin {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  late final AnimationController _shake =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 460));
  Timer? _wakeTimer;

  bool _busy = false;
  bool _waking = false;
  bool _done = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _error = widget.initialMessage?.isEmpty ?? true ? null : widget.initialMessage;
  }

  @override
  void dispose() {
    _wakeTimer?.cancel();
    _shake.dispose();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData('text/plain');
    final t = (d?.text ?? '').toUpperCase().replaceAll(RegExp(r'[^A-Z0-9\-]'), '');
    if (t.isEmpty) return;
    setState(() {
      _ctrl.text = t;
      _ctrl.selection = TextSelection.collapsed(offset: t.length);
      _error = null;
    });
  }

  void _fail(String msg) {
    setState(() {
      _busy = false;
      _waking = false;
      _error = msg;
    });
    _shake.forward(from: 0);
    HapticFeedback.heavyImpact();
  }

  Future<void> _activate() async {
    if (_busy || _done) return;
    final code = _ctrl.text.trim();
    if (code.length < 8) {
      _fail(tr('أدخل كود التفعيل كاملاً'));
      return;
    }
    _focus.unfocus();
    setState(() {
      _busy = true;
      _waking = false;
      _error = null;
    });
    // الخطة المجانية: السيرفر قد يكون نائماً
    _wakeTimer = Timer(const Duration(seconds: 6), () {
      if (mounted && _busy) setState(() => _waking = true);
    });

    final r = await HaService.verify(code);
    _wakeTimer?.cancel();
    if (!mounted) return;

    if (!r.ok) {
      _fail(r.message);
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() {
      _busy = false;
      _waking = false;
      _done = true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    if (!mounted) return;
    Navigator.of(context).pushReplacement(PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 600),
      pageBuilder: (_, __, ___) => widget.next,
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: _bg,
      resizeToAvoidBottomInset: true,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const _Glow(),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _logo(),
                      const SizedBox(height: 26),
                       Text(
                        tr('تفعيل التطبيق'),
                        style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                       Text(
                        tr('أدخل كود التفعيل الذي حصلت عليه\nللبدء في المشاهدة'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFF9A90C2), fontSize: 14, height: 1.7),
                      ),
                      const SizedBox(height: 28),
                      AnimatedBuilder(
                        animation: _shake,
                        builder: (_, child) => Transform.translate(
                          offset: Offset(math.sin(_shake.value * math.pi * 6) * 10 * (1 - _shake.value), 0),
                          child: child,
                        ),
                        child: _card(w),
                      ),
                      const SizedBox(height: 22),
                       Text(
                        tr('ليس لديك كود؟ تواصل مع مزوّد الخدمة'),
                        style: TextStyle(color: Color(0xFF6F6696), fontSize: 12.5),
                      ),
                      const SizedBox(height: 26),
                      const _Credit(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _logo() {
    return Container(
      width: 84,
      height: 84,
      padding: const EdgeInsets.all(1.4),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_blue, _violet, _magenta],
        ),
        borderRadius: BorderRadius.circular(26),
        boxShadow: [BoxShadow(color: _violet.withValues(alpha: .45), blurRadius: 40, spreadRadius: -4)],
      ),
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF161033), Color(0xFF0A0620)],
          ),
          borderRadius: BorderRadius.circular(24.6),
        ),
        child: Center(
          child: ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (r) => const LinearGradient(colors: [_blue, _violet, _magenta]).createShader(r),
            child: const Icon(Icons.vpn_key_rounded, size: 40, color: Colors.white),
          ),
        ),
      ),
    );
  }

  Widget _card(double w) {
    final hasError = _error != null;
    final fs = w < 340 ? 14.5 : 16.5; // يتّسع الكود كاملاً على الشاشات الصغيرة
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .045),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: (hasError ? const Color(0xFFFF5C7A) : Colors.white).withValues(alpha: hasError ? .55 : .10)),
      ),
      child: Column(
        children: [
          TextField(
            controller: _ctrl,
            focusNode: _focus,
            enabled: !_busy && !_done,
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.visiblePassword,
            textInputAction: TextInputAction.done,
            inputFormatters: [_CodeFormatter(), LengthLimitingTextInputFormatter(24)],
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _activate(),
            style:  TextStyle(
              color: Colors.white,
              fontSize: fs,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
              fontFamily: 'monospace',
            ),
            cursorColor: _magenta,
            decoration: InputDecoration(
              hintText: 'HATV-XXXXXX-XXXX',
              hintStyle: TextStyle(color: Colors.white.withValues(alpha: .22), letterSpacing: 1.2, fontSize: fs),
              filled: true,
              fillColor: Colors.black.withValues(alpha: .30),
              contentPadding: const EdgeInsets.fromLTRB(16, 18, 4, 18),
              suffixIcon: IconButton(
                tooltip: tr('لصق'),
                onPressed: (_busy || _done) ? null : _paste,
                icon: const Icon(Icons.content_paste_rounded, color: Color(0xFF8C6BFF), size: 20),
              ),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: _violet, width: 1.4),
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: hasError
                ? Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.error_outline_rounded, color: Color(0xFFFF5C7A), size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(_error!,
                              style: const TextStyle(color: Color(0xFFFF8FA3), fontSize: 13.5, height: 1.6)),
                        ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
          const SizedBox(height: 18),
          _button(),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            alignment: Alignment.topCenter,
            child: _waking
                ?  Padding(
                    padding: EdgeInsets.only(top: 14),
                    child: Text(
                      tr('السيرفر يستيقظ من السكون، قد يستغرق حتى دقيقة…'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFFB9A8F0), fontSize: 12.5, height: 1.6),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _button() {
    final disabled = _busy || _done;
    return GestureDetector(
      onTap: disabled ? null : _activate,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        height: 54,
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: _done ? const LinearGradient(colors: [Color(0xFF1FBF75), Color(0xFF16A085)]) : _grad,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: (_done ? const Color(0xFF1FBF75) : _violet).withValues(alpha: .45),
              blurRadius: 24,
              offset: const Offset(0, 8),
              spreadRadius: -6,
            ),
          ],
        ),
        child: Center(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: _done
                ?  Row(
                    key: ValueKey('done'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_rounded, color: Colors.white),
                      SizedBox(width: 8),
                      Text(tr('تم التفعيل'), style: _btnText),
                    ],
                  )
                : _busy
                    ?  Row(
                        key: ValueKey('busy'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                          ),
                          SizedBox(width: 12),
                          Text(tr('جاري التحقق…'), style: _btnText),
                        ],
                      )
                    :  Text(tr('تفعيل'), key: ValueKey('idle'), style: _btnText),
          ),
        ),
      ),
    );
  }
}

const _btnText = TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700);

/// أحرف كبيرة + أرقام + شرطة فقط.
class _CodeFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = newValue.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9\-]'), '');
    return TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: math.min(newValue.selection.end, t.length)),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow();
  @override
  Widget build(BuildContext context) {
    Widget blob(Alignment a, Color c, double o) => Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(center: a, radius: 1.0, colors: [c.withValues(alpha: o), c.withValues(alpha: 0)]),
            ),
          ),
        );
    return Stack(
      fit: StackFit.expand,
      children: [
        blob(const Alignment(-1.1, .9), const Color(0xFF7B2CFF), .45),
        blob(const Alignment(1.1, -1.0), const Color(0xFF7B2CFF), .38),
        blob(const Alignment(1.0, 1.1), _magenta, .22),
      ],
    );
  }
}

class _Credit extends StatelessWidget {
  const _Credit();
  @override
  Widget build(BuildContext context) {
    return  Row(
      mainAxisAlignment: MainAxisAlignment.center,
      textDirection: TextDirection.rtl,
      children: [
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
    );
  }
}

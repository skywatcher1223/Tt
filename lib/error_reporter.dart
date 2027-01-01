// error_reporter.dart — يرسل أخطاء التطبيق والتشغيل إلى السيرفر (تظهر في لوحة التحكم ← تقارير الأخطاء).
// خصوصية: لا نرسل روابط البثّ (فيها بيانات دخول)؛ يُرسل اسم المضيف فقط، والسيرفر يمسح أي رابط في النص أيضاً.
import 'dart:io' show Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';

import 'ha_service.dart';

class ErrorReporter {
  ErrorReporter._();

  static final Map<String, DateTime> _seen = <String, DateTime>{};
  static int _sent = 0;
  static String _ver = '';

  /// استدعها مرة واحدة في main() بعد ensureInitialized.
  static void install() {
    final prev = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails d) {
      prev?.call(d); // يبقى سلوك Flutter الافتراضي (طباعة الخطأ)
      report('error', d.exceptionAsString(), stack: d.stack?.toString(), context: <String, dynamic>{'library': d.library ?? ''});
    };
    PlatformDispatcher.instance.onError = (Object e, StackTrace s) {
      debugPrint('Unhandled: $e\n$s');
      report('error', '$e', stack: s.toString());
      return true;
    };
  }

  /// type: error | player | network. لا يرمي أبداً ولا ينتظر.
  static void report(String type, String message, {String? stack, Map<String, dynamic>? context}) {
    _send(type, message, stack, context);
  }

  static Future<void> _send(String type, String message, String? stack, Map<String, dynamic>? context) async {
    try {
      if (_sent >= 15) return; // سقف لكل جلسة تشغيل
      final key = '$type|${message.length > 120 ? message.substring(0, 120) : message}';
      final last = _seen[key];
      if (last != null && DateTime.now().difference(last) < const Duration(minutes: 10)) return;
      _seen[key] = DateTime.now();
      if (!await HaService.hasSession()) return; // مسار التقارير يحتاج جلسة صالحة
      _sent++;
      if (_ver.isEmpty) _ver = await HaService.appVersion();
      await HaService.sendDiagnostic(<String, dynamic>{
        'type': type,
        'message': message,
        'stack': stack ?? '',
        'context': context ?? <String, dynamic>{},
        'app_version': _ver,
        'platform': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      });
    } catch (_) {}
  }
}

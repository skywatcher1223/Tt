// pip_service.dart — جسر Dart ↔ أندرويد لثلاث وظائف:
//  1) Picture-in-Picture الخاص بالنظام (عند الخروج من التطبيق أثناء تشغيل قناة).
//  2) فتح الرابط في مشغّل خارجي.
// يستعمل القناة الموجودة 'com.hatv/security' نفسها (لا قناة جديدة).
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PipService {
  PipService._();
  static const MethodChannel _ch = MethodChannel('com.hatv/security');

  /// true عندما تكون نافذة التطبيق مصغّرة في PiP النظام.
  static final ValueNotifier<bool> inPip = ValueNotifier<bool>(false);
  static bool _inited = false;

  static void init() {
    if (_inited) return;
    _inited = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'pipMode') inPip.value = call.arguments == true;
      return null;
    });
  }

  /// يسمح (أو يمنع) دخول PiP النظام عند ضغط زر الرئيسية.
  static Future<void> setReady(bool ready) async {
    try {
      await _ch.invokeMethod<bool>('setPipReady', <String, dynamic>{'ready': ready});
    } catch (_) {}
  }

  /// يدخل نافذة Picture-in-Picture الخاصة بأندرويد مباشرة.
  static Future<bool> enterSystemPip() async {
    try {
      return (await _ch.invokeMethod<bool>('enterPip')) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// يفتح الرابط في تطبيق مشغّل آخر يختاره المستخدم. يرجع false إن لم يوجد تطبيق مناسب.
  static Future<bool> openExternal(String url, String title) async {
    try {
      return (await _ch.invokeMethod<bool>('openExternal', <String, dynamic>{'url': url, 'title': title})) ?? false;
    } catch (_) {
      return false;
    }
  }
}

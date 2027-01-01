// security_service.dart — الحماية من أدوات التجسس والاعتراض (أندرويد).
//  1) منع لقطة الشاشة/تسجيلها (FLAG_SECURE) — تُغلق عند وضع «off» من لوحة التحكم.
//  2) فحص الجهاز: حقن (Frida/Xposed)، مصحّح أخطاء، روت، بروكسي، شهادات يدوية،
//     تطبيقات التقاط الشبكة، VPN، وتطابق توقيع التطبيق (كشف النسخ المعدّلة).
//  3) السياسة من لوحة التحكم (sec_mode): off | report (افتراضي: يُبلغ فقط) | block (يمنع التشغيل).
// ملاحظة صادقة: لا حماية كاملة على جهاز يملكه المستخدم؛ هذه تمنع الأدوات الشائعة وترفع الجهد على المخترق.
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'error_reporter.dart';
import 'ha_service.dart';

class SecurityReport {
  const SecurityReport({
    this.root = false,
    this.debugger = false,
    this.hook = false,
    this.emulator = false,
    this.vpn = false,
    this.proxy = false,
    this.userCa = false,
    this.capture = const <String>[],
    this.cert = '',
  });

  final bool root, debugger, hook, emulator, vpn, proxy, userCa;
  final List<String> capture; // أسماء حزم تطبيقات الالتقاط المثبّتة
  final String cert; // SHA-256 لشهادة توقيع التطبيق
}

class SecurityService {
  SecurityService._();

  static const _ch = MethodChannel('com.hatv/security');
  static HaConfig? _cfg;

  static String _norm(String h) => h.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();

  static Future<void> setScreenProtection(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod<bool>('setSecure', <String, dynamic>{'enabled': on});
    } catch (_) {}
  }

  static Future<SecurityReport?> scan() async {
    if (!Platform.isAndroid) return null;
    try {
      final m = await _ch.invokeMethod<Map<Object?, Object?>>('scan');
      if (m == null || m['error'] != null) return null;
      bool b(String k) => m[k] == true;
      return SecurityReport(
        root: b('root'),
        debugger: b('debugger'),
        hook: b('hook'),
        emulator: b('emulator'),
        vpn: b('vpn'),
        proxy: b('proxy'),
        userCa: b('userCa'),
        capture: (m['capture'] is List ? m['capture'] as List : const []).map((e) => '$e').toList(),
        cert: '${m['cert'] ?? ''}',
      );
    } catch (_) {
      return null; // الفحص لا يجوز أن يكسر التطبيق
    }
  }

  /// يُطبّق السياسة ويرجع نص المنع (بالعربية) أو null إن كان مسموحاً.
  /// [cfg] يُمرَّر عند الإقلاع؛ بدونه نستعمل آخر إعداد محفوظ أو نجلبه.
  static Future<String?> evaluate({HaConfig? cfg}) async {
    try {
      final c = cfg ?? _cfg ?? await HaService.appConfig();
      _cfg = c;
      if (c.secMode == 'off') {
        await setScreenProtection(false);
        return null;
      }
      await setScreenProtection(true);

      final r = await scan();
      if (r == null) return null;

      final expected = _norm(c.secCertSha256);
      final tampered = expected.isNotEmpty && r.cert.isNotEmpty && _norm(r.cert) != expected;

      // إشارات قوية (تمنع في وضع block)
      final strong = <String>[
        if (r.hook) 'أدوات حقن وتعديل على التطبيق (مثل Frida أو Xposed)',
        if (r.debugger) 'وضع تصحيح الأخطاء (Debugger)',
        if (r.root) 'صلاحيات الروت',
        if (r.proxy) 'بروكسي مفعّل على الشبكة',
        if (r.userCa) 'شهادات أمان مثبّتة يدوياً (تُستعمل لكسر التشفير)',
        if (r.capture.isNotEmpty) 'تطبيقات التقاط الشبكة أو التعديل',
        if (tampered) 'نسخة معدّلة من التطبيق',
      ];
      final soft = <String>[
        if (r.vpn) 'VPN',
        if (r.emulator) 'محاكي',
      ];

      if (strong.isNotEmpty || soft.isNotEmpty) {
        ErrorReporter.report('security', 'تنبيه أمني: ${[...strong, ...soft].join(' | ')}', context: <String, dynamic>{
          'root': '${r.root}', 'hook': '${r.hook}', 'debugger': '${r.debugger}', 'proxy': '${r.proxy}',
          'userCa': '${r.userCa}', 'vpn': '${r.vpn}', 'emulator': '${r.emulator}', 'tampered': '$tampered',
          'apps': r.capture.join(','),
        });
      }
      await _reportCertOnce(c, r);

      if (c.secMode != 'block') return null;
      final why = <String>[...strong, if (r.vpn && c.secBlockVpn) 'اتصال VPN'];
      if (why.isEmpty) return null;
      return 'لحماية المحتوى تعذّر التشغيل لأنه تم اكتشاف:\n• ${why.join('\n• ')}\nأوقفها ثم أعد فتح التطبيق.';
    } catch (_) {
      return null;
    }
  }

  /// مرة واحدة لكل تثبيت: نُرسل بصمة شهادة التوقيع ليأخذها المدير من «تقارير الأخطاء» ويضعها في الإعدادات.
  static Future<void> _reportCertOnce(HaConfig c, SecurityReport r) async {
    if (c.secCertSha256.trim().isNotEmpty || r.cert.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    if (p.getBool('cert_reported') == true) return;
    await p.setBool('cert_reported', true);
    ErrorReporter.report('security', 'بصمة شهادة التوقيع', context: <String, dynamic>{'cert': r.cert});
  }
}

// background_audio.dart — التشغيل في الخلفية (الصوت فقط) مع إشعار تحكم.
// لماذا الصوت فقط؟ مشغّل الفيديو يفقد سطح العرض عند خروج التطبيق للخلفية وقد يتوقف، فنسلّم نفس الرابط
// لمشغّل صوتي (just_audio) تحميه خدمة أندرويد الأمامية (just_audio_background) ونعيد الفيديو عند العودة.
// إن فشل التهيئة أو إعداد أندرويد، يبقى التطبيق يعمل كالمعتاد بدون خلفية.
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';

class BackgroundAudio {
  BackgroundAudio();

  /// صارت التهيئة جاهزة (تُستدعى مرة في main).
  static bool ready = false;
  static const _prefKey = 'bg_play';
  static const _ch = MethodChannel('com.hatv/security'); // نفس قناة MainActivity

  static Future<void> init() async {
    try {
      await JustAudioBackground.init(
        androidNotificationChannelId: 'com.hatv.hatv_phone.playback',
        androidNotificationChannelName: 'تشغيل Ha TV',
        androidNotificationOngoing: true,
      );
      ready = true;
    } catch (_) {
      ready = false;
    }
  }

  /// هل المستخدم يريد الاستمرار في الخلفية؟ (الافتراضي: نعم)
  static Future<bool> enabled() async => (await SharedPreferences.getInstance()).getBool(_prefKey) ?? true;

  static Future<void> setEnabled(bool v) async => (await SharedPreferences.getInstance()).setBool(_prefKey, v);

  /// أندرويد 13+: إذن إظهار إشعار التحكم (الخدمة تعمل حتى لو رُفض، لكن بلا إشعار ظاهر).
  static Future<void> askNotificationPermission() async {
    if (!Platform.isAndroid) return;
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getBool('bg_perm_asked') == true) return; // مرة واحدة فقط حتى لا نزعج المستخدم
      await p.setBool('bg_perm_asked', true);
      await _ch.invokeMethod<bool>('requestNotifications');
    } catch (_) {}
  }

  AudioPlayer? _p;

  bool get active => _p != null;
  bool get playing => _p?.playing ?? false;
  Duration get position => _p?.position ?? Duration.zero;

  /// يبدأ الصوت من [position]. يرجع false عند الفشل (فيبقى الفيديو متوقفاً فقط).
  Future<bool> start({required String url, required String title, String? art, Duration position = Duration.zero}) async {
    if (!ready) return false;
    try {
      await stop();
      final p = AudioPlayer();
      _p = p;
      final artUri = (art != null && art.startsWith('http')) ? Uri.tryParse(art) : null;
      await p.setAudioSource(
        AudioSource.uri(Uri.parse(url), tag: MediaItem(id: 'hatv_${title.hashCode}', title: title, artUri: artUri)),
        initialPosition: position == Duration.zero ? null : position,
      );
      p.play(); // لا ننتظر: المستقبل يكتمل عند نهاية المحتوى
      return true;
    } catch (_) {
      await stop();
      return false;
    }
  }

  /// يوقف الصوت ويرجع الموضع الأخير (أو null إن لم يكن يعمل).
  Future<Duration?> stop() async {
    final p = _p;
    _p = null;
    if (p == null) return null;
    final pos = p.position;
    try {
      await p.stop();
      await p.dispose();
    } catch (_) {}
    return pos;
  }
}

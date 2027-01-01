import 'floating_player.dart';
import 'package:flutter/material.dart';
import 'vod_poster.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'activation_page.dart';
import 'background_audio.dart';
import 'download_service.dart';
import 'error_reporter.dart';
import 'ha_service.dart';
import 'home_page.dart';
import 'l10n.dart';
import 'pip_service.dart';
import 'security_service.dart';
import 'splash_screen.dart';
import 'theme.dart';
import 'url_scrub.dart';

final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // تهيئة محرك MPV/Libass قبل إنشاء أي مشغّل VOD.
  MediaKit.ensureInitialized();
  ErrorReporter.install(); // أخطاء التطبيق ← لوحة التحكم
  PaintingBinding.instance.imageCache
    ..maximumSize = 300
    ..maximumSizeBytes = 80 << 20; // سقف ذاكرة الصور: 80MB
  // مسح روابط البثّ القديمة + تهيئة الصوت في الخلفية: مستقلان فيعملان معاً
  await Future.wait<void>([UrlScrub.run(), BackgroundAudio.init(), DownloadService.I.initialize(), VodPosterRegistry.load()]);
  PipService.init(); // استقبال حالة PiP من أندرويد
  await AppLang.load(); // لغة التطبيق المحفوظة
  SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
  runApp(const HaTvApp());
}

/// يقرر الصفحة بعد الشاشة الافتتاحية: صيانة ← تحديث إجباري ← تفعيل ← الرئيسية.
/// لا يرمي استثناءات أبداً (حتى لا تبقى الشاشة فارغة).
Future<Widget> resolveStart() async {
  try {
    final cfg = await HaService.appConfig();
    if (cfg.maintenance) {
      return MessagePage(
        icon: Icons.build_circle_outlined,
        title: tr('التطبيق تحت الصيانة'),
        text: cfg.maintenanceMessage.isEmpty ? tr('نعمل على تحسين الخدمة، يرجى المحاولة لاحقاً.') : cfg.maintenanceMessage,
      );
    }
    if (HaService.isOlder(await HaService.appVersion(), cfg.minVersion)) {
      return  MessagePage(
        icon: Icons.system_update_alt_rounded,
        title: tr('يتوفر تحديث جديد'),
        text: tr('يرجى تحديث التطبيق إلى آخر إصدار للمتابعة.'),
      );
    }
    final blocked = await SecurityService.evaluate(cfg: cfg); // حماية: فحص الجهاز حسب سياسة اللوحة
    if (blocked != null) {
      return MessagePage(icon: Icons.shield_outlined, title: tr('تعذّر تشغيل التطبيق'), text: blocked);
    }
    final home = HomePage(welcome: cfg.welcomeMessage);
    if (!cfg.requireCode) return home; // وضع مفتوح من لوحة التحكم: بلا صفحة كود
    if (await HaService.hasSession()) {
      final ended = await HaService.refreshSession();
      if (ended != null) return ActivationPage(next: home, initialMessage: ended);
      return home;
    }
    return ActivationPage(next: home);
  } catch (_) {
    return const ActivationPage(next: HomePage());
  }
}

class HaTvApp extends StatefulWidget {
  const HaTvApp({super.key});
  @override
  State<HaTvApp> createState() => _HaTvAppState();
}

class _HaTvAppState extends State<HaTvApp> {
  @override
  void initState() {
    super.initState();
    HaService.sessionExpired.addListener(_onExpired);
  }

  @override
  void dispose() {
    HaService.sessionExpired.removeListener(_onExpired);
    super.dispose();
  }

  /// يرفض السيرفر التذكرة (كود محظور/منتهٍ/جهاز آخر): نعود لصفحة الكود مع السبب.
  void _onExpired() {
    final msg = HaService.sessionExpired.value;
    if (msg == null) return;
    HaService.sessionExpired.value = null;
    navKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => ActivationPage(next: const HomePage(), initialMessage: msg)),
          (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navKey,
      debugShowCheckedModeBanner: false,
      title: 'Ha tv',
      theme: buildHaTheme(),
      builder: (context, child) => ValueListenableBuilder<String>(
        valueListenable: AppLang.code,
        builder: (context, _, __) => Directionality(
          textDirection: AppLang.dir, // العربية من اليمين لليسار، الإنجليزية والفرنسية من اليسار لليمين
          child: Stack(fit: StackFit.expand, children: [child ?? const SizedBox.shrink(), const FloatingPlayerHost()]),
        ),
      ),
      home: HaTvSplash(
        resolveNext: resolveStart,
        next: const ActivationPage(next: HomePage()),
      ),
    );
  }
}

class MessagePage extends StatelessWidget {
  const MessagePage({super.key, required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: NeonBackground(
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: const Color(0xFFB36BFF), size: 64),
                  const SizedBox(height: 18),
                  Text(title, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  Text(text, textAlign: TextAlign.center, style: const TextStyle(color: kMuted, height: 1.7)),
                  const SizedBox(height: 22),
                  FilledButton.icon(
                    onPressed: () => navKey.currentState?.pushAndRemoveUntil(
                      MaterialPageRoute<void>(
                        builder: (_) => HaTvSplash(resolveNext: resolveStart, next: const ActivationPage(next: HomePage())),
                      ),
                          (_) => false,
                    ),
                    icon: const Icon(Icons.refresh_rounded),
                    label:  Text(tr('إعادة المحاولة')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

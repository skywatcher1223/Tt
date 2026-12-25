// preferences_page.dart — «التفضيلات»: الكود والحساب، تحديث القنوات، التحقق من التحديث،
// مسح الذاكرة المؤقتة، مسح بيانات التطبيق، وحول التطبيق. كل زر هنا ينفّذ وظيفة فعلية.
import 'ha_cached_image.dart' show HaImageCache;
import 'net_info.dart' show NetInfo;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'activation_page.dart';
import 'discover_pickers.dart';
import 'disk_cache.dart';
import 'fav_signal.dart';
import 'ha_service.dart';
import 'ha_widgets.dart';
import 'home_page.dart';
import 'more_tab.dart';
import 'pill_toast.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'update_prompt.dart';
import 'l10n.dart';

class PreferencesPage extends StatefulWidget {
  const PreferencesPage({super.key});

  @override
  State<PreferencesPage> createState() => _PreferencesPageState();
}

class _PreferencesPageState extends State<PreferencesPage> {
  late final Future<AccountInfo> _info = AccountInfo.load();
  bool _mobileWarn = true; // تنبيه بيانات الهاتف مفعّل (لم يوافق المستخدم بعد)

  @override
  void initState() {
    super.initState();
    NetInfo.mobileApproved().then((ok) {
      if (mounted) setState(() => _mobileWarn = !ok);
    });
  }
  bool _refreshing = false;

  Future<void> _pickLanguage() async {
    final r = await showOptionsDialog<String>(
      context,
      title: tr('الرجاء اختيار لغة التطبيق'),
      options: [for (final c in const ['en', 'ar', 'fr']) MapEntry(AppLang.names[c]!, c)],
      current: AppLang.code.value,
    );
    final c = r?.first;
    if (c == null || c == AppLang.code.value) return;
    await AppLang.set(c);
    if (!mounted) return;
    // نعيد بناء كل الشاشات باللغة الجديدة بالعودة إلى الرئيسية
    Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute<void>(builder: (_) => const HomePage()), (_) => false);
  }

  Future<void> _refreshChannels() async {
    setState(() => _refreshing = true);
    final n = await CatalogSignal.refresh();
    if (!mounted) return;
    setState(() => _refreshing = false);
    showPillToast(context, n == null ? tr('تعذّر تحديث القنوات') : trp('تم تحديث القنوات ({n})', {'n': n}));
  }

  Future<void> _clearCache() async {
    final bytes = await DiskCache.clearAll();
    await HaImageCache.clear();
    if (!mounted) return;
    showPillToast(context, bytes > 0 ? trp('تم مسح {mb} م.ب من الذاكرة المؤقتة', {'mb': (bytes / (1024 * 1024)).toStringAsFixed(1)}) : tr('الذاكرة المؤقتة فارغة'));
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title:  Text(tr('مسح جميع بيانات التطبيق'), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        content:  Text(
          tr('سيتم تسجيل خروجك من هذا الجهاز ومسح الإعدادات والمفضلة وسجل المشاهدة والذاكرة المؤقتة. الملفات التي نزّلتها لا تُحذف. ستحتاج إلى إدخال الكود من جديد.'),
          style: TextStyle(color: kGrey, height: 1.6),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child:  Text(tr('إلغاء'), style: TextStyle(color: Colors.white))),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child:  Text(tr('مسح'), style: TextStyle(color: Color(0xFFFF8FA3)))),
        ],
      ),
    );
    if (ok != true) return;
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().toList()) {
      if (k != 'downloads') await p.remove(k); // قائمة التنزيلات تبقى كي لا تُترك ملفاتها يتيمة
    }
    await DiskCache.clearAll();
    await HaImageCache.clear();
    await HaService.logout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const ActivationPage(next: HomePage())),
      (_) => false,
    );
  }

  Future<void> _about() async {
    final ver = await HaService.appVersion();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title:  Text(tr('حول التطبيق'), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Ha TV', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(trp('الإصدار {ver}', {'ver': ver}), style: const TextStyle(color: kGrey, fontSize: 15)),
          const SizedBox(height: 4),
           Text(tr('أفلام  •  مسلسلات  •  بث تلفزيوني مباشر'), style: TextStyle(color: kGrey, fontSize: 14)),
          const SizedBox(height: 12),
          Text('© Chaouki Hammami', style: TextStyle(color: kGrey.withValues(alpha: .8), fontSize: 14)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child:  Text(tr('إغلاق'), style: TextStyle(color: Colors.white)))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: NeonBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 30),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 22, 8),
                child: Row(children: [
                  IconButton(
                    tooltip: tr('رجوع'),
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Directionality(textDirection: TextDirection.ltr, child: Icon(Icons.chevron_left_rounded, color: Colors.white, size: 34)),
                  ),
                   Expanded(child: Text(tr('التفضيلات'), style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900))),
                ]),
              ),
               SettingsSection(tr('الحساب')),
              FutureBuilder<AccountInfo>(
                future: _info,
                builder: (context, snap) => snap.data == null
                    ? const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator(color: kRed)))
                    : AccountCard(info: snap.data!, inset: true),
              ),
               SettingsSection(tr('عام')),
              SettingsGroup(rows: [
                SettingsRow(
                  icon: Icons.language_rounded,
                  title: tr('لغة التطبيق'),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(AppLang.shortNames[AppLang.code.value] ?? '', style: const TextStyle(color: kGrey, fontSize: 14)),
                    const SizedBox(width: 6),
                    Icon(AppLang.isRtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: kGrey),
                  ]),
                  onTap: _pickLanguage,
                ),
                SettingsRow(
                  icon: Icons.signal_cellular_alt_rounded,
                  title: tr('تنبيه بيانات الهاتف'),
                  subtitle: tr('اسألني قبل التشغيل ببيانات الهاتف'),
                  trailing: Switch(
                    value: _mobileWarn,
                    onChanged: (v) async {
                      await NetInfo.setMobileApproved(!v);
                      if (mounted) setState(() => _mobileWarn = v);
                    },
                  ),
                ),
              ]),
              SettingsSection(tr('القنوات')),
              SettingsGroup(rows: [
                SettingsRow(
                  icon: Icons.sync_rounded,
                  title: tr('تحديث قنوات التلفاز'),
                  trailing: MiniGradientButton(label: tr('تحديث'), busy: _refreshing, onPressed: _refreshChannels),
                ),
              ]),
               SettingsSection(tr('حول ومساعدة')),
              SettingsGroup(rows: [
                SettingsRow(
                  icon: Icons.system_update_alt_rounded,
                  title: tr('التحقق من وجود تحديثات'),
                  trailing: MiniGradientButton(label: tr('تحديث'), onPressed: () => maybePromptUpdate(context, force: true)),
                ),
                SettingsRow(icon: Icons.cleaning_services_rounded, title: tr('مسح الذاكرة المؤقتة'), onTap: _clearCache),
                SettingsRow(icon: Icons.delete_forever_rounded, title: tr('مسح جميع بيانات التطبيق'), onTap: _clearAll, color: const Color(0xFFFF8FA3)),
                SettingsRow(icon: Icons.info_outline_rounded, title: tr('حول التطبيق'), onTap: _about),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

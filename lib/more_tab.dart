// more_tab.dart — تبويب «المزيد»: بطاقة الكود والحساب، التطبيق (التنزيلات، التحقق من التحديث)،
// تسجيل الخروج، وتذييل بالإصدار الحالي واسم المطوّر. كل الأرقام تُقرأ من التطبيق نفسه.
import 'package:flutter/material.dart';

import 'ha_service.dart';
import 'ha_widgets.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'l10n.dart';

class MoreTab extends StatefulWidget {
  const MoreTab({super.key, required this.onPreferences, required this.onDownloads, required this.onCheckUpdate, required this.onLogout});

  final VoidCallback onPreferences;
  final VoidCallback onDownloads;
  final VoidCallback onCheckUpdate;
  final Future<void> Function() onLogout;

  @override
  State<MoreTab> createState() => _MoreTabState();
}

/// معلومات الكود والحساب (من التطبيق نفسه).
class AccountInfo {
  const AccountInfo({required this.code, required this.expiry, required this.days, required this.device, required this.version});
  final String code;
  final DateTime? expiry;
  final int? days;
  final String device;
  final String version;

  static Future<AccountInfo> load() async {
    final code = await HaService.maskedCode();
    final exp = await HaService.expiresAt();
    final days = await HaService.daysLeft();
    final dev = await HaService.deviceName();
    final ver = await HaService.appVersion();
    return AccountInfo(code: code, expiry: exp, days: days, device: dev, version: ver);
  }
}

/// بطاقة الكود والحساب. [inset] = بطاقة مستديرة مستقلة (صفحة التفضيلات)، وإلا بطاقة بعرض الشاشة (المزيد).
class AccountCard extends StatelessWidget {
  const AccountCard({super.key, required this.info, this.inset = false});
  final AccountInfo info;
  final bool inset;

  static String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final i = info;
    final expired = i.days != null && i.days! < 0;
    final exp = i.expiry;
    final expText = exp == null ? tr('غير محدد') : '${exp.year}-${_two(exp.month)}-${_two(exp.day)}';
    final remain = i.days == null ? '' : (expired ? tr('منتهٍ') : trp('متبقٍ {days} يوم', {'days': i.days}));
    final avatar = inset ? 64.0 : 84.0;
    return Container(
      margin: inset ? const EdgeInsets.symmetric(horizontal: 14) : EdgeInsets.zero,
      padding: EdgeInsets.fromLTRB(inset ? 16 : 22, inset ? 18 : 26, inset ? 16 : 22, inset ? 18 : 26),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.centerRight, end: Alignment.centerLeft, colors: [kSurface, const Color(0xFF2A1250).withValues(alpha: .9)]),
        borderRadius: inset ? BorderRadius.circular(24) : const BorderRadius.vertical(bottom: Radius.circular(32)),
        border: Border.all(color: Colors.white10),
      ),
      child: Row(children: [
        Container(
          width: avatar,
          height: avatar,
          decoration: BoxDecoration(gradient: kGrad, shape: BoxShape.circle, border: Border.all(color: Colors.white24, width: 2)),
          child: Icon(Icons.verified_user_rounded, color: Colors.white, size: avatar * .48),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(i.code.isEmpty ? '—' : i.code, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: inset ? 20 : 24, fontWeight: FontWeight.w800, letterSpacing: 1)),
            ),
            const SizedBox(height: 6),
            Text(trp('ينتهي الاشتراك: {date}', {'date': expText}), style: const TextStyle(color: kGrey, fontSize: 14.5)),
            if (remain.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(remain, style: TextStyle(color: expired ? const Color(0xFFFF5C7A) : kMagenta, fontSize: 14.5, fontWeight: FontWeight.w700)),
            ],
            const SizedBox(height: 3),
            Text(trp('الجهاز: {dev}', {'dev': i.device}), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kGrey, fontSize: 13)),
          ]),
        ),
      ]),
    );
  }
}

class _MoreTabState extends State<MoreTab> {
  late final Future<AccountInfo> _info = AccountInfo.load();

  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title:  Text(tr('تسجيل الخروج'), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        content:  Text(tr('هل تريد تسجيل الخروج من هذا الجهاز؟'), style: TextStyle(color: kGrey, height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child:  Text(tr('إلغاء'), style: TextStyle(color: Colors.white))),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child:  Text(tr('تسجيل الخروج'), style: TextStyle(color: Color(0xFFFF8FA3)))),
        ],
      ),
    );
    if (ok == true) await widget.onLogout();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AccountInfo>(
      future: _info,
      builder: (context, snap) {
        final i = snap.data;
        return ListView(
          padding: const EdgeInsets.only(bottom: 28),
          children: [
             Padding(
              padding: EdgeInsets.fromLTRB(22, 18, 22, 16),
              child: Text(tr('المزيد'), style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900)),
            ),
            if (i == null)
              const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator(color: kRed)))
            else
              AccountCard(info: i),
             SettingsSection(tr('التطبيق')),
            SettingsGroup(rows: [
              SettingsRow(icon: Icons.settings_rounded, title: tr('التفضيلات'), onTap: widget.onPreferences),
              SettingsRow(icon: Icons.download_rounded, title: tr('التنزيلات'), onTap: widget.onDownloads),
              SettingsRow(icon: Icons.system_update_alt_rounded, title: tr('التحقق من التحديث'), onTap: widget.onCheckUpdate),
            ]),
             SettingsSection(tr('الحساب')),
            SettingsGroup(rows: [
              SettingsRow(icon: Icons.logout_rounded, title: tr('تسجيل الخروج'), onTap: _confirmLogout, color: const Color(0xFFFF8FA3)),
            ]),
            const SizedBox(height: 56),
            Center(child: Text(i == null ? '' : trp('الإصدار {ver}', {'ver': i.version}), style: const TextStyle(color: kGrey, fontSize: 17))),
            const SizedBox(height: 8),
            Center(child: Text(tr('أفلام  •  مسلسلات  •  بث تلفزيوني مباشر'), style: TextStyle(color: kGrey.withValues(alpha: .6), fontSize: 14))),
            const SizedBox(height: 14),
            Center(child: Text('© Chaouki Hammami', style: TextStyle(color: kGrey.withValues(alpha: .6), fontSize: 15))),
          ],
        );
      },
    );
  }
}

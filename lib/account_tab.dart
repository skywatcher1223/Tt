// account_tab.dart — معلومات الحساب وتسجيل الخروج.
import 'package:flutter/material.dart';

import 'activation_page.dart';
import 'ha_service.dart';
import 'ha_store.dart';
import 'home_page.dart';
import 'theme.dart';

class AccountTab extends StatefulWidget {
  const AccountTab({super.key, required this.store});
  final HaStore store;

  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> {
  late Future<Map<String, String>> _info = _loadInfo();

  static String _two(int n) => n.toString().padLeft(2, '0');

  Future<Map<String, String>> _loadInfo() async {
    final code = await HaService.maskedCode();
    final exp = await HaService.expiresAt();
    final dev = await HaService.deviceName();
    final ver = await HaService.appVersion();
    final days = await HaService.daysLeft();
    return <String, String>{
      'الكود': code.isEmpty ? '—' : code,
      'ينتهي الاشتراك': exp == null ? '—' : '${exp.year}-${_two(exp.month)}-${_two(exp.day)}',
      'المتبقي': days == null ? '—' : (days < 0 ? 'منتهٍ' : '$days يوم'),
      'الجهاز': dev,
      'إصدار التطبيق': ver,
    };
  }

  Future<void> _logout() async {
    await HaService.logout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const ActivationPage(next: HomePage())),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 30),
      children: [
        const Text('حسابي', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .05),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: .10)),
          ),
          child: FutureBuilder<Map<String, String>>(
            future: _info,
            builder: (context, snap) {
              if (!snap.hasData) return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator(color: kMagenta)));
              return Column(
                children: [
                  for (final e in snap.data!.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          Text(e.key, style: const TextStyle(color: kMuted)),
                          const Spacer(),
                          Flexible(child: Text(e.value, textAlign: TextAlign.end, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => widget.store.load(force: true),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('تحديث القنوات'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _logout,
          icon: const Icon(Icons.logout_rounded, color: Color(0xFFFF8FA3)),
          label: const Text('تسجيل الخروج', style: TextStyle(color: Color(0xFFFF8FA3))),
        ),
      ],
    );
  }
}

// ha_widgets.dart — مكوّنات واجهة مشتركة بهوية التطبيق.
import 'package:flutter/material.dart';

import 'l10n.dart';
import 'ui_kit.dart';
import 'theme.dart';

/// زر رئيسي بتدرج البنفسجي→الوردي (نفس تدرج الشرائح النشطة في الرئيسية) مع توهّج خفيف.
class GradientButton extends StatelessWidget {
  const GradientButton({super.key, required this.label, required this.onPressed, this.height = 54});

  final String label;
  final VoidCallback onPressed;
  final double height;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(height / 2);
    return Material(
      color: Colors.transparent,
      child: Ink(
        height: height,
        decoration: BoxDecoration(
          gradient: kGrad,
          borderRadius: radius,
          boxShadow: [BoxShadow(color: kViolet.withValues(alpha: .35), blurRadius: 14, offset: const Offset(0, 4))],
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onPressed,
          child: Center(child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700))),
        ),
      ),
    );
  }
}

/// عنوان قسم في صفحات الإعدادات.
class SettingsSection extends StatelessWidget {
  const SettingsSection(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 26, 22, 12),
        child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
      );
}

/// بطاقة مستديرة تضم صفوفاً مفصولة بخطوط.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.rows});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) children.add(const Divider(height: 1, indent: 76, endIndent: 16));
      children.add(rows[i]);
    }
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: kSurface, borderRadius: BorderRadius.circular(24), border: Border.all(color: Colors.white10)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

/// صف إعداد: أيقونة، عنوان، وعنصر ختامي اختياري (سهم افتراضياً، أو زر/قيمة).
class SettingsRow extends StatelessWidget {
  const SettingsRow({super.key, required this.icon, required this.title, this.onTap, this.trailing, this.color, this.subtitle});
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(children: [
          Container(
            width: 46,
            height: 46,
            decoration: const BoxDecoration(color: kSurfaceHi, shape: BoxShape.circle),
            child: Icon(icon, color: color ?? Colors.white, size: 24),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: TextStyle(color: color ?? Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
              if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(subtitle!, style: const TextStyle(color: kGrey, fontSize: 13))),
            ]),
          ),
          trailing ?? Icon(AppLang.isRtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: (color ?? kGrey).withValues(alpha: .8)),
        ]),
      ),
    );
  }
}

/// زر صغير بتدرج التطبيق داخل الصفوف (مثل «تحديث»).
class MiniGradientButton extends StatelessWidget {
  const MiniGradientButton({super.key, required this.label, required this.onPressed, this.busy = false});
  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(gradient: kGrad, borderRadius: BorderRadius.circular(22)),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: busy ? null : onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
            child: busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(label, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
          ),
        ),
      ),
    );
  }
}

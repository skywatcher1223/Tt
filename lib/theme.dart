import 'package:flutter/material.dart';

const kBg = Color(0xFF05020D);
const kViolet = Color(0xFF8A3BFF);
const kMagenta = Color(0xFFFF3DD0);
const kBlue = Color(0xFF3B5BFF);
const kMuted = Color(0xFF9A90C2);
const kPanel = Color(0xFF0E0820);
const kCardDark = Color(0xFF0E0820);

// أسطح موحّدة بنفس عائلة الشريط السفلي (بنفسجية داكنة) بدل الرماديات المحايدة
const kSurface = Color(0xFF140E2B); // سطح مرتفع (الشريط السفلي، النوافذ)
const kSurfaceHi = Color(0xFF2A1F52); // العنصر المحدَّد
const kLive = Color(0xFFFF2D55); // أحمر «مباشر» الموحّد (نفس لون نقطة ورمز البث المباشر في الرئيسية)

const kGrad = LinearGradient(
  begin: Alignment.centerLeft,
  end: Alignment.centerRight,
  colors: [kViolet, kMagenta],
);

/// خلفية النيون البنفسجية المشتركة بين الصفحات.
class NeonBackground extends StatelessWidget {
  const NeonBackground({super.key, this.child});
  final Widget? child;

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
        const ColoredBox(color: kBg),
        blob(const Alignment(-1.1, .9), const Color(0xFF7B2CFF), .40),
        blob(const Alignment(1.1, -1.0), const Color(0xFF7B2CFF), .32),
        blob(const Alignment(1.0, 1.1), kMagenta, .18),
        if (child != null) child!,
      ],
    );
  }
}

/// السمة العامة للتطبيق: كل المكوّنات (نوافذ، رسائل، أزرار، مفاتيح…) من لوحة ألوان واحدة،
/// فتتناسق الشاشات القديمة والجديدة دون تعديل كل شاشة على حدة.
ThemeData buildHaTheme() {
  const scheme = ColorScheme.dark(
    primary: kViolet,
    secondary: kMagenta,
    surface: kBg,
    onSurface: Colors.white,
    onSurfaceVariant: kMuted,
    outline: kMuted,
    error: Color(0xFFFF5C7A),
  );
  return ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    scaffoldBackgroundColor: kBg,
    colorScheme: scheme,
    dialogTheme: DialogThemeData(
      backgroundColor: kSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: kSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: kSurface,
      actionTextColor: kMagenta,
      behavior: SnackBarBehavior.floating,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kViolet,
        foregroundColor: Colors.white,
        minimumSize: const Size(64, 46),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: BorderSide(color: kMuted.withValues(alpha: .6)),
        minimumSize: const Size(64, 46),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.all(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? kViolet : kSurfaceHi),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    dividerTheme: const DividerThemeData(color: Colors.white12, space: 1),
    popupMenuTheme: PopupMenuThemeData(color: kSurface, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: kSurfaceHi, borderRadius: BorderRadius.circular(8)),
      textStyle: const TextStyle(color: Colors.white, fontSize: 12),
    ),
    appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent, surfaceTintColor: Colors.transparent, elevation: 0, foregroundColor: Colors.white),
  );
}

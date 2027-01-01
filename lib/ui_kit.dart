// ui_kit.dart — ألوان وعناصر مشتركة بتصميم أسود/أحمر (شريط تنقل عائم، بطاقات بوستر).
import 'package:flutter/material.dart';

const kBlack = Color(0xFF05020D); // = kBg في theme.dart
const kRed = Color(0xFFB03DFF); // لون التمييز البنفسجي (اسم قديم)
const kGrey = Color(0xFF9A90C2);

/// شريط التنقل العائم: العنصر المحدد داخل حبّة رمادية.
class PillNav extends StatelessWidget {
  const PillNav({super.key, required this.index, required this.onTap, required this.icons, required this.labels});

  final int index;
  final ValueChanged<int> onTap;
  final List<IconData> icons;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 10, 8),
        child: Container(
          height: 64,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(color: const Color(0xFF140E2B), borderRadius: BorderRadius.circular(34)),
          child: Row(children: [
            for (var i = 0; i < icons.length; i++)
              Expanded(
                flex: i == index ? 14 : 10,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onTap(i),
                  child: Container(
                    decoration: BoxDecoration(color: i == index ? const Color(0xFF2A1F52) : null, borderRadius: BorderRadius.circular(28)),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(icons[i], size: 24, color: i == index ? Colors.white : kGrey),
                      const SizedBox(height: 2),
                      Text(labels[i],
                          maxLines: 1,
                          style: TextStyle(fontSize: 11, fontWeight: i == index ? FontWeight.w800 : FontWeight.w500, color: i == index ? Colors.white : kGrey)),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// زر بحجم «حبّة» بإطار رفيع (ترتيب، الباقة…).
class PillChip extends StatelessWidget {
  const PillChip({super.key, required this.label, required this.onTap, this.on = false, this.arrow = false});
  final String label;
  final VoidCallback onTap;
  final bool on;
  final bool arrow;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: on ? kRed : null,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: on ? kRed : Colors.white38),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
          if (arrow) const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 18),
        ]),
      ),
    );
  }
}

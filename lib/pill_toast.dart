// pill_toast.dart — رسالة قصيرة على شكل حبّة رمادية فاتحة تتسع لنصّها فقط (كالتصميم المرجعي).
// تُستعمل لإضافة القنوات للمفضلة وإزالتها: «تم الحفظ في المفضلة» / «تمت الإزالة من المفضلة».
import 'package:flutter/material.dart';

import 'theme.dart';

void showPillToast(BuildContext context, String text, {double bottom = 40, Duration duration = const Duration(milliseconds: 1600)}) {
  final mq = MediaQuery.of(context);
  const style = TextStyle(color: kBg, fontSize: 15, fontWeight: FontWeight.w500);
  final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.rtl, maxLines: 1)..layout();
  final w = tp.width + 60; // النص + الحشو الأفقي
  final side = ((mq.size.width - w) / 2).clamp(12.0, 4000.0).toDouble();
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Center(child: Text(text, maxLines: 1, style: style)),
      backgroundColor: const Color(0xFFE6E0FA), // لافندر فاتح من لوحة التطبيق
      behavior: SnackBarBehavior.floating,
      shape: const StadiumBorder(),
      elevation: 0,
      margin: EdgeInsets.fromLTRB(side, 0, side, mq.padding.bottom + bottom),
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 13),
      duration: duration,
    ));
}

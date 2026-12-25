// live_loader.dart — مؤشر تحميل القنوات المباشرة.
// يعرض اسم القناة والمرحلة الفعلية الجارية (اتصال / فتح البث / رابط احتياطي / تخزين مؤقت)
// وعدّاد ثوانٍ حقيقياً منذ لحظة الضغط على القناة. لا يعرض أي رقم مُختلَق.
import 'dart:async';

import 'package:flutter/material.dart';

import 'net_info.dart';
import 'l10n.dart';

class LiveLoader extends StatelessWidget {
  const LiveLoader({super.key, required this.name, required this.message, this.since, this.compact = false});

  final String name;
  final String message;

  /// لحظة بدء التحميل؛ إن كانت null يبدأ العدّ من ظهور المؤشر.
  final DateTime? since;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final big = !compact;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: big ? 40 : 26,
            height: big ? 40 : 26,
            child: CircularProgressIndicator(strokeWidth: big ? 3.5 : 2.5, color: Colors.white),
          ),
          SizedBox(height: big ? 12 : 7),
          LiveSpeedText(style: TextStyle(color: Colors.white, fontSize: big ? 16 : 12, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

/// معدل الاستقبال الحقيقي للتطبيق، محسوب من فرق TrafficStats بين عينتين.
class LiveSpeedText extends StatefulWidget {
  const LiveSpeedText({super.key, this.style});
  final TextStyle? style;

  @override
  State<LiveSpeedText> createState() => _LiveSpeedTextState();
}

class _LiveSpeedTextState extends State<LiveSpeedText> {
  Timer? _timer;
  int? _previous;
  int _bytesPerSecond = 0;

  @override
  void initState() {
    super.initState();
    _sample();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _sample());
  }

  Future<void> _sample() async {
    final current = await NetInfo.rxBytes();
    if (!mounted || current == null) return;
    final previous = _previous;
    _previous = current;
    if (previous == null) return;
    final delta = current - previous;
    if (delta >= 0) setState(() => _bytesPerSecond = delta);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text('${(_bytesPerSecond / 1024).round()} KB/s', style: widget.style, textDirection: TextDirection.ltr);
}

/// عدّاد ثوانٍ حقيقي (يُحدَّث كل ثانية ويتوقف عند إزالته من الشجرة).
class ElapsedText extends StatefulWidget {
  const ElapsedText({super.key, this.since, this.style});
  final DateTime? since;
  final TextStyle? style;

  @override
  State<ElapsedText> createState() => _ElapsedTextState();
}

class _ElapsedTextState extends State<ElapsedText> {
  late final DateTime _t0 = widget.since ?? DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = DateTime.now().difference(_t0).inSeconds;
    return Text('${s < 0 ? 0 : s} ${tr('ث')}', style: widget.style);
  }
}

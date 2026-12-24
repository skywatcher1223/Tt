// discover_pickers.dart — نوافذ الاختيار الخاصة بصفحة «اكتشف»:
//  • قائمة صفوف مستديرة بعلامة ✓ (الترتيب، السنة، التقييم، الباقة).
//  • قائمة بحث بأزرار راديو (اللغة).
//  • اختيار متعدد بمربعات ومسح/إلغاء/تطبيق (الأنواع).
import 'package:flutter/material.dart';

import 'theme.dart';
import 'ui_kit.dart';
import 'l10n.dart';

const TextStyle _title = TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800);
const TextStyle _row = TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700);

/// صفوف مستديرة؛ تُرجع [القيمة] (داخل قائمة ليُميَّز الإلغاء عن القيم الصفرية) أو null.
Future<List<T>?> showOptionsDialog<T>(BuildContext context, {required String title, required List<MapEntry<String, T>> options, required T current}) {
  return showDialog<List<T>>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 36),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .82),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 14),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.fromLTRB(6, 0, 6, 14), child: Text(title, style: _title)),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: options.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final o = options[i];
                  final on = o.value == current;
                  return Material(
                    color: on ? kSurfaceHi : kPanel,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      autofocus: on,
                      onTap: () => Navigator.of(ctx).pop(<T>[o.value]),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
                        child: Row(children: [
                          Expanded(child: Text(o.key, style: _row)),
                          if (on) const Icon(Icons.check_rounded, color: Colors.white),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    ),
  );
}

/// قائمة بحث بأزرار راديو وزر «إلغاء».
Future<List<T>?> showSearchPickDialog<T>(BuildContext context, {required String title, required String hint, required List<MapEntry<String, T>> options, required T current}) {
  return showDialog<List<T>>(
    context: context,
    builder: (ctx) {
      var q = '';
      return StatefulBuilder(builder: (ctx, setS) {
        final shown = q.isEmpty ? options : options.where((o) => o.key.contains(q.trim())).toList();
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 36),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .86),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 8),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.fromLTRB(6, 0, 6, 12), child: Text(title, style: _title)),
                TextField(
                  onChanged: (v) => setS(() => q = v),
                  style: const TextStyle(color: Colors.white, fontSize: 17),
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: const TextStyle(color: kGrey),
                    filled: true,
                    fillColor: kPanel,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: shown.isEmpty
                      ?  Padding(padding: EdgeInsets.all(28), child: Center(child: Text(tr('لا نتائج'), style: TextStyle(color: kGrey))))
                      : ListView.builder(
                          shrinkWrap: true,
                          itemCount: shown.length,
                          itemBuilder: (_, i) {
                            final o = shown[i];
                            final on = o.value == current;
                            return InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => Navigator.of(ctx).pop(<T>[o.value]),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
                                child: Row(children: [
                                  Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: on ? kRed : Colors.white, size: 26),
                                  const SizedBox(width: 14),
                                  Expanded(child: Text(o.key, style: const TextStyle(color: Colors.white, fontSize: 18))),
                                ]),
                              ),
                            );
                          },
                        ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(onPressed: () => Navigator.of(ctx).pop(), child:  Text(tr('إلغاء'), style: TextStyle(color: Colors.white, fontSize: 16))),
                ),
              ]),
            ),
          ),
        );
      });
    },
  );
}

/// اختيار متعدد بمربعات؛ يرجع المجموعة المختارة (فارغة = مسح) أو null عند الإلغاء.
Future<Set<String>?> showMultiPickDialog(BuildContext context, {required String title, required List<String> options, required Set<String> selected}) {
  return showDialog<Set<String>>(
    context: context,
    builder: (ctx) {
      final sel = <String>{...selected};
      return StatefulBuilder(builder: (ctx, setS) {
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 36),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .9),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.fromLTRB(24, 24, 24, 10), child: Text(title, style: _title)),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: options.length,
                  itemBuilder: (_, i) {
                    final g = options[i];
                    return InkWell(
                      onTap: () => setS(() => sel.contains(g) ? sel.remove(g) : sel.add(g)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                        child: Row(children: [
                          Expanded(child: Text(g, style: const TextStyle(color: Colors.white, fontSize: 18))),
                          Checkbox(value: sel.contains(g), onChanged: (_) => setS(() => sel.contains(g) ? sel.remove(g) : sel.add(g)), side: const BorderSide(color: Colors.white, width: 2)),
                        ]),
                      ),
                    );
                  },
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(children: [
                  TextButton(onPressed: () => Navigator.of(ctx).pop(<String>{...sel}), child:  Text(tr('تطبيق'), style: TextStyle(color: Colors.white, fontSize: 17))),
                  TextButton(onPressed: () => Navigator.of(ctx).pop(), child:  Text(tr('إلغاء'), style: TextStyle(color: Colors.white, fontSize: 17))),
                  const Spacer(),
                  TextButton(onPressed: () => setS(sel.clear), child:  Text(tr('مسح'), style: TextStyle(color: Colors.white, fontSize: 17))),
                ]),
              ),
            ]),
          ),
        );
      });
    },
  );
}

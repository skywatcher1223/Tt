import 'ha_cached_image.dart';
// person_page.dart — صفحة ممثل: الصورة والنبذة وأعماله الموجودة في مكتبتك.
import 'package:flutter/material.dart';

import 'discover_page.dart';
import 'ha_service.dart';
import 'ui_kit.dart';
import 'vod_detail_page.dart';
import 'l10n.dart';

class PersonPage extends StatefulWidget {
  const PersonPage({super.key, required this.personId, required this.name, this.photo, required this.onToggle, this.isSaved});

  final dynamic personId;
  final String name; // يظهر فوراً قبل وصول البيانات
  final String? photo;
  final void Function(Map<String, dynamic>) onToggle;
  final bool Function(Map<String, dynamic>)? isSaved;

  @override
  State<PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<PersonPage> {
  bool _loading = true;
  String? _err;
  Map<String, dynamic> _p = <String, dynamic>{};
  List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  int _total = 0;
  bool _more = false; // توسيع النبذة

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = null;
    });
    try {
      final j = await HaService.vodPerson(widget.personId);
      if (j['success'] != true) throw HaException((j['message'] ?? tr('تعذّر تحميل الصفحة')).toString());
      if (!mounted) return;
      setState(() {
        _p = j['person'] is Map ? Map<String, dynamic>.from(j['person'] as Map) : <String, dynamic>{};
        _items = (j['items'] is List ? j['items'] as List : const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _total = (j['credits_total'] as num?)?.toInt() ?? 0;
        _loading = false;
      });
    } on HaException catch (e) {
      if (mounted) setState(() { _loading = false; _err = e.message; });
    } catch (_) {
      if (mounted) setState(() { _loading = false; _err = tr('تعذّر تحميل الصفحة'); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = '${_p['photo'] ?? widget.photo ?? ''}'.trim();
    final name = '${_p['name'] ?? widget.name}';
    final bio = '${_p['biography'] ?? ''}'.trim();
    final facts = <String>[
      if ('${_p['birthday'] ?? ''}'.isNotEmpty) trp('وُلد: {d}', {'d': _p['birthday']}),
      if ('${_p['deathday'] ?? ''}'.isNotEmpty) trp('توفي: {d}', {'d': _p['deathday']}),
      if ('${_p['place_of_birth'] ?? ''}'.isNotEmpty) '${_p['place_of_birth']}',
    ];
    return Scaffold(
      backgroundColor: kBlack,
      appBar: AppBar(backgroundColor: kBlack, elevation: 0, foregroundColor: Colors.white),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 30),
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            ClipOval(
              child: SizedBox(
                width: 96,
                height: 96,
                child: photo.isEmpty
                    ? Container(color: const Color(0xFF1B1038), child: const Icon(Icons.person_rounded, color: Colors.white38, size: 44))
                    : HaCachedImage(photo, fit: BoxFit.cover, alignment: Alignment.topCenter, cacheWidth: 300, errorBuilder: (_, __, ___) => Container(color: const Color(0xFF1B1038))),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900, height: 1.2)),
                if (facts.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(facts.join('  •  '), style: const TextStyle(color: kGrey, fontSize: 13, height: 1.4))),
              ]),
            ),
          ]),
          if (_loading) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator(color: kRed))),
          if (_err != null)
            Padding(
              padding: const EdgeInsets.only(top: 30),
              child: Column(children: [
                Text(_err!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                const SizedBox(height: 10),
                FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: kRed), onPressed: _load, icon: const Icon(Icons.refresh_rounded), label:  Text(tr('إعادة المحاولة'))),
              ]),
            ),
          if (bio.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: GestureDetector(
                onTap: () => setState(() => _more = !_more),
                child: Text(bio, maxLines: _more ? null : 5, overflow: _more ? TextOverflow.visible : TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFD7D0F0), height: 1.8, fontSize: 14.5)),
              ),
            ),
          if (!_loading && _err == null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 24, 0, 10),
              child: Text(_items.isEmpty ? tr('لا توجد أعمال له في مكتبتك') : trp('أعماله في مكتبتك ({n})', {'n': _items.length}), style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
            ),
            if (_items.isEmpty && _total > 0)
              Text(trp('له {t} عملاً في قاعدة البيانات العامة، لكن لا يتوفر منها شيء عندك حالياً.', {'t': _total}), style: const TextStyle(color: kGrey, height: 1.6)),
            if (_items.isNotEmpty)
              LayoutBuilder(builder: (context, box) {
                final cols = box.maxWidth >= 600 ? 5 : 3;
                const gap = 12.0;
                final w = (box.maxWidth - gap * (cols - 1)) / cols;
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 14, crossAxisSpacing: gap, childAspectRatio: w / (w * 1.5 + vodTextExtra(context))),
                  itemCount: _items.length,
                  itemBuilder: (_, i) => VodPoster(
                    item: _items[i],
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => VodDetailPage(item: _items[i], related: _items, onToggle: widget.onToggle, isSaved: widget.isSaved),
                    )),
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }
}

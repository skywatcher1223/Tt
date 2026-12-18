// channels_browse_page.dart — تصفح القنوات حسب التصنيف مع بحث.
import 'package:flutter/material.dart';

import 'ha_store.dart';
import 'theme.dart';
import 'widgets.dart';

class ChannelsBrowsePage extends StatefulWidget {
  const ChannelsBrowsePage({super.key, required this.store, required this.title, this.cats});
  final HaStore store;
  final String title;

  /// التصنيفات المعروضة (null = كل التصنيفات).
  final List<String>? cats;

  @override
  State<ChannelsBrowsePage> createState() => _ChannelsBrowsePageState();
}

class _ChannelsBrowsePageState extends State<ChannelsBrowsePage> {
  static const _all = 'الكل';
  String _cat = _all;
  String _q = '';
  bool _searching = false;
  final _ctrl = TextEditingController();

  HaStore get s => widget.store;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  List<String> get _cats => widget.cats ?? s.categories;

  List<Map<String, dynamic>> get _visible {
    final q = _q.trim().toLowerCase();
    final allowed = _cats.toSet();
    final base = _cat == _all
        ? (widget.cats == null ? s.channels : s.channels.where((c) => allowed.contains('${c['category'] ?? 'عامة'}')).toList())
        : s.inCategory(_cat);
    if (q.isEmpty) return base;
    return base.where((c) => '${c['name']}'.toLowerCase().contains(q)).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: NeonBackground(
        child: SafeArea(
          child: AnimatedBuilder(
            animation: s,
            builder: (context, _) {
              final list = _visible;
              final labels = <String>[_all, ..._cats];
              return Column(
                children: [
                  _header(),
                  SizedBox(
                    height: 46,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      itemCount: labels.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final l = labels[i], on = l == _cat;
                        return GestureDetector(
                          onTap: () => setState(() => _cat = l),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              gradient: on ? kGrad : null,
                              color: on ? null : Colors.white.withValues(alpha: .06),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: Colors.white.withValues(alpha: on ? 0 : .10)),
                            ),
                            child: Text(l == _all ? l : HaStore.displayName(l), style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: on ? FontWeight.w800 : FontWeight.w500)),
                          ),
                        );
                      },
                    ),
                  ),
                  Expanded(
                    child: list.isEmpty
                        ? const Center(child: Text('لا توجد قنوات مطابقة', style: TextStyle(color: kMuted)))
                        : ChannelGridView(store: s, list: list),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
      child: Row(
        children: [
          IconButton(onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_forward_rounded, color: Colors.white)),
          Expanded(
            child: _searching
                ? TextField(
                    controller: _ctrl,
                    autofocus: true,
                    style: const TextStyle(color: Colors.white),
                    cursorColor: kMagenta,
                    onChanged: (v) => setState(() => _q = v),
                    decoration: InputDecoration(
                      hintText: 'ابحث عن قناة…',
                      hintStyle: TextStyle(color: Colors.white.withValues(alpha: .35)),
                      border: InputBorder.none,
                    ),
                  )
                : Text(_cat == _all ? widget.title : HaStore.displayName(_cat), style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
          ),
          IconButton(
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) {
                _q = '';
                _ctrl.clear();
              }
            }),
            icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded, color: Colors.white),
          ),
        ],
      ),
    );
  }
}

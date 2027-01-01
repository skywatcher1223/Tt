// search_tab.dart — البحث السريع عن القنوات بالاسم.
import 'package:flutter/material.dart';

import 'ha_store.dart';
import 'theme.dart';
import 'widgets.dart';

class SearchTab extends StatefulWidget {
  const SearchTab({super.key, required this.store});
  final HaStore store;

  @override
  State<SearchTab> createState() => _SearchTabState();
}

class _SearchTabState extends State<SearchTab> {
  final _ctrl = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: TextField(
            controller: _ctrl,
            style: const TextStyle(color: Colors.white),
            cursorColor: kMagenta,
            onChanged: (v) => setState(() => _q = v),
            decoration: InputDecoration(
              hintText: 'ابحث عن قناة…',
              hintStyle: TextStyle(color: Colors.white.withValues(alpha: .35)),
              prefixIcon: const Icon(Icons.search_rounded, color: kMuted),
              suffixIcon: _q.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () => setState(() {
                        _q = '';
                        _ctrl.clear();
                      }),
                      icon: const Icon(Icons.close_rounded, color: kMuted),
                    ),
              filled: true,
              fillColor: Colors.white.withValues(alpha: .07),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: const BorderSide(color: kViolet, width: 1.4)),
            ),
          ),
        ),
        Expanded(
          child: AnimatedBuilder(
            animation: s,
            builder: (context, _) {
              final q = _q.trim().toLowerCase();
              if (q.isEmpty) {
                return const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.search_rounded, color: kMuted, size: 56),
                      SizedBox(height: 10),
                      Text('اكتب اسم القناة للبحث', style: TextStyle(color: kMuted)),
                    ],
                  ),
                );
              }
              final list = s.channels.where((c) => '${c['name']}'.toLowerCase().contains(q)).toList();
              if (list.isEmpty) return const Center(child: Text('لا نتائج مطابقة', style: TextStyle(color: kMuted)));
              return ChannelGridView(store: s, list: list);
            },
          ),
        ),
      ],
    );
  }
}

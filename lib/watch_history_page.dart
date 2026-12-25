// watch_history_page.dart — «سجل المشاهدة»: كل الأعمال غير المكتملة، مع تحديد وحذف.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cw_card.dart';
import 'l10n.dart';
import 'ui_kit.dart' show kBlack;
import 'watch_progress.dart';

class WatchHistoryPage extends StatefulWidget {
  const WatchHistoryPage({super.key, required this.onPlay});

  /// يفتح المشغّل للعنصر i من القائمة ويكتمل عند الرجوع منه.
  final Future<void> Function(List<Map<String, dynamic>> list, int index) onPlay;

  @override
  State<WatchHistoryPage> createState() => _WatchHistoryPageState();
}

class _WatchHistoryPageState extends State<WatchHistoryPage> {
  List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  bool _loading = true;
  bool _selecting = false;
  final Set<String> _sel = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await WatchProgress.list();
    if (!mounted) return;
    setState(() {
      _items = l;
      _loading = false;
      _sel.removeWhere((id) => !l.any((m) => '${m['id']}' == id));
      if (l.isEmpty) _selecting = false;
    });
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B1038),
        title: Text(title, style: const TextStyle(color: Colors.white)),
        content: Text(body, style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('إلغاء'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), style: FilledButton.styleFrom(backgroundColor: kCwRed), child: Text(action)),
        ],
      ),
    );
    return ok == true;
  }

  void _toggleSelecting() {
    if (_items.isEmpty) return;
    setState(() {
      _selecting = !_selecting;
      _sel.clear();
    });
  }

  Future<void> _delete() async {
    // في وضع التحديد: يحذف المحدَّد. وخارجه: يمسح السجل كله.
    final all = !_selecting;
    if (_items.isEmpty || (!all && _sel.isEmpty)) return;
    final ok = all
        ? await _confirm(tr('مسح السجل'), tr('سيُمسح سجل المشاهدة كاملاً.'), tr('مسح'))
        : await _confirm(tr('حذف من السجل'), trp('حذف {n} من السجل؟', {'n': _sel.length}), tr('حذف'));
    if (!ok) return;
    HapticFeedback.mediumImpact();
    await WatchProgress.remove(all ? _items.map((m) => m['id']) : _sel);
    _selecting = false;
    _sel.clear();
    await _load();
  }

  Future<void> _open(int i) async {
    await widget.onPlay(_items, i);
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final canDelete = _items.isNotEmpty && (!_selecting || _sel.isNotEmpty);
    return Scaffold(
      backgroundColor: kBlack,
      appBar: AppBar(
        backgroundColor: kBlack,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(tr('سجل المشاهدة'), style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: tr('تحديد'),
            onPressed: _items.isEmpty ? null : _toggleSelecting,
            icon: Icon(_selecting ? Icons.close_rounded : Icons.edit_note_rounded, color: _items.isEmpty ? Colors.white24 : (_selecting ? kCwRed : Colors.white70)),
          ),
          IconButton(
            tooltip: _selecting ? tr('حذف المحدد') : tr('مسح السجل'),
            onPressed: canDelete ? _delete : null,
            icon: Icon(Icons.delete_outline_rounded, color: canDelete ? Colors.white : Colors.white24),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: kCwRed))
          : _items.isEmpty
              ? Center(child: Text(tr('لا يوجد شيء في سجل المشاهدة'), style: const TextStyle(color: Colors.white54, fontSize: 15)))
              : LayoutBuilder(builder: (context, c) {
                  const pad = 16.0, gap = 14.0;
                  final w = (c.maxWidth - pad * 2 - gap) / 2;
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(pad, 12, pad, 24),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      crossAxisSpacing: gap,
                      mainAxisSpacing: 16,
                      mainAxisExtent: w * 9 / 16 + 8 + cwTextExtra(context),
                    ),
                    itemCount: _items.length,
                    itemBuilder: (_, i) {
                      final m = _items[i];
                      final id = '${m['id']}';
                      return CwCard(
                        item: m,
                        selecting: _selecting,
                        selected: _sel.contains(id),
                        onTap: () {
                          if (!_selecting) {
                            _open(i);
                            return;
                          }
                          setState(() => _sel.contains(id) ? _sel.remove(id) : _sel.add(id));
                        },
                        onLongPress: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _selecting = true;
                            _sel.add(id);
                          });
                        },
                      );
                    },
                  );
                }),
    );
  }
}

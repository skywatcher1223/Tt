import 'ha_cached_image.dart';
// downloads_page.dart — التنزيلات: تشغيل بلا إنترنت، متابعة التقدّم، حذف.
import 'package:flutter/material.dart';

import 'download_service.dart';
import 'vod_player.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'l10n.dart';

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  final _svc = DownloadService.I;

  @override
  void initState() {
    super.initState();
    _svc.load();
  }

  String _size(num b) {
    if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(2)} ${tr('غ.ب')}';
    return '${(b / (1 << 20)).toStringAsFixed(0)} ${tr('م.ب')}';
  }

  String _title(Map<String, dynamic> m) {
    if (m['kind'] == 'episode') {
      final s = '${m['series_name'] ?? m['name'] ?? ''}';
      return '$s — ${trp('م{s} ح{e}', {'s': m['season'], 'e': m['episode_num']})}';
    }
    return '${m['name'] ?? ''}';
  }

  void _play(Map<String, dynamic> m) {
    final path = _svc.localPath(m['id']);
    if (path == null) {
      ScaffoldMessenger.of(context).showSnackBar( SnackBar(content: Text(tr('الملف غير موجود، أعد التنزيل'))));
      return;
    }
    final item = <String, dynamic>{...m, 'local_path': path};
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VodPlayerPage(channels: <Map<String, dynamic>>[item], index: 0)));
  }

  Future<void> _confirmRemove(Map<String, dynamic> m) async {
    final active = m['status'] == 'downloading' || m['status'] == 'queued';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: kCardDark,
        title: Text(active ? tr('إلغاء التنزيل؟') : tr('حذف من التنزيلات؟'), style: const TextStyle(color: Colors.white)),
        content: Text(_title(m), style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child:  Text(tr('تراجع'))),
          FilledButton(onPressed: () => Navigator.of(c).pop(true), child: Text(active ? tr('إلغاء') : tr('حذف'))),
        ],
      ),
    );
    if (ok == true) await _svc.remove(m['id']);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBlack,
      appBar: AppBar(backgroundColor: kBlack, elevation: 0, foregroundColor: Colors.white, title:  Text(tr('التنزيلات'))),
      body: AnimatedBuilder(
        animation: _svc,
        builder: (context, _) {
          final list = _svc.items;
          if (list.isEmpty) {
            return  Center(
              child: Padding(
                padding: EdgeInsets.all(30),
                child: Text(tr('لا توجد تنزيلات بعد.\nافتح فيلماً أو حلقة واضغط «تنزيل».'), textAlign: TextAlign.center, style: TextStyle(color: kGrey, height: 1.8)),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 30),
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(trp('المساحة المستخدمة: {x}', {'x': _size(_svc.totalBytes)}), style: const TextStyle(color: kGrey, fontSize: 13)),
              ),
              for (final m in list) _row(m),
            ],
          );
        },
      ),
    );
  }

  Widget _row(Map<String, dynamic> m) {
    final st = '${m['status']}';
    final id = '${m['id']}';
    final prog = _svc.progress[id];
    final logo = '${m['logo_url'] ?? ''}'.trim();
    Widget sub;
    if (st == 'done') {
      sub = Text(_size((m['bytes'] as num?) ?? 0), style: const TextStyle(color: kGrey, fontSize: 12.5));
    } else if (st == 'failed') {
      sub = Text(tr('${m['error'] ?? 'فشل التنزيل'}'), style: const TextStyle(color: Color(0xFFFF8FA3), fontSize: 12.5));
    } else if (st == 'queued') {
      sub =  Text(tr('في الانتظار…'), style: TextStyle(color: kGrey, fontSize: 12.5));
    } else {
      final got = (m['bytes'] as num?) ?? 0;
      sub = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        LinearProgressIndicator(value: prog, minHeight: 4, color: kRed, backgroundColor: Colors.white12),
        const SizedBox(height: 4),
        Text(prog == null ? _size(got) : '${(prog * 100).round()}% • ${_size(got)}', style: const TextStyle(color: kGrey, fontSize: 12.5)),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: InkWell(
        onTap: st == 'done' ? () => _play(m) : null,
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 56,
              height: 80,
              child: logo.isEmpty
                  ? Container(color: const Color(0xFF1B1038))
                  : HaCachedImage(logo, fit: BoxFit.cover, cacheWidth: 200, errorBuilder: (_, __, ___) => Container(color: const Color(0xFF1B1038))),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_title(m), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, height: 1.3)),
              const SizedBox(height: 6),
              sub,
            ]),
          ),
          if (st == 'done') const Icon(Icons.play_circle_fill_rounded, color: kRed, size: 34),
          IconButton(
            tooltip: st == 'downloading' || st == 'queued' ? tr('إلغاء') : tr('حذف'),
            onPressed: () => _confirmRemove(m),
            icon: Icon(st == 'downloading' || st == 'queued' ? Icons.close_rounded : Icons.delete_outline_rounded, color: Colors.white54),
          ),
        ]),
      ),
    );
  }
}

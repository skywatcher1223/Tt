// sync_service.dart — مزامنة المفضلة وتقدّم المشاهدة بين أجهزة الكود الواحد.
// الأسلوب: نزّل ← ادمج ← ارفع. المفضلة بدمج ثلاثي (محلي/بعيد/آخر لقطة) فتُحترم عمليات الحذف،
// وتقدّم المشاهدة بالأحدث زمناً مع «شاهد إكمال» حتى لا يعود عمل أنهيته من جهاز آخر.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'error_reporter.dart';
import 'ha_service.dart';
import 'url_scrub.dart';
import 'watch_progress.dart';

class SyncService {
  SyncService._();

  /// يزداد بعد كل دمج غيّر البيانات المحلية؛ الصفحات تستمع له لتحديث نفسها.
  static final ValueNotifier<int> merged = ValueNotifier<int>(0);

  static bool _busy = false;
  static int _last = 0;

  static Set<String> _merge3(Set<String> local, Set<String> remote, Set<String> snap) {
    final added = local.difference(snap), removed = snap.difference(local);
    return remote.union(added).difference(removed);
  }

  static Map<String, dynamic> _asMap(String? s) {
    try {
      final d = jsonDecode(s ?? '{}');
      if (d is Map) return Map<String, dynamic>.from(d);
    } catch (_) {}
    return <String, dynamic>{};
  }

  static List<Map<String, dynamic>> _objs(dynamic v) =>
      (v is List ? v : const []).whereType<Map>().map(UrlScrub.clean).toList(); // لا روابط بثّ من السيرفر ولا إليه

  /// [force] يتجاوز حدّ دقيقة بين عمليتين. لا يرمي استثناءات أبداً.
  static Future<void> sync({bool force = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_busy || (!force && now - _last < 60000)) return;
    _busy = true;
    try {
      if (!await HaService.hasSession()) return;
      final p = await SharedPreferences.getInstance();
      final r = await HaService.syncGet();
      if (r['success'] != true || r['enabled'] == false) return; // الجدول غير مُفعّل: لا مزامنة
      final remote = r['data'] is Map ? Map<String, dynamic>.from(r['data'] as Map) : <String, dynamic>{};
      final snap = _asMap(p.getString('sync_snap'));

      // ---- المفضلة (قنوات): دمج ثلاثي بالمعرّفات
      final favs = _merge3((p.getStringList('favs') ?? <String>[]).toSet(), _strs(remote['favs']), _strs(snap['favs']));

      // ---- مفضلة الأفلام/المسلسلات: دمج ثلاثي بالمعرّفات، ونحتفظ بالعنصر الكامل
      final localVod = <String, Map<String, dynamic>>{};
      for (final s in p.getStringList('vod_favs') ?? const <String>[]) {
        try {
          final m = UrlScrub.clean(jsonDecode(s) as Map);
          localVod['${m['id']}'] = m;
        } catch (_) {}
      }
      final remoteVod = <String, Map<String, dynamic>>{for (final m in _objs(remote['vod_favs'])) '${m['id']}': m};
      final vodIds = _merge3(localVod.keys.toSet(), remoteVod.keys.toSet(), _strs(snap['vod']));
      final vodList = <Map<String, dynamic>>[
        for (final id in vodIds)
          if (localVod[id] != null || remoteVod[id] != null) (localVod[id] ?? remoteVod[id]!),
      ];

      // ---- شاهد الإكمال والحلقات المكتملة
      final fin = <String, dynamic>{..._asMap(p.getString(WatchProgress.finKey))};
      _asMap(jsonEncode(remote['fin'] ?? {})).forEach((k, v) {
        if (((v as num?) ?? 0) > ((fin[k] as num?) ?? 0)) fin[k] = v;
      });
      final done = <String>{...(p.getStringList('done_eps') ?? const <String>[]), ..._strs(remote['done'])};

      // ---- آخر حلقة لكل مسلسل: الأحدث
      final lastep = <String, dynamic>{};
      for (final k in p.getKeys().where((k) => k.startsWith('lastep_'))) {
        lastep[k.substring(7)] = _asMap(p.getString(k));
      }
      _asMap(jsonEncode(remote['lastep'] ?? {})).forEach((sid, v) {
        final mine = lastep[sid];
        final a = v is Map ? ((v['ts'] as num?) ?? 0) : 0, b = mine is Map ? ((mine['ts'] as num?) ?? 0) : 0;
        if (a > b) lastep[sid] = v;
      });

      // ---- تقدّم المشاهدة: الأحدث لكل عنصر، ويُسقَط ما أُكمل بعده، وعنصر واحد لكل مسلسل
      final byId = <String, Map<String, dynamic>>{};
      for (final m in [...await WatchProgress.list(), ..._objs(remote['progress'])]) {
        final id = '${m['id']}';
        final cur = byId[id];
        if (cur == null || ((m['_ts'] as num?) ?? 0) > ((cur['_ts'] as num?) ?? 0)) byId[id] = UrlScrub.clean(m);
      }
      final alive = byId.values.where((m) => ((m['_ts'] as num?) ?? 0) > ((fin['${m['id']}'] as num?) ?? 0)).toList()
        ..sort((a, b) => ((b['_ts'] as num?) ?? 0).compareTo((a['_ts'] as num?) ?? 0));
      final seenSeries = <String>{};
      final progress = <Map<String, dynamic>>[];
      for (final m in alive) {
        if (m['kind'] == 'episode' && !seenSeries.add('${m['series_row_id']}')) continue;
        progress.add(m);
        if (progress.length >= 12) break;
      }

      // ---- كتابة محلية
      await p.setStringList('favs', favs.toList());
      await p.setStringList('vod_favs', vodList.map(jsonEncode).toList());
      await p.setString(WatchProgress.finKey, jsonEncode(fin));
      await p.setStringList('done_eps', done.length > 3000 ? done.toList().sublist(done.length - 3000) : done.toList());
      lastep.forEach((sid, v) => p.setString('lastep_$sid', jsonEncode(v)));
      for (final id in byId.keys) {
        if (!progress.any((m) => '${m['id']}' == id)) {
          await p.remove('pos_$id');
          await p.remove('dur_$id');
        }
      }
      for (final m in progress) {
        await p.setInt('pos_${m['id']}', (m['_pos'] as num?)?.toInt() ?? 0);
        await p.setInt('dur_${m['id']}', (m['_dur'] as num?)?.toInt() ?? 0);
      }
      await p.setStringList('cw', progress.map(jsonEncode).toList());

      // ---- رفع + لقطة للمرة القادمة
      final payload = <String, dynamic>{
        'v': 1, 'favs': favs.toList(), 'vod_favs': vodList, 'progress': progress,
        'fin': fin, 'done': done.toList(), 'lastep': lastep,
      };
      final up = await HaService.syncPut(payload);
      if (up['success'] == true) {
        await p.setString('sync_snap', jsonEncode(<String, dynamic>{'favs': favs.toList(), 'vod': vodIds.toList()}));
      }
      _last = DateTime.now().millisecondsSinceEpoch;
      merged.value++;
    } catch (e) {
      // المزامنة تحسين اختياري: أي فشل لا يؤثر على التطبيق، لكن نُبلغ عنه (بلا نص قد يحوي روابط)
      if (e is! HaException && e is! SessionExpired) {
        ErrorReporter.report('error', 'فشل المزامنة: ${e.runtimeType}');
      }
    } finally {
      _busy = false;
    }
  }

  static Set<String> _strs(dynamic v) => (v is List ? v : const []).map((e) => '$e').toSet();
}

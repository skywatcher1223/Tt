import 'package:flutter/foundation.dart';

import 'ha_cached_image.dart';
import 'ha_service.dart';
import 'sources/vod_sources.dart';
import 'tmdb_meta.dart';
import 'vod_poster.dart';

/// يجلب ملصق العمل تلقائياً عندما لا تحمل قوائم الرئيسية أي رابط صورة،
/// فيظهر الملصق في البطاقات والهيرو دون الحاجة لفتح صفحة التفاصيل.
class VodPosterResolver {
  VodPosterResolver._();

  /// يتغيّر كلما وُجد ملصق جديد؛ الواجهات تستمع إليه وتعيد الرسم.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static final Set<String> _busy = <String>{};
  static final Set<String> _failed = <String>{};
  static int _running = 0;
  static const int _maxParallel = 16;
  static final List<Map<String, dynamic>> _queue = <Map<String, dynamic>>[];

  static String _key(Map<String, dynamic> item) => '${item['id'] ?? ''}';

  /// true إذا جُرّب جلب ملصق هذا العمل ولم يوجد له أي ملصق.
  static bool hasFailed(Map<String, dynamic> item) => getVodPoster(item).isEmpty && _failed.contains(_key(item));

  /// آمن للاستدعاء من build: لا يفعل شيئاً إن وُجد ملصق أو سبق الطلب.
  static void ensure(Map<String, dynamic> item, {bool priority = false}) {
    final k = _key(item);
    if (k.isEmpty || k == 'null') return;
    if (getVodPoster(item).isNotEmpty) return;
    if (_busy.contains(k) || _failed.contains(k)) return;
    _busy.add(k);
    if (priority) {
      _queue.insert(0, item); // الهيرو أولاً
    } else {
      _queue.add(item);
    }
    _pump();
  }

  static void _pump() {
    while (_running < _maxParallel && _queue.isNotEmpty) {
      final it = _queue.removeAt(0);
      _running++;
      _fetch(it).whenComplete(() {
        _running--;
        _pump();
      });
    }
  }

  static Future<void> _fetch(Map<String, dynamic> item) async {
    final k = _key(item);
    try {
      Map<String, dynamic> det = <String, dynamic>{};
      if (VodSources.owns(item['id'])) {
        det = await TmdbMeta.get(item); // TMDB أولاً، ثم المصدر نفسه
        if (getVodPoster(det).isEmpty) det = await VodSources.hydrate(item);
      } else {
        final j = await HaService.vodDetails(item['id']);
        if (j['success'] == true) det = Map<String, dynamic>.from(j);
      }
      final url = getVodPoster(<String, dynamic>{...item, ...det});
      if (url.isEmpty) {
        _failed.add(k);
      } else {
        VodPosterRegistry.remember(item, url);
        HaImageCache.warm(<String>[url], parallel: 1);
        revision.value++;
      }
    } catch (_) {
      _failed.add(k);
    } finally {
      _busy.remove(k);
    }
  }
}

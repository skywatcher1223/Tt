// download_service.dart — تنزيل الأفلام والحلقات بخدمة النظام في الخلفية.
// يعتمد على background_downloader حتى يستمر النقل عند تصغير التطبيق أو إغلاق واجهته.
// Android: WorkManager مع الاستئناف التلقائي، وUIDT للتحميلات التي بدأها المستخدم على Android 14+.
// لا نحفظ رابط المصدر أو بياناته الحساسة في SharedPreferences.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'error_reporter.dart';
import 'l10n.dart';

class DownloadService extends ChangeNotifier {
  DownloadService._();
  static final DownloadService I = DownloadService._();

  static const _key = 'downloads';
  static const _fields = [
    'id', 'name', 'logo_url', 'kind', 'series_row_id', 'series_name', 'season', 'episode_num', 'title', 'duration_secs',
    'backdrop_url', 'plot', 'year', 'rating', 'tmdb_id', 'category', 'lang', 'runtime', 'genres', '_source_refs',
  ];
  static const _exts = {'mp4', 'mkv', 'avi', 'mov', 'm4v', 'webm', 'ts', 'flv', 'wmv'};

  final List<Map<String, dynamic>> items = <Map<String, dynamic>>[];
  final Map<String, double> progress = <String, double>{};
  final Map<String, Transfer> _transfers = <String, Transfer>{};
  final Map<String, StreamSubscription<TaskUpdate>> _transferSubscriptions = <String, StreamSubscription<TaskUpdate>>{};
  bool _loaded = false;
  bool _initializing = false;
  bool _initialized = false;

  String _taskId(String id) => 'hatv_${sha256.convert(utf8.encode(id)).toString().substring(0, 32)}';

  Future<void> initialize() async {
    if (_initialized || _initializing) return;
    _initializing = true;
    try {
      final downloader = FileDownloader();
      downloader.configureNotification(
        running: const TaskNotification('HA TV • جارٍ التحميل', '{displayName} • {progress}'),
        complete: const TaskNotification('HA TV • اكتمل التحميل', '{displayName}'),
        error: const TaskNotification('HA TV • فشل التحميل', '{displayName}'),
        paused: const TaskNotification('HA TV • توقف مؤقتاً', '{displayName}'),
        progressBar: true,
      );
      await downloader.start(autoCleanDatabase: true);
      await downloader.transfers.rehydrateFromDatabase();
      _initialized = true;
    } catch (e) {
      ErrorReporter.report('download', 'تعذر تهيئة التنزيل في الخلفية: ${e.runtimeType}');
    } finally {
      _initializing = false;
    }
  }

  Future<void> load() async {
    if (_loaded) return;
    await initialize();
    _loaded = true;
    final p = await SharedPreferences.getInstance();
    for (final s in p.getStringList(_key) ?? const <String>[]) {
      try {
        final m = Map<String, dynamic>.from(jsonDecode(s) as Map);
        if (m['status'] == 'done') {
          if (!File('${m['path']}').existsSync()) continue;
        }
        if (m['status'] != 'done') {
          m['status'] = 'failed';
          m['error'] = 'توقف التنزيل مؤقتاً؛ أعد المحاولة لاستكماله';
        }
        items.add(m);
      } catch (_) {}
    }

    // استعادة حالة المهام التي أكملها Android أو ما زالت تعمل أثناء غياب التطبيق.
    for (final transfer in FileDownloader().transfers.all()) {
      final meta = _decodeMeta(transfer.task.metaData);
      final id = '${meta['id'] ?? ''}';
      if (id.isEmpty) continue;
      _transfers[id] = transfer;
      _watchTransfer(id, transfer);
      var m = get(id);
      if (m == null) {
        final restoredPath = await transfer.task.filePath();
        m = <String, dynamic>{...meta, 'id': id, 'path': restoredPath, 'bytes': 0, 'total': 0, 'task_id': transfer.taskId};
        items.insert(0, m);
      }
      _applyStatus(m, transfer.status);
      if (transfer.progress != null) progress[id] = transfer.progress!;
      if (m['status'] == 'done') {
        final f = File('${m['path']}');
        if (f.existsSync()) m['bytes'] = f.lengthSync();
      }
    }
    await _save();
    notifyListeners();
  }

  Map<String, dynamic> _decodeMeta(String? value) {
    if (value == null || value.isEmpty) return <String, dynamic>{};
    try { return Map<String, dynamic>.from(jsonDecode(value) as Map); } catch (_) { return <String, dynamic>{}; }
  }

  Map<String, dynamic>? get(dynamic id) {
    for (final m in items) {
      if ('${m['id']}' == '$id') return m;
    }
    return null;
  }

  String? status(dynamic id) => get(id)?['status'] as String?;

  String? localPath(dynamic id) {
    final m = get(id);
    if (m == null || m['status'] != 'done') return null;
    final p = '${m['path']}';
    return File(p).existsSync() ? p : null;
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_key, items.map(jsonEncode).toList());
  }

  Future<String?> start(Map<String, dynamic> item, String url) async {
    await load();
    final id = '${item['id']}';
    if (url.trim().isEmpty) return tr('لا يوجد رابط تنزيل لهذا العمل');
    // MovieBox يرفق Referer وUser-Agent بصيغة Kodi: URL|Referer=...&User-Agent=...
    // نفصل الترويسات قبل إرسال الرابط إلى background_downloader؛ تمرير النص كاملاً
    // كان يجعل URI غير صالح ويفشل التنزيل حتى عندما يعمل الفيديو داخل المشغّل.
    var downloadUrl = url.trim();
    final requestHeaders = <String, String>{};
    final pipe = downloadUrl.indexOf('|');
    if (pipe >= 0) {
      final rawHeaders = downloadUrl.substring(pipe + 1);
      downloadUrl = downloadUrl.substring(0, pipe);
      for (final part in rawHeaders.split('&')) {
        final eq = part.indexOf('=');
        if (eq <= 0) continue;
        final key = Uri.decodeComponent(part.substring(0, eq)).trim();
        final value = Uri.decodeComponent(part.substring(eq + 1)).trim();
        if (key.isNotEmpty && value.isNotEmpty) requestHeaders[key] = value;
      }
    }
    final uri = Uri.tryParse(downloadUrl);
    if (uri == null || !uri.hasScheme || (uri.scheme != 'https' && uri.scheme != 'http')) return tr('رابط غير صالح');
    if (uri.path.toLowerCase().contains('.m3u8') || uri.path.toLowerCase().contains('.mpd')) {
      return tr('هذا المحتوى بصيغة بثّ (HLS) ولا يمكن تنزيله');
    }
    final current = status(id);
    if (current == 'done') return tr('العمل منزَّل مسبقاً');
    if (current == 'downloading' || current == 'queued') return tr('العمل قيد التنزيل بالفعل');

    var ext = '${item['container_extension'] ?? ''}'.toLowerCase().replaceAll('.', '');
    if (!_exts.contains(ext)) {
      final seg = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
      ext = seg.contains('.') ? seg.split('.').last.toLowerCase() : '';
    }
    if (!_exts.contains(ext)) ext = 'mp4';

    final safeName = '${_taskId(id)}.$ext';
    final meta = <String, dynamic>{for (final k in _fields) if (item[k] != null) k: item[k], 'id': id};
    final hints = <TransferHint>{TransferHint.largeFile};
    if (!Platform.isAndroid) {
      hints.add(TransferHint.userInitiated);
    } else {
      try {
        final android = await DeviceInfoPlugin().androidInfo;
        if (android.version.sdkInt >= 34) hints.add(TransferHint.userInitiated);
      } catch (_) {}
    }

    final task = DownloadTask(
      taskId: _taskId(id),
      url: downloadUrl,
      headers: requestHeaders,
      filename: safeName,
      baseDirectory: BaseDirectory.applicationDocuments,
      directory: 'downloads',
      displayName: '${item['name'] ?? item['title'] ?? 'HA TV'}',
      metaData: jsonEncode(meta),
      transferHints: hints,
      retries: 3,
      allowPause: true,
      updates: Updates.statusAndProgress,
      stallTimeout: const Duration(seconds: 60),
    );
    final path = await task.filePath();

    final old = get(id);
    if (old != null) items.remove(old);
    final entry = <String, dynamic>{
      ...meta,
      'status': 'queued',
      'path': path,
      'bytes': 0,
      'total': 0,
      'ts': DateTime.now().millisecondsSinceEpoch,
      'task_id': task.taskId,
    };
    items.insert(0, entry);
    await _save();
    notifyListeners();

    try {
      final transfer = await FileDownloader().transfers.getOrStart(task);
      _transfers[id] = transfer;
      _watchTransfer(id, transfer);
      _applyStatus(entry, transfer.status);
      final p = transfer.progress;
      if (p != null) progress[id] = p;
      await _save();
      notifyListeners();
      // لا ننتظر اكتمال الملف هنا؛ النظام يتولى المهمة حتى بعد خروج المستخدم.
      unawaited(transfer.result.then((result) async {
        final latest = get(id);
        if (latest == null) return;
        _applyStatus(latest, result.status);
        if (result.status == TaskStatus.complete) {
          final f = File(path);
          if (f.existsSync()) latest['bytes'] = f.lengthSync();
        }
        progress.remove(id);
        await _save();
        notifyListeners();
      }).catchError((Object e) {
        ErrorReporter.report('download', 'background transfer result: ${e.runtimeType}');
      }));
      return null;
    } catch (e) {
      entry['status'] = 'failed';
      entry['error'] = 'تعذّر بدء التنزيل في الخلفية';
      await _save();
      notifyListeners();
      ErrorReporter.report('download', 'تعذر بدء التنزيل: ${e.runtimeType}');
      return tr('تعذّر تجهيز التنزيل الآن، حاول لاحقًا');
    }
  }

  void _watchTransfer(String id, Transfer transfer) {
    final previous = _transferSubscriptions.remove(id);
    if (previous != null) unawaited(previous.cancel());
    _transferSubscriptions[id] = transfer.updates.listen((update) => _onUpdate(id, update), onError: (Object e) {
      ErrorReporter.report('download', 'transfer update error: ${e.runtimeType}');
    });
  }

  void _onUpdate(String id, TaskUpdate update) {
    final m = get(id);
    if (m == null) return;

    if (update is TaskProgressUpdate) {
      progress[id] = update.progress.clamp(0.0, 1.0).toDouble();
      final expected = update.expectedFileSize;
      if (expected > 0) {
        m['total'] = expected;
        m['bytes'] = (expected * progress[id]!).round();
      }
    } else if (update is TaskStatusUpdate) {
      _applyStatus(m, update.status);
      if (update.status == TaskStatus.complete) {
        final f = File('${m['path']}');
        if (f.existsSync()) m['bytes'] = f.lengthSync();
        progress[id] = 1;
      } else if (update.status == TaskStatus.failed || update.status == TaskStatus.canceled) {
        progress.remove(id);
      }
    }
    unawaited(_save());
    notifyListeners();
  }

  void _applyStatus(Map<String, dynamic> m, TaskStatus status) {
    switch (status) {
      case TaskStatus.complete:
        m['status'] = 'done';
        m['error'] = null;
        break;
      case TaskStatus.running:
      case TaskStatus.enqueued:
        m['status'] = status == TaskStatus.running ? 'downloading' : 'queued';
        break;
      case TaskStatus.paused:
        m['status'] = 'queued';
        break;
      case TaskStatus.failed:
        m['status'] = 'failed';
        m['error'] = 'انقطع الاتصال أو تعذّر تنزيل الملف؛ أعد المحاولة';
        break;
      case TaskStatus.canceled:
      case TaskStatus.notFound:
        m['status'] = 'failed';
        m['error'] = 'توقف التنزيل؛ أعد المحاولة';
        break;
      default:
        m['status'] = 'queued';
    }
  }

  Future<void> remove(dynamic id) async {
    final sid = '$id';
    final m = get(sid);
    final transfer = _transfers[sid] ?? FileDownloader().transfers.forId('${m?['task_id'] ?? _taskId(sid)}');
    if (transfer != null) {
      try { await transfer.cancel(); } catch (_) {}
    }
    if (m != null) {
      final path = '${m['path']}';
      try { final f = File(path); if (f.existsSync()) await f.delete(); } catch (_) {}
      items.remove(m);
      progress.remove(sid);
      _transfers.remove(sid);
      final subscription = _transferSubscriptions.remove(sid);
      if (subscription != null) await subscription.cancel();
      await _save();
      notifyListeners();
    }
  }

  int get totalBytes => items.where((m) => m['status'] == 'done').fold(0, (a, m) => a + ((m['bytes'] as num?)?.toInt() ?? 0));
}

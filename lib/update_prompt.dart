// update_prompt.dart — «تحديث متاح»: ينزّل التطبيق ملف APK بنفسه مع شريط تقدّم ثم يفتح التثبيت.
// الإعدادات من لوحة التحكم (/app-config): latest_version، update_url (رابط ملف APK مباشر https)، update_notes.
// التحديث الإجباري يبقى عبر min_version في main.dart. أندرويد نفسه يتحقق أن توقيع الملف = توقيع التطبيق المثبّت،
// فلا يُقبل ملف بتوقيع مختلف.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ha_service.dart';
import 'theme.dart';
import 'l10n.dart';

const _channel = MethodChannel('com.hatv/security');

/// [force] = ضغط المستخدم «التحقق من التحديث»: يتجاهل «لاحقاً» ويُخبره إن كان على آخر إصدار.
Future<void> maybePromptUpdate(BuildContext context, {bool force = false}) async {
  try {
    final cfg = await HaService.appConfig();
    final url = cfg.updateUrl.trim();
    final available = cfg.latestVersion.trim().isNotEmpty &&
        url.toLowerCase().startsWith('https://') &&
        HaService.isOlder(await HaService.appVersion(), cfg.latestVersion);
    if (!available) {
      if (force && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar( SnackBar(content: Text(tr('أنت على آخر إصدار'))));
      }
      return;
    }
    final p = await SharedPreferences.getInstance();
    if (!force) {
      // «لاحقاً»: لا نزعجه بنفس الإصدار قبل يومين
      final skip = p.getString('update_skip') ?? '';
      final skipAt = p.getInt('update_skip_at') ?? 0;
      if (skip == cfg.latestVersion && DateTime.now().millisecondsSinceEpoch - skipAt < 2 * 24 * 3600 * 1000) return;
    }
    if (!context.mounted) return;
    final later = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UpdateDialog(version: cfg.latestVersion, notes: cfg.updateNotes.trim(), url: url),
    );
    if (later == true && !force) {
      await p.setString('update_skip', cfg.latestVersion);
      await p.setInt('update_skip_at', DateTime.now().millisecondsSinceEpoch);
    }
  } catch (_) {}
}

enum _Phase { ask, downloading, install, error }

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.version, required this.notes, required this.url});

  final String version;
  final String notes;
  final String url;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  _Phase _phase = _Phase.ask;
  double _progress = 0;
  String _msg = '';
  String? _file;
  CancelToken? _cancel;

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  static Future<bool> _isApk(String path) async {
    // APK = ملف zip يبدأ بـ "PK"؛ غير ذلك يعني أن الرابط صفحة تنزيل لا ملفاً مباشراً
    final raf = await File(path).open();
    try {
      final b = await raf.read(4);
      return b.length == 4 && b[0] == 0x50 && b[1] == 0x4B;
    } finally {
      await raf.close();
    }
  }

  Future<void> _start() async {
    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
      _msg = '';
    });
    final token = _cancel = CancelToken();
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
      if (await dir.exists()) await dir.delete(recursive: true); // أي تحديث قديم
      await dir.create(recursive: true);
      final path = '${dir.path}/ha_tv_${widget.version}.apk';
      await Dio(BaseOptions(connectTimeout: const Duration(seconds: 20), receiveTimeout: const Duration(seconds: 40))).download(
        widget.url,
        path,
        cancelToken: token,
        onReceiveProgress: (r, t) {
          if (t > 0 && mounted) setState(() => _progress = r / t);
        },
      );
      if (!mounted) return;
      if (!await _isApk(path)) {
        await File(path).delete();
        await launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication); // صفحة تنزيل: نفتحها في المتصفح
        if (mounted) Navigator.of(context).pop(false);
        return;
      }
      _file = path;
      await _install();
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || !mounted) return;
      setState(() {
        _phase = _Phase.error;
        _msg = tr('تعذّر تنزيل التحديث. تحقّق من الاتصال ثم أعد المحاولة.');
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _phase = _Phase.error;
          _msg = tr('حدث خطأ أثناء التحديث. أعد المحاولة.');
        });
      }
    }
  }

  Future<void> _install() async {
    final f = _file;
    if (f == null) return;
    setState(() {
      _phase = _Phase.install;
      _msg = '';
    });
    String r;
    try {
      r = (await _channel.invokeMethod<String>('installApk', <String, dynamic>{'path': f})) ?? 'error';
    } catch (_) {
      r = 'error';
    }
    if (!mounted) return;
    setState(() {
      switch (r) {
        case 'ok':
          _msg = tr('اضغط «تثبيت» في النافذة التي ظهرت.');
          break;
        case 'needs_permission':
          _msg = tr('فعّل «السماح من هذا المصدر» للتطبيق، ثم ارجع واضغط «تثبيت».');
          break;
        case 'missing':
          _phase = _Phase.error;
          _msg = tr('ملف التحديث غير موجود. أعد التنزيل.');
          _file = null;
          break;
        default:
          _phase = _Phase.error;
          _msg = tr('تعذّر فتح المثبّت. أعد المحاولة.');
      }
    });
  }

  void _stop() {
    _cancel?.cancel();
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final downloading = _phase == _Phase.downloading;
    final percent = (_progress * 100).round();
    final String body;
    switch (_phase) {
      case _Phase.ask:
        body = widget.notes.isEmpty ? tr('نسخة جديدة من التطبيق جاهزة.') : widget.notes;
        break;
      default:
        body = widget.notes;
    }
    return PopScope(
      canPop: !downloading,
      child: AlertDialog(
        backgroundColor: kCardDark,
        title: Text(trp('تحديث متوفر\nV{v}', {'v': widget.version}), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, height: 1.4)),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (body.isNotEmpty) Text(body, style: const TextStyle(color: Colors.white70, height: 1.6)),
            if (downloading) ...[
              const SizedBox(height: 18),
              Text(trp('جارٍ التحديث {p}%', {'p': percent}), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: _progress > 0 ? _progress : null, minHeight: 8, color: kMagenta, backgroundColor: Colors.white12),
              ),
            ],
            if (_msg.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(_msg, style: TextStyle(color: _phase == _Phase.error ? const Color(0xFFFF8FA3) : Colors.white, height: 1.5, fontWeight: FontWeight.w600)),
            ],
          ]),
        ),
        actions: [
          if (_phase == _Phase.ask) ...[
            TextButton(onPressed: () => Navigator.of(context).pop(true), child:  Text(tr('لاحقاً'))),
            FilledButton(onPressed: _start, child:  Text(tr('تحديث الآن'))),
          ],
          if (downloading) TextButton(onPressed: _stop, child:  Text(tr('إلغاء'))),
          if (_phase == _Phase.install) ...[
            TextButton(onPressed: () => Navigator.of(context).pop(false), child:  Text(tr('إغلاق'))),
            FilledButton(onPressed: _install, child:  Text(tr('تثبيت'))),
          ],
          if (_phase == _Phase.error) ...[
            TextButton(onPressed: () => Navigator.of(context).pop(false), child:  Text(tr('إغلاق'))),
            FilledButton(onPressed: _file == null ? _start : _install, child:  Text(tr('إعادة المحاولة'))),
          ],
        ],
      ),
    );
  }
}

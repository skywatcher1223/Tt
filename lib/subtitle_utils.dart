// lib/subtitle_utils.dart — أدوات الترجمة: تحويل VTT / ASS / SSA إلى SRT، فك ترميز Windows-1256، واتجاه RTL.
// مشغّل video_player يفهم SRT فقط، لذلك تُحوَّل كل الصيغ إلى SRT قبل تمريرها له.
import 'dart:convert';

import 'package:http/http.dart' as http;

class SubUtils {
  SubUtils._();

  static final RegExp _arabic = RegExp(r'[؀-ۿݐ-ݿﭐ-﷿ﹰ-﻿]');
  static final RegExp _latin = RegExp(r'[A-Za-zÀ-ɏ]');
  static final RegExp _tags = RegExp(r'<[^>]+>|\{\\[^}]*\}');

  /// هل النص عربي غالباً؟ (للاتجاه من اليمين لليسار)
  static bool isRtl(String s) {
    final ar = _arabic.allMatches(s).length;
    if (ar == 0) return false;
    return ar >= _latin.allMatches(s).length;
  }

  // ───────── فك الترميز ─────────

  // Windows-1256 للبايتات 0xC1..0xFF (الحروف العربية والعلامات)؛ الباقي يُعامل كـ Latin-1.
  static const List<int> _cp1256Hi = <int>[
    0x0621, 0x0622, 0x0623, 0x0624, 0x0625, 0x0626, 0x0627, 0x0628, 0x0629, 0x062A, 0x062B, 0x062C, 0x062D, 0x062E, 0x062F, // C1..CF
    0x0630, 0x0631, 0x0632, 0x0633, 0x0634, 0x0635, 0x0636, 0x00D7, 0x0637, 0x0638, 0x0639, 0x063A, 0x0640, 0x0641, 0x0642, 0x0643, // D0..DF
    0x00E0, 0x0644, 0x00E2, 0x0645, 0x0646, 0x0647, 0x0648, 0x00E7, 0x00E8, 0x00E9, 0x00EA, 0x00EB, 0x0649, 0x064A, 0x00EE, 0x00EF, // E0..EF
    0x064B, 0x064C, 0x064D, 0x064E, 0x00F4, 0x064F, 0x0650, 0x00F7, 0x0651, 0x00F9, 0x0652, 0x00FB, 0x00FC, 0x200E, 0x200F, 0x06D2, // F0..FF
  ];

  /// UTF-8 أولاً؛ إن لم يكن صالحاً (ملفات عربية قديمة) نستخدم Windows-1256.
  static String decodeBytes(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      final b = StringBuffer();
      for (final x in bytes) {
        if (x >= 0xC1) {
          b.writeCharCode(_cp1256Hi[x - 0xC1]);
        } else {
          b.writeCharCode(x);
        }
      }
      return b.toString();
    }
  }

  /// يجلب ترجمة خارجية من رابط ويحوّلها إلى SRT. يرمي عند الفشل.
  static Future<String> fetch(String url, {Map<String, String>? headers}) async {
    final u = Uri.parse(url);
    if (u.scheme != 'https') throw const FormatException('https only');
    final r = await http
        .get(u, headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36', ...?headers})
        .timeout(const Duration(seconds: 12));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    if (r.bodyBytes.length > 3 * 1024 * 1024) throw const FormatException('too large');
    final srt = toSrt(decodeBytes(r.bodyBytes));
    if (srt.isEmpty) throw const FormatException('empty subtitle');
    return srt;
  }

  // ───────── التحويل إلى SRT ─────────

  /// يقبل SRT أو WebVTT أو ASS/SSA ويُرجع SRT نظيفاً (أو نصاً فارغاً إن لم يجد أي سطر).
  static String toSrt(String raw) {
    final s = raw.replaceFirst('﻿', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    if (s.isEmpty) return '';
    final lower = s.toLowerCase();
    if (lower.contains('[events]')) return _fromAss(s);
    if (s.startsWith('WEBVTT') || !s.contains(',') && s.contains('-->')) return _fromVtt(s);
    return _cleanSrt(s);
  }

  static String _cleanSrt(String s) {
    final lines = s.split('\n').map((l) => l.contains('-->') ? l : l.replaceAll(_tags, '')).toList();
    return lines.join('\n');
  }

  static String _ts(int ms) {
    if (ms < 0) ms = 0;
    String two(int n) => n.toString().padLeft(2, '0');
    final h = ms ~/ 3600000, m = (ms ~/ 60000) % 60, sec = (ms ~/ 1000) % 60, f = ms % 1000;
    return '${two(h)}:${two(m)}:${two(sec)},${f.toString().padLeft(3, '0')}';
  }

  static String _unescape(String t) => t
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&lrm;', '')
      .replaceAll('&rlm;', '')
      .replaceAll('&amp;', '&');

  static String _render(List<List<Object>> cues) {
    cues.sort((a, b) => (a[0] as int).compareTo(b[0] as int));
    final b = StringBuffer();
    var n = 1;
    for (final c in cues) {
      b
        ..writeln(n++)
        ..writeln('${_ts(c[0] as int)} --> ${_ts(c[1] as int)}')
        ..writeln(c[2])
        ..writeln();
    }
    return b.toString().trim();
  }

  // 00:01:02.345 أو 01:02.345
  static final RegExp _vttTime = RegExp(r'(?:(\d+):)?(\d{1,2}):(\d{2})[.,](\d{1,3})');

  static int? _vttMs(RegExpMatch? m) {
    if (m == null) return null;
    final h = int.tryParse(m.group(1) ?? '0') ?? 0;
    final mi = int.parse(m.group(2)!);
    final se = int.parse(m.group(3)!);
    final f = int.parse(m.group(4)!.padRight(3, '0'));
    return ((h * 60 + mi) * 60 + se) * 1000 + f;
  }

  static String _fromVtt(String s) {
    final cues = <List<Object>>[];
    for (final block in s.split(RegExp(r'\n{2,}'))) {
      final lines = block.split('\n');
      final k = lines.indexWhere((l) => l.contains('-->'));
      if (k < 0) continue;
      final parts = lines[k].split('-->');
      if (parts.length < 2) continue;
      final a = _vttMs(_vttTime.firstMatch(parts[0]));
      final b = _vttMs(_vttTime.firstMatch(parts[1]));
      if (a == null || b == null) continue;
      final text = _unescape(lines.skip(k + 1).join('\n').replaceAll(_tags, '')).trim();
      if (text.isNotEmpty) cues.add(<Object>[a, b, text]);
    }
    return _render(cues);
  }

  // H:MM:SS.cc
  static int? _assMs(String t) {
    final m = RegExp(r'^\s*(\d+):(\d{1,2}):(\d{1,2})[.:](\d{1,3})\s*$').firstMatch(t);
    if (m == null) return null;
    final cs = m.group(4)!;
    final f = cs.length >= 3 ? int.parse(cs.substring(0, 3)) : int.parse(cs.padRight(2, '0')) * 10;
    return ((int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!)) * 60 + int.parse(m.group(3)!)) * 1000 + f;
  }

  static String _fromAss(String s) {
    var iStart = 1, iEnd = 2, iText = 9, fields = 10;
    var inEvents = false;
    final cues = <List<Object>>[];
    for (final raw in s.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('[')) {
        inEvents = line.toLowerCase() == '[events]';
        continue;
      }
      if (!inEvents) continue;
      if (line.toLowerCase().startsWith('format:')) {
        final names = line.substring(7).split(',').map((e) => e.trim().toLowerCase()).toList();
        fields = names.length;
        final a = names.indexOf('start'), b = names.indexOf('end'), c = names.indexOf('text');
        if (a >= 0 && b >= 0 && c >= 0) {
          iStart = a;
          iEnd = b;
          iText = c;
        }
        continue;
      }
      if (!line.toLowerCase().startsWith('dialogue:')) continue;
      var body = line.substring(9).trimLeft();
      final f = <String>[];
      for (var i = 0; i < fields - 1; i++) {
        final k = body.indexOf(',');
        if (k < 0) break;
        f.add(body.substring(0, k));
        body = body.substring(k + 1);
      }
      f.add(body); // النص الأخير قد يحوي فواصل
      if (f.length <= iText || f.length <= iStart || f.length <= iEnd) continue;
      final a = _assMs(f[iStart]), b = _assMs(f[iEnd]);
      if (a == null || b == null) continue;
      final text = f[iText].replaceAll(RegExp(r'\{[^}]*\}'), '').replaceAll(RegExp(r'\\[Nn]'), '\n').replaceAll(r'\h', ' ').trim();
      if (text.isNotEmpty) cues.add(<Object>[a, b, text]);
    }
    return _render(cues);
  }
}

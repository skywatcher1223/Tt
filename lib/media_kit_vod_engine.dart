/// محرك VOD الجديد لـ HA TV.
///
/// يستخدم libmpv + libass عبر media_kit، ويدعم مسارات الصوت والترجمة
/// المدمجة، وترجمات ASS/SSA الخارجية دون تحويلها إلى SRT.
/// مشغّل القنوات المباشرة يبقى على video_player بصورة مستقلة.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class MediaKitVodEngine {
  MediaKitVodEngine({PlayerConfiguration? configuration})
      : player = Player(configuration: configuration ?? const PlayerConfiguration()) {
    video = VideoController(player);
  }

  final Player player;
  late final VideoController video;

  Stream<Duration> get position => player.stream.position;
  Stream<Duration> get duration => player.stream.duration;
  Stream<bool> get playing => player.stream.playing;
  Stream<bool> get buffering => player.stream.buffering;
  Stream<bool> get completed => player.stream.completed;
  Stream<Tracks> get tracks => player.stream.tracks;
  Stream<Track> get selectedTrack => player.stream.track;
  Stream<List<String>> get visibleSubtitle => player.stream.subtitle;
  Stream<String> get errors => player.stream.error;

  List<AudioTrack> get audioTracks => player.state.tracks.audio;
  List<SubtitleTrack> get subtitleTracks => player.state.tracks.subtitle;
  AudioTrack get selectedAudio => player.state.track.audio;
  SubtitleTrack get selectedSubtitle => player.state.track.subtitle;

  Future<void> open(
    String url, {
    Map<String, String> headers = const <String, String>{},
    bool play = true,
  }) async {
    final uri = Uri.parse(url);
    if (!uri.hasScheme) throw ArgumentError.value(url, 'url', 'Invalid media URL');
    await player.open(Media(url, httpHeaders: headers), play: play);
  }

  Future<void> play() => player.play();
  Future<void> pause() => player.pause();
  Future<void> toggle() => player.playOrPause();
  Future<void> seek(Duration value) => player.seek(value);
  Future<void> setRate(double value) => player.setRate(value);

  Future<void> selectAudio(AudioTrack track) => player.setAudioTrack(track);

  Future<void> selectSubtitle(SubtitleTrack track) =>
      player.setSubtitleTrack(track);

  Future<void> subtitlesOff() => player.setSubtitleTrack(SubtitleTrack.no());

  /// إضافة ترجمة خارجية من رابط مباشر. يحافظ libass على تنسيق ASS/SSA
  /// عندما يكون الملف بهذا التنسيق ويدعمه محرك التشغيل.
  Future<void> addSubtitleUri(
    String uri, {
    String? title,
    String? language,
  }) async {
    await player.setSubtitleTrack(
      SubtitleTrack.uri(uri, title: title, language: language),
    );
  }

  /// إضافة ترجمة من نص تم تنزيله مسبقاً؛ لا نحول ASS/SSA إلى SRT هنا.
  Future<void> addSubtitleData(
    String data, {
    String? title,
    String? language,
  }) async {
    await player.setSubtitleTrack(
      SubtitleTrack.data(data, title: title, language: language),
    );
  }

  /// عرض الفيديو الأصلي مع محرك عرض الترجمة المدمج في MPV/Libass.
  Widget buildVideo({
    BoxFit fit = BoxFit.contain,
    TextStyle subtitleStyle = const TextStyle(
      color: Color(0xFFFFFFFF),
      fontSize: 22,
      fontWeight: FontWeight.w500,
      backgroundColor: Color(0x88000000),
    ),
    EdgeInsets padding = const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
  }) {
    return Video(
      controller: video,
      fit: fit,
      subtitleViewConfiguration: SubtitleViewConfiguration(
        style: subtitleStyle,
        textAlign: TextAlign.center,
        padding: padding,
      ),
    );
  }

  Future<void> dispose() async {
    await player.dispose();
  }

}

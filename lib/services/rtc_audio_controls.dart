import 'package:flutter/foundation.dart';
import 'package:webrtc_interface/webrtc_interface.dart';

class ScreenShareQuality {
  const ScreenShareQuality({this.height = 1080, this.fps = 30});
  static const heights = [480, 720, 1080, 1440];
  static const frameRates = [15, 30, 60];
  final int height, fps;

  ScreenShareQuality get validated => ScreenShareQuality(
    height: heights.contains(height) ? height : 1080,
    fps: frameRates.contains(fps) ? fps : 30,
  );
  int get width => (height * 16 / 9).round() & ~1;
  int get bitrate =>
      switch (height) {
        480 => 1100000,
        720 => 2200000,
        1440 => 7500000,
        _ => 4200000,
      } *
      (fps == 60 ? 3 : 2) ~/
      2;
  double scaleFor(num sourceWidth, num sourceHeight) {
    final landscape = sourceWidth >= sourceHeight;
    final w = sourceWidth / (landscape ? width : height);
    final h = sourceHeight / (landscape ? height : width);
    return (w > h ? w : h).clamp(1, 100).toDouble();
  }
}

bool supportsScreenShareAudio({
  required bool web,
  required TargetPlatform platform,
}) =>
    web ||
    platform == TargetPlatform.linux ||
    platform == TargetPlatform.windows;

/// Track enablement is the hard mute boundary. Volume is only a gain control
/// and is not implemented by every native audio backend.
void setRtcAudioMuted(Iterable<MediaStreamTrack> tracks, bool muted) {
  for (final track in tracks) {
    if (track.kind == 'audio') track.enabled = !muted;
  }
}

Future<void> applyRtcRemoteAudio({
  required Iterable<MediaStreamTrack> tracks,
  required bool muted,
  required double volume,
  required Future<void> Function(double, MediaStreamTrack) setVolume,
}) async {
  final audio = tracks.where((track) => track.kind == 'audio').toList();
  final gain = muted ? 0.0 : volume.clamp(0.0, 1.0);
  setRtcAudioMuted(audio, muted || gain == 0);
  for (final track in audio) {
    try {
      await setVolume(gain, track);
    } catch (_) {
      // Unsupported per-track gain must never defeat mute/deafen. The track
      // gate above still silences output, including shared desktop audio.
    }
  }
}

/// Zero disables the gate. Missing media-source stats leave the mic usable.
class RtcMicrophoneGate {
  DateTime? _lastSpeech;

  bool allows(double? level, double threshold, DateTime now) {
    if (threshold <= 0 || level == null || !level.isFinite) {
      _lastSpeech = null;
      return true;
    }
    if (level >= threshold) _lastSpeech = now;
    final last = _lastSpeech;
    return last != null &&
        now.difference(last) < const Duration(milliseconds: 350);
  }
}

bool rtcParticipantSpeaking({
  required bool local,
  required bool muted,
  required double inputLevel,
  required bool activeSpeaker,
  bool measuredAudio = false,
}) => measuredAudio || (local ? !muted && inputLevel >= 0.04 : activeSpeaker);

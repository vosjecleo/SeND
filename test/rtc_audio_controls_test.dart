import 'package:deltiecord/services/rtc_audio_controls.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webrtc_interface/webrtc_interface.dart';

class _Track extends Fake implements MediaStreamTrack {
  _Track(this.kind);
  @override
  final String kind;
  @override
  bool enabled = true;
}

void main() {
  test(
    'stream quality bounds respect source orientation and never upscale',
    () {
      const quality = ScreenShareQuality(height: 720, fps: 60);
      expect(quality.width, 1280);
      expect(quality.scaleFor(1920, 1080), 1.5);
      expect(quality.scaleFor(1080, 1920), 1.5);
      expect(quality.scaleFor(640, 480), 1);
      expect(
        const ScreenShareQuality(height: 1, fps: 200).validated.height,
        1080,
      );
      expect(const ScreenShareQuality(height: 1, fps: 200).validated.fps, 30);
    },
  );
  test(
    'system audio is offered only on desktop capture backends and the web',
    () {
      for (final (platform, expected) in [
        (TargetPlatform.linux, true),
        (TargetPlatform.windows, true),
        (TargetPlatform.android, false),
        (TargetPlatform.iOS, false),
      ]) {
        expect(
          supportsScreenShareAudio(web: false, platform: platform),
          expected,
        );
      }
      expect(
        supportsScreenShareAudio(web: true, platform: TargetPlatform.linux),
        isTrue,
      );
    },
  );
  test('mic gate holds during pauses and works again on new speech', () {
    final gate = RtcMicrophoneGate();
    final start = DateTime.utc(2026);
    DateTime at(int ms) => start.add(Duration(milliseconds: ms));
    expect(gate.allows(.01, .04, at(0)), isFalse);
    expect(gate.allows(.08, .04, at(10)), isTrue);
    expect(gate.allows(.01, .04, at(200)), isTrue);
    expect(gate.allows(.01, .04, at(370)), isFalse);
    expect(gate.allows(.08, .04, at(450)), isTrue);
    expect(gate.allows(null, .04, at(500)), isTrue);
    expect(gate.allows(.01, 0, at(550)), isTrue);
  });
  test(
    'microphone mute disables audio but never video; unmute restores it',
    () {
      final mic = _Track('audio');
      final peerMicrophone = _Track('audio');
      final camera = _Track('video');
      setRtcAudioMuted([mic, peerMicrophone, camera], true);
      expect(mic.enabled, isFalse);
      expect(peerMicrophone.enabled, isFalse);
      expect(camera.enabled, isTrue);
      setRtcAudioMuted([mic, peerMicrophone, camera], false);
      expect(mic.enabled, isTrue);
      expect(peerMicrophone.enabled, isTrue);
    },
  );

  test(
    'deafen gates voice and shared audio even without native gain',
    () async {
      final voice = _Track('audio');
      final shared = _Track('audio');
      final video = _Track('video');
      final volumes = <double>[];
      Future<void> unavailable(double gain, MediaStreamTrack track) async {
        volumes.add(gain);
        throw UnsupportedError('per-track gain');
      }

      await applyRtcRemoteAudio(
        tracks: [voice, shared, video],
        muted: true,
        volume: .6,
        setVolume: unavailable,
      );
      expect(voice.enabled, isFalse);
      expect(shared.enabled, isFalse);
      expect(video.enabled, isTrue);
      expect(volumes, [0, 0]);
      await applyRtcRemoteAudio(
        tracks: [voice, shared],
        muted: false,
        volume: .6,
        setVolume: unavailable,
      );
      expect(voice.enabled, isTrue);
      expect(shared.enabled, isTrue);
      expect(volumes, [0, 0, .6, .6]);
    },
  );

  test('zero output volume silences tracks without gain support', () async {
    final track = _Track('audio');
    await applyRtcRemoteAudio(
      tracks: [track],
      muted: false,
      volume: 0,
      setVolume: (_, _) async => throw UnsupportedError('gain'),
    );
    expect(track.enabled, isFalse);
  });

  test('stale active speaker cannot light a muted or silent local avatar', () {
    for (final muted in [true, false]) {
      expect(
        rtcParticipantSpeaking(
          local: true,
          muted: muted,
          inputLevel: muted ? 1 : 0,
          activeSpeaker: true,
        ),
        isFalse,
      );
    }
    expect(
      rtcParticipantSpeaking(
        local: true,
        muted: false,
        inputLevel: .2,
        activeSpeaker: false,
      ),
      isTrue,
    );
    expect(
      rtcParticipantSpeaking(
        local: false,
        muted: true,
        inputLevel: 0,
        activeSpeaker: true,
      ),
      isTrue,
    );
  });
}

import 'activity_candidate.dart';

/// An unavailable probe is not evidence that playback has stopped.
class NativeMusicSample {
  const NativeMusicSample(this.candidate) : unavailable = false;
  const NativeMusicSample.unavailable() : unavailable = true, candidate = null;

  final bool unavailable;
  final ActivityCandidate? candidate;
}

class NativeMusicRetention {
  NativeMusicRetention({this.grace = const Duration(seconds: 15)});

  final Duration grace;
  ActivityCandidate? _last;
  DateTime? _confirmedAt;

  ActivityCandidate? apply(NativeMusicSample sample, {DateTime? now}) {
    final time = now ?? DateTime.now();
    if (!sample.unavailable) {
      _last = sample.candidate;
      _confirmedAt = _last == null ? null : time;
      return _last;
    }
    final confirmedAt = _confirmedAt;
    if (confirmedAt != null && time.difference(confirmedAt) < grace) {
      return _last;
    }
    clear();
    return null;
  }

  void clear() {
    _last = null;
    _confirmedAt = null;
  }
}

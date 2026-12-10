/// Frequency and return eligibility for the two full-screen formats.
class AdPolicy {
  static const maxAdAge = Duration(hours: 4);
  static const minBackground = Duration(seconds: 30);
  static const minInterval = Duration(minutes: 2);
  DateTime? _backgroundedAt;
  DateTime? _lastFullScreen;
  bool _presenting = false;

  void background(DateTime now) {
    if (!_presenting) _backgroundedAt ??= now;
  }

  bool consumeReturn(DateTime now) {
    final wentAway = _backgroundedAt;
    _backgroundedAt = null;
    return wentAway != null && now.difference(wentAway) >= minBackground;
  }

  bool reserve(DateTime now) {
    final last = _lastFullScreen;
    if (_presenting || (last != null && now.difference(last) < minInterval)) {
      return false;
    }
    _presenting = true;
    _backgroundedAt = null;
    return true;
  }

  void finish(DateTime now, {required bool shown}) {
    if (shown) _lastFullScreen = now;
    _presenting = false;
    _backgroundedAt = null;
  }

  void clearReturn() => _backgroundedAt = null;

  bool isFresh(DateTime loaded, DateTime now) =>
      !now.isBefore(loaded) && now.difference(loaded) < maxAdAge;
}

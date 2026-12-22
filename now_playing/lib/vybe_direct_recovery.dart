/// Recovery timers use genuine peer replies. Android may pause Dart while a
/// vehicle is asleep, but repeated wake notifications cannot keep a dead
/// socket alive indefinitely.
class LinkHeartbeat {
  int _lastReplyMs = 0;
  int _resumeGraceUntilMs = 0;
  bool _resumeGraceUsed = false;

  void received(int now) {
    _lastReplyMs = now;
    _resumeGraceUntilMs = 0;
    _resumeGraceUsed = false;
  }

  void allowResumeProbe(int now) {
    if (_resumeGraceUsed) return;
    _resumeGraceUsed = true;
    _resumeGraceUntilMs = now + 4000;
  }

  bool expired(int now, {required int timeoutMs}) =>
      now >= _resumeGraceUntilMs && now - _lastReplyMs >= timeoutMs;
}

/// Separate route failures from framework-query failures. Only a successful
/// phone hello clears transport failures; a valid group report does not.
class SavedPhoneRecovery {
  static const retryIntervalMs = 3000;
  static const discoverySeconds = 12;
  static const pairingTimeoutMs = 19000;
  static const resetCooldownMs = 25000;
  int _routeFailures = 0;
  int _snapshotFailures = 0;
  int _lastResetMs = -resetCooldownMs;

  bool routeFailed() => ++_routeFailures >= 2;
  bool snapshotFailed() => ++_snapshotFailures >= 2;
  void snapshotReceived() => _snapshotFailures = 0;
  void routeChanged() => _routeFailures = 0;
  void verified() {
    _routeFailures = 0;
    _snapshotFailures = 0;
  }
  bool mayReset(int now) {
    if (now - _lastResetMs < resetCooldownMs) return false;
    _lastResetMs = now;
    verified();
    return true;
  }
}

/// In-memory PIN brute-force rate limiter shared across profile picker,
/// account switcher, and owner override PIN dialogs.
///
/// Locks PIN entry for [lockoutDuration] after [maxFailedAttempts] consecutive
/// failed attempts for a target key (e.g., employee ID or `'owner_override'`).
class PinLockoutTracker {
  PinLockoutTracker._();
  static final PinLockoutTracker instance = PinLockoutTracker._();

  static const int maxFailedAttempts = 5;
  static const Duration lockoutDuration = Duration(seconds: 30);

  final Map<String, int> _failedCounts = {};
  final Map<String, DateTime> _lockedUntil = {};

  /// Remaining lockout duration for [key], or [Duration.zero] if not locked.
  Duration remainingLockout(String key) {
    final until = _lockedUntil[key];
    if (until == null) return Duration.zero;
    final diff = until.difference(DateTime.now());
    if (diff.isNegative || diff == Duration.zero) {
      _lockedUntil.remove(key);
      _failedCounts.remove(key);
      return Duration.zero;
    }
    return diff;
  }

  bool isLocked(String key) => remainingLockout(key) > Duration.zero;

  int failedAttempts(String key) => _failedCounts[key] ?? 0;

  int remainingAttempts(String key) {
    if (isLocked(key)) return 0;
    return (maxFailedAttempts - failedAttempts(key)).clamp(0, maxFailedAttempts);
  }

  /// Records a failed PIN attempt and returns the new lockout duration if locked.
  Duration recordFailure(String key) {
    final current = (_failedCounts[key] ?? 0) + 1;
    _failedCounts[key] = current;
    if (current >= maxFailedAttempts) {
      final until = DateTime.now().add(lockoutDuration);
      _lockedUntil[key] = until;
      return lockoutDuration;
    }
    return Duration.zero;
  }

  /// Clears failure history after a successful PIN verification.
  void recordSuccess(String key) {
    _failedCounts.remove(key);
    _lockedUntil.remove(key);
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:now_playing/vybe_direct_recovery.dart';

void main() {
  group('Connect heartbeat recovery', () {
    test('Direct socket expires after eight seconds without a reply', () {
      final heartbeat = LinkHeartbeat()..received(1000);
      expect(heartbeat.expired(8999, timeoutMs: 8000), isFalse);
      expect(heartbeat.expired(9000, timeoutMs: 8000), isTrue);
    });

    test('repeated wake gaps cannot extend the same grace period', () {
      final heartbeat = LinkHeartbeat()..received(1000);
      heartbeat.allowResumeProbe(25000);
      expect(heartbeat.expired(28999, timeoutMs: 8000), isFalse);
      heartbeat.allowResumeProbe(40000);
      expect(heartbeat.expired(40000, timeoutMs: 8000), isTrue);
      heartbeat.received(41000);
      heartbeat.allowResumeProbe(60000);
      expect(heartbeat.expired(63999, timeoutMs: 8000), isFalse);
      expect(heartbeat.expired(64000, timeoutMs: 8000), isTrue);
    });

    test('a live reply clears the previous timeout', () {
      final heartbeat = LinkHeartbeat()..received(1000);
      heartbeat.allowResumeProbe(20000);
      heartbeat.received(21000);
      expect(heartbeat.expired(28000, timeoutMs: 8000), isFalse);
      expect(heartbeat.expired(29000, timeoutMs: 8000), isTrue);
    });
  });

  group('Connect saved-phone recovery', () {
    test('two failed routes trigger repair; a snapshot alone does not clear them', () {
      final recovery = SavedPhoneRecovery();
      expect(recovery.routeFailed(), isFalse);
      recovery.snapshotReceived();
      expect(recovery.routeFailed(), isTrue);
      recovery.routeChanged();
      expect(recovery.routeFailed(), isFalse);
      recovery.verified();
      expect(recovery.routeFailed(), isFalse);
    });

    test('success clears query failures', () {
      final recovery = SavedPhoneRecovery();
      expect(recovery.snapshotFailed(), isFalse);
      recovery.snapshotReceived();
      expect(recovery.snapshotFailed(), isFalse);
      expect(recovery.snapshotFailed(), isTrue);
    });

    test('reset cooldown prevents repeated Wi-Fi Direct group teardown', () {
      final recovery = SavedPhoneRecovery();
      expect(recovery.mayReset(1000), isTrue);
      expect(recovery.mayReset(1001), isFalse);
      expect(recovery.mayReset(25999), isFalse);
      expect(recovery.mayReset(26000), isTrue);
      expect(recovery.routeFailed(), isFalse);
    });
  });
}

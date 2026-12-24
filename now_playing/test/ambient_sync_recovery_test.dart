import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:now_playing/ambient_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('saved lighting recovery runs even without playback or palette',
      (tester) async {
    final sync = AmbientSync.instance;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('vybe/ambient');
    final calls = <MethodCall>[];
    SharedPreferences.setMockInitialValues({
      'ambient.enabled': true,
      'ambient.source': 'waveform',
      'ambient.zones': jsonEncode([
        {'id': 0, 'address': '08:65:F0:20:A3:62',
          'name': 'IOTBT362', 'protocol': 'palette', 'enabled': true},
        {'id': 1, 'address': '00:11:22:33:44:55',
          'protocol': 'symphony', 'enabled': false},
      ]),
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return <String, dynamic>{
        'ready': false, 'reconnecting': true, 'scanning': false,
      };
    });
    List<MethodCall> ensureCalls() => calls
        .where((call) => call.method == 'ensureConnection').toList();
    try {
      await sync.load();
      await tester.pump();
      expect(ensureCalls().length, 1);
      expect((ensureCalls().first.arguments as Map)['zone'], 0);
      expect((ensureCalls().first.arguments as Map)['protocol'], 'palette');
      expect(calls.any((call) => call.method == 'color'), isFalse);

      sync.hold(clearPalette: true);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(ensureCalls().length, 2);
      expect(calls.any((call) => call.method == 'color'), isFalse);

      final zone = sync.zones.first;
      await sync.setZoneEnabled(zone, false);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(ensureCalls().length, 2);
      expect(calls.any((call) => call.method == 'removeZone'), isTrue);

      await sync.setZoneEnabled(zone, true);
      await tester.pump();
      expect(ensureCalls().length, 3);

      await sync.setEnabled(false);
      await tester.pump(const Duration(seconds: 20));
      await tester.pump();
      expect(ensureCalls().length, 3);
      expect(calls.any((call) => call.method == 'disconnectAll'), isTrue);
    } finally {
      await sync.setEnabled(false);
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
}

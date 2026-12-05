import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Low-frequency UI-isolate heartbeat, not a frame-rate dependent ticker.
/// The Android watchdog lives on an independent worker and persists hangs.
class FreezeDiagnostics {
  static const _channel = MethodChannel('vybe/stability');
  static const _exportChannel = MethodChannel('vybe/performance');
  static Timer? _timer;
  static bool _pending = false;
  static String _screen = 'Starting VYBE';
  static Map<String, Object?> Function()? snapshot;

  static void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _beat());
    _beat();
  }

  static void mark(String screen) {
    if (_screen == screen) return;
    _screen = screen;
    _beat();
  }

  static Future<void> _beat() async {
    if (_pending) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    _pending = true;
    try {
      final context = <String, Object?>{'screen': _screen, ...?snapshot?.call()};
      // No track titles, artists, paths, network addresses or credentials.
      await _channel.invokeMethod<void>('heartbeat', context.toString());
    } catch (_) {
      // Diagnostics must never interrupt playback or application startup.
    } finally {
      _pending = false;
    }
  }

  static Future<void> showReport(BuildContext context) async {
    String report;
    try {
      report = await _channel.invokeMethod<String>('readReport')
          .timeout(const Duration(seconds: 10)) ?? 'No report available.';
    } catch (error) {
      report = 'Could not retrieve stability report: ${error.runtimeType}';
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Crash & freeze report'),
        content: SizedBox(
          width: 680,
          child: SingleChildScrollView(
            child: SelectableText(report, style: const TextStyle(fontSize: 12)),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () async {
              try {
                final saved = await _exportChannel.invokeMethod<bool>('save',
                    {'report': report, 'kind': 'stability'});
                if (saved == true && dialogContext.mounted) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    const SnackBar(content: Text('Crash & freeze report saved')));
                }
              } catch (error) {
                if (dialogContext.mounted) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(content: Text('Export failed: $error')));
                }
              }
            },
            child: const Text('Save to file'),
          ),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: report));
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
            },
            child: const Text('Copy report'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

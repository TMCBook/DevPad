// Runs Python on this device with Pyodide (Python for the web), so no server runs anyone's code.
//
// - Web build: in a browser worker (web/devpad/runner-worker.js, the playground's worker).
// - iPad / Android: in a hidden web view (assets/runner/runner.html).
// - Anything else (e.g. Windows desktop): not available; the app runs code on the server instead.
import 'package:flutter/widgets.dart';

import 'device_runner_stub.dart'
    if (dart.library.js_interop) 'device_runner_web.dart'
    if (dart.library.io) 'device_runner_mobile.dart' as impl;

abstract class DeviceRunner {
  factory DeviceRunner() => impl.createDeviceRunner();

  static const runTimeout = Duration(seconds: 5);
  static const loadTimeout = Duration(seconds: 90);
  static const maxSteps = 1000;

  /// Null when it can run here; otherwise why not.
  String? get unavailableReason;

  /// Runs `code` in the page's `session` and returns the trace. `history` is the code of the blocks run before on the
  /// page since Restart: it is replayed quietly first if the session was lost (e.g. after a timeout).
  Future<Map<String, dynamic>> run(
      {required String code, required String label, required List<String> history, required String session});

  /// Forgets a page's variables.
  Future<void> reset(String session);

  /// Starts loading Python now so the first Run is quick.
  void warmUp();

  /// A widget that must be on screen for the runner to work (the hidden web view on iPad), or null.
  Widget? host();

  void dispose();
}

/// Why a run on the device didn't happen. [didNotLoad] means Python never started (no internet, say), so trying the
/// server makes sense.
class RunnerException implements Exception {
  final String message;
  final bool didNotLoad;
  final bool timedOut;
  RunnerException(this.message, {this.didNotLoad = false, this.timedOut = false});

  @override
  String toString() => message;
}

String timeoutMessage() =>
    'Stopped after ${DeviceRunner.runTimeout.inSeconds} seconds. Is there a loop that never ends?';

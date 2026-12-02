import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'device_runner.dart';

DeviceRunner createDeviceRunner() => WebWorkerRunner();

/// Runs Python in a browser worker (web/devpad/runner-worker.js). A run that never finishes is stopped by ending the
/// worker; the next run starts a new one and replays the page's history.
class WebWorkerRunner implements DeviceRunner {
  web.Worker? _worker;
  Future<void>? _ready;
  int _nextId = 1;
  final _pending = <int, Completer<Map<String, dynamic>>>{};

  @override
  String? get unavailableReason => null;

  @override
  void warmUp() => _start().catchError((_) {});

  Future<void> _start() {
    final existing = _ready;
    if (existing != null) return existing;
    final ready = Completer<void>();
    final worker = web.Worker('devpad/runner-worker.js'.toJS);
    worker.onmessage = (web.MessageEvent e) {
      final message = _toDart(e.data);
      final type = message['type'];
      if (type == 'ready') {
        if (!ready.isCompleted) ready.complete();
        return;
      }
      final id = message['id'];
      if (id == null) {
        // Python itself didn't load.
        if (!ready.isCompleted) ready.completeError(RunnerException('${message['message']}', didNotLoad: true));
        return;
      }
      final pending = _pending.remove(id);
      if (pending == null) return;
      if (type == 'result') {
        pending.complete(Map<String, dynamic>.from(message['trace'] as Map));
      } else {
        pending.completeError(RunnerException('${message['message']}'));
      }
    }.toJS;
    worker.onerror = (web.Event e) {
      if (!ready.isCompleted) ready.completeError(RunnerException('The Python runner failed to start.', didNotLoad: true));
    }.toJS;
    _worker = worker;
    _ready = ready.future.timeout(DeviceRunner.loadTimeout,
        onTimeout: () => throw RunnerException('Python took too long to load. Is the internet reachable?', didNotLoad: true));
    _ready!.catchError((_) => _stop());
    return _ready!;
  }

  void _stop() {
    _worker?.terminate();
    _worker = null;
    _ready = null;
    for (final p in _pending.values) {
      if (!p.isCompleted) p.completeError(RunnerException('The runner was stopped.'));
    }
    _pending.clear();
  }

  @override
  Future<Map<String, dynamic>> run(
      {required String code, required String label, required List<String> history, required String session}) async {
    await _start();
    final id = _nextId++;
    final answer = Completer<Map<String, dynamic>>();
    _pending[id] = answer;
    _worker!.postMessage({
      'type': 'run',
      'id': id,
      'session': session,
      'label': label,
      'code': code,
      'history': history,
      'maxSteps': DeviceRunner.maxSteps,
    }.jsify());
    try {
      return await answer.future.timeout(DeviceRunner.runTimeout);
    } on TimeoutException {
      _pending.remove(id);
      _stop(); // the only way to stop Python mid-run; every page's variables go with it
      throw RunnerException(timeoutMessage(), timedOut: true);
    }
  }

  @override
  Future<void> reset(String session) async {
    _worker?.postMessage({'type': 'reset', 'session': session}.jsify());
  }

  @override
  Widget? host() => null;

  @override
  void dispose() => _stop();

  /// JS objects come back as maps with Object keys; a JSON round trip gives plain Dart maps and lists.
  static Map<String, dynamic> _toDart(JSAny? data) =>
      jsonDecode(jsonEncode(data.dartify())) as Map<String, dynamic>;
}

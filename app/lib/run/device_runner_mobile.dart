import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'device_runner.dart';
import 'device_runner_stub.dart';

DeviceRunner createDeviceRunner() => Platform.isIOS || Platform.isAndroid
    ? WebViewRunner()
    : UnavailableRunner("Running on this device needs the iPad, Android or web app; this build runs code on the server.");

/// Runs Python in a hidden web view (assets/runner/runner.html). Python downloads from the jsDelivr CDN the first
/// time (about 10 MB, needs internet). A run that never finishes can't be interrupted inside the page, so the web view
/// is thrown away and a new one made; the next run replays the page's history to get its variables back.
class WebViewRunner implements DeviceRunner {
  final _controller = ValueNotifier<WebViewController?>(null);
  Completer<void>? _ready;
  int _nextId = 1;
  final _pending = <int, Completer<Map<String, dynamic>>>{};

  @override
  String? get unavailableReason => null;

  @override
  void warmUp() => _start().catchError((_) {});

  Future<void> _start() {
    final existing = _ready;
    if (existing != null) return existing.future;
    final ready = _ready = Completer<void>();
    () async {
      final html = await rootBundle.loadString('assets/runner/runner.html');
      final tracer = await rootBundle.loadString('assets/runner/tracer.py');
      var initialized = false;
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.addJavaScriptChannel('DevPadRunner', onMessageReceived: (m) => _onMessage(m.message, ready));
      await controller.setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) {
          if (initialized) return;
          initialized = true;
          controller.runJavaScript('devpadInit(${jsonEncode(tracer)})');
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && !ready.isCompleted) {
            ready.completeError(RunnerException("Python didn't load: ${error.description}", didNotLoad: true));
          }
        },
      ));
      _controller.value = controller;
      // The page's address is the CDN's, so Pyodide's files count as coming from the same place.
      await controller.loadHtmlString(html, baseUrl: 'https://cdn.jsdelivr.net/');
    }()
        .catchError((Object e) {
      if (!ready.isCompleted) ready.completeError(RunnerException("Python didn't load: $e", didNotLoad: true));
    });
    final timed = ready.future.timeout(DeviceRunner.loadTimeout,
        onTimeout: () => throw RunnerException('Python took too long to load. Is the internet reachable?', didNotLoad: true));
    timed.catchError((_) => _throwAway());
    return timed;
  }

  void _onMessage(String text, Completer<void> ready) {
    final message = jsonDecode(text) as Map<String, dynamic>;
    final id = message['id'];
    switch (message['type']) {
      case 'ready':
        if (!ready.isCompleted) ready.complete();
      case 'result':
        _pending.remove(id)?.complete(Map<String, dynamic>.from(message['trace'] as Map));
      case 'error':
        if (id == null) {
          if (!ready.isCompleted) ready.completeError(RunnerException('${message['message']}', didNotLoad: true));
        } else {
          _pending.remove(id)?.completeError(RunnerException('${message['message']}'));
        }
    }
  }

  void _throwAway() {
    _controller.value = null; // the web view leaves the screen and is released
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
    final controller = _controller.value;
    if (controller == null) throw RunnerException('The runner was stopped.');
    final id = _nextId++;
    final answer = Completer<Map<String, dynamic>>();
    _pending[id] = answer;
    final args = [id, session, label, code, history, DeviceRunner.maxSteps].map(jsonEncode).join(', ');
    await controller.runJavaScript('devpadRun($args)');
    try {
      return await answer.future.timeout(DeviceRunner.runTimeout);
    } on TimeoutException {
      _pending.remove(id);
      _throwAway();
      throw RunnerException(timeoutMessage(), timedOut: true);
    }
  }

  @override
  Future<void> reset(String session) async {
    await _controller.value?.runJavaScript('devpadReset(${jsonEncode(session)})');
  }

  /// Keeps the web view in the window, 1 point square and invisible: iOS may pause web views that aren't in one.
  @override
  Widget? host() => ValueListenableBuilder<WebViewController?>(
        valueListenable: _controller,
        builder: (context, controller, _) => controller == null
            ? const SizedBox.shrink()
            : SizedBox(width: 1, height: 1, child: Opacity(opacity: 0, child: WebViewWidget(controller: controller))),
      );

  @override
  void dispose() => _throwAway();
}

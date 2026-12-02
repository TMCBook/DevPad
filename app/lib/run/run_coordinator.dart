import 'package:flutter/foundation.dart';

import '../api/client.dart';
import '../api/models.dart';
import 'device_runner.dart';

/// Where code runs. On the device is the default: each person's code runs on their own device.
enum RunPlace {
  device('On this device'),
  server('On the server');

  final String title;
  const RunPlace(this.title);
}

/// What a block shows under itself after a run. The whole trace (every step) is kept for the visualizer.
class RunOutput {
  final Map<String, dynamic> trace;
  final RunPlace place;

  RunOutput(this.trace, this.place);

  String get stdout => trace['stdout'] as String? ?? '';
  bool get truncated => trace['truncated'] == true;
  Map<String, dynamic>? get error => trace['error'] as Map<String, dynamic>?;
  bool get timedOut => error?['type'] == 'Timeout';

  String? get errorText {
    final e = error;
    if (e == null) return null;
    final line = e['line'] == null ? '' : ' (line ${e['line']})';
    return '${e['type']}$line: ${e['message']}';
  }

  /// A run that never started. Still a valid trace, so the visualizer can show it.
  factory RunOutput.failed(String code, String label, String type, String message, RunPlace place) => RunOutput({
        'code': code,
        'block': '1',
        'blocks': {
          '1': {'label': label, 'code': code},
        },
        'steps': <Object>[],
        'stdout': '',
        'truncated': false,
        'error': {'type': type, 'message': message, 'line': null, 'block': '1'},
      }, place);
}

class _PageRuns {
  final String session = newId();
  final history = <(String code, String label)>[];
}

/// Runs blocks one at a time and remembers, per page, which blocks ran since Restart (so later blocks can use their
/// variables, like Jupyter) and each block's latest output. Outputs only live in memory.
class RunCoordinator extends ChangeNotifier {
  final DeviceRunner device = DeviceRunner();
  final ApiClient api;
  final _pages = <String, _PageRuns>{};
  final outputs = <String, RunOutput>{}; // by block id
  String? running; // the block running now
  String status = '';

  RunCoordinator(this.api);

  @override
  void dispose() {
    device.dispose();
    super.dispose();
  }

  Future<void> run({required String pageId, required String blockId, required String code, required String label,
      required RunPlace place}) async {
    if (running != null) return;
    running = blockId;
    status = place == RunPlace.device ? 'Running…' : 'Running on the server…';
    notifyListeners();

    final page = _pages.putIfAbsent(pageId, _PageRuns.new);
    final history = [for (final h in page.history) h.$1];
    RunOutput output;
    try {
      output = await _runAt(place, code, label, page, history);
    } on RunnerException catch (e) {
      if (e.didNotLoad && place == RunPlace.device) {
        // No internet the first time, or this build can't run code itself: try the server.
        status = 'Trying the server…';
        notifyListeners();
        try {
          output = await _runAt(RunPlace.server, code, label, page, history);
        } catch (serverError) {
          output = RunOutput.failed(code, label, "Couldn't run",
              '${e.message}\nThe server couldn\'t run it either: $serverError', place);
        }
      } else {
        output = RunOutput.failed(code, label, e.timedOut ? 'Timeout' : "Couldn't run", e.message, place);
      }
    } catch (e) {
      output = RunOutput.failed(code, label, "Couldn't run", '$e', place);
    }
    outputs[blockId] = output;
    running = null;
    status = '';
    notifyListeners();
  }

  Future<RunOutput> _runAt(RunPlace place, String code, String label, _PageRuns page, List<String> history) async {
    final raw = place == RunPlace.device
        ? await device.run(code: code, label: label, history: history, session: page.session)
        : await api.runCode(code, history: history);
    final output = RunOutput(_relabel(raw, page, label), place);
    if (!output.timedOut) page.history.add((code, label)); // a stopped run left nothing behind
    return output;
  }

  /// Forgets every variable on the page and the outputs under its blocks.
  Future<void> restart(String pageId, Iterable<String> blockIds) async {
    final page = _pages.remove(pageId);
    if (page != null) await device.reset(page.session);
    for (final id in blockIds) {
      outputs.remove(id);
    }
    notifyListeners();
  }

  void clearOutput(String blockId) {
    if (outputs.remove(blockId) != null) notifyListeners();
  }

  /// A rebuilt session (and the server) call earlier blocks "Earlier block 1", "Earlier block 2"... and the current
  /// one "This block". Put the real names back, so the visualizer says "Block 2".
  static Map<String, dynamic> _relabel(Map<String, dynamic> trace, _PageRuns page, String label) {
    final blocks = trace['blocks'];
    if (blocks is! Map) return trace;
    for (final info in blocks.values) {
      if (info is! Map) continue;
      final old = info['label'];
      if (old == 'This block') {
        info['label'] = label;
      } else if (old is String && old.startsWith('Earlier block ')) {
        final n = int.tryParse(old.substring('Earlier block '.length));
        if (n != null && n >= 1 && n <= page.history.length) info['label'] = page.history[n - 1].$2;
      }
    }
    return trace;
  }
}

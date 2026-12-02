// The app carries copies of shared web files (see tool/sync_assets.py). This fails when a copy is out of date:
// run `python app/tool/sync_assets.py` from the repo root to fix it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final copies = {
    '../backend/app/runner/tracer.py': ['web/devpad/tracer.py', 'assets/runner/tracer.py'],
    '../visualizer/runner-worker.js': ['web/devpad/runner-worker.js'],
    '../visualizer/index.html': ['web/devpad/visualizer.html', 'assets/visualizer/index.html'],
  };
  for (final MapEntry(key: source, value: targets) in copies.entries) {
    for (final target in targets) {
      test('$target matches $source', () {
        String read(String path) => File(path).readAsStringSync().replaceAll('\r\n', '\n');
        expect(read(target), read(source), reason: 'Run: python app/tool/sync_assets.py');
      });
    }
  }
}

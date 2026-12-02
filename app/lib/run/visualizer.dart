import 'package:flutter/material.dart';

import 'visualizer_stub.dart'
    if (dart.library.js_interop) 'visualizer_web.dart'
    if (dart.library.io) 'visualizer_mobile.dart' as impl;

/// Opens the Python Tutor-style viewer (visualizer/index.html in embed mode) for one run.
Future<void> showVisualizer(BuildContext context, String title, Map<String, dynamic> trace) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text('$title: step through')),
        body: impl.VisualizerView(trace: trace),
      ),
    ));

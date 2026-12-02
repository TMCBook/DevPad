import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

/// The viewer in an iframe on the same site (web/devpad/visualizer.html). The trace is sent with postMessage once
/// it has loaded; the page only accepts messages from its own site.
class VisualizerView extends StatefulWidget {
  final Map<String, dynamic> trace;
  const VisualizerView({super.key, required this.trace});

  @override
  State<VisualizerView> createState() => _VisualizerViewState();
}

class _VisualizerViewState extends State<VisualizerView> {
  static int _count = 0;
  late final String _viewType = 'devpad-visualizer-${_count++}';

  @override
  void initState() {
    super.initState();
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int viewId) {
      final frame = web.HTMLIFrameElement()
        ..src = 'devpad/visualizer.html?embed=1'
        ..style.border = 'none'
        ..style.width = '100%'
        ..style.height = '100%';
      frame.onload = (web.Event _) {
        frame.contentWindow?.postMessage({'devpadTrace': widget.trace}.jsify(), web.window.location.origin.toJS);
      }.toJS;
      return frame;
    });
  }

  @override
  Widget build(BuildContext context) => HtmlElementView(viewType: _viewType);
}

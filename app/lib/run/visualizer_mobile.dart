import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'visualizer_stub.dart' as stub;

/// The viewer (assets/visualizer/index.html) in a web view. Once it has loaded, the trace is handed to
/// `DevPadVisualizer.showTrace`, in embed mode (no editor).
class VisualizerView extends StatefulWidget {
  final Map<String, dynamic> trace;
  const VisualizerView({super.key, required this.trace});

  @override
  State<VisualizerView> createState() => _VisualizerViewState();
}

class _VisualizerViewState extends State<VisualizerView> {
  WebViewController? _controller;

  @override
  void initState() {
    super.initState();
    if (!Platform.isIOS && !Platform.isAndroid) return;
    final controller = WebViewController()..setJavaScriptMode(JavaScriptMode.unrestricted);
    controller.setNavigationDelegate(NavigationDelegate(onPageFinished: (_) {
      controller.runJavaScript("document.body.classList.add('embed');"
          'DevPadVisualizer.showTrace(${jsonEncode(widget.trace)});');
    }));
    controller.loadFlutterAsset('assets/visualizer/index.html');
    _controller = controller;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return stub.VisualizerView(trace: widget.trace);
    return WebViewWidget(controller: controller);
  }
}

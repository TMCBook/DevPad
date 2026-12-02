import 'package:flutter/material.dart';

class VisualizerView extends StatelessWidget {
  final Map<String, dynamic> trace;
  const VisualizerView({super.key, required this.trace});

  @override
  Widget build(BuildContext context) =>
      const Center(child: Text('The step-through view works in the web, iPad and Android apps.'));
}

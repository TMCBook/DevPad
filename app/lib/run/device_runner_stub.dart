import 'package:flutter/widgets.dart';

import 'device_runner.dart';

DeviceRunner createDeviceRunner() => UnavailableRunner("Running on this device isn't available here.");

/// Used where Python can't run on the device; every run goes to the server instead.
class UnavailableRunner implements DeviceRunner {
  @override
  final String unavailableReason;
  UnavailableRunner(this.unavailableReason);

  @override
  Future<Map<String, dynamic>> run(
          {required String code, required String label, required List<String> history, required String session}) =>
      Future.error(RunnerException(unavailableReason, didNotLoad: true));

  @override
  Future<void> reset(String session) async {}

  @override
  void warmUp() {}

  @override
  Widget? host() => null;

  @override
  void dispose() {}
}

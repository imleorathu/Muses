import 'dart:convert';
import 'dart:io';

import 'package:flutter_driver/flutter_driver.dart';
import 'package:integration_test/common.dart';

Future<void> main() async {
  final serial = Platform.environment['ANDROID_SERIAL'];
  Future<String> adb(List<String> arguments) async {
    final result = await Process.run('adb', [
      if (serial != null) ...['-s', serial],
      ...arguments,
    ]);
    if (result.exitCode != 0) throw StateError('${result.stderr}');
    return result.stdout as String;
  }

  const package = 'com.musesapp.muses';
  final driver = await FlutterDriver.connect();
  try {
    final pid = (await adb([
      'shell',
      'pidof',
      package,
    ])).trim().split(' ').first;
    Future<void> waitFor(String marker) async {
      final deadline = DateTime.now().add(const Duration(seconds: 40));
      while (!(await adb([
        'logcat',
        '-d',
        '-v',
        'brief',
        '--pid=$pid',
        '-s',
        'flutter',
      ])).contains(marker)) {
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('Timed out waiting for $marker');
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    try {
      await waitFor('GLOW_BACKGROUND_READY');
      await adb(['shell', 'input', 'keyevent', 'KEYCODE_HOME']);
      await waitFor('GLOW_RESUME_READY');
    } finally {
      await adb(['shell', 'am', 'start', '-n', '$package/.MainActivity']);
    }
    final response = Response.fromJson(
      await driver.requestData(null, timeout: const Duration(minutes: 2)),
    );
    final output = File(
      Platform.environment['MUSES_PERFORMANCE_REPORT'] ??
          '/tmp/muses-glow-lifecycle.json',
    );
    await output.parent.create(recursive: true);
    await output.writeAsString(
      const JsonEncoder.withIndent('  ').convert(response.data),
    );
    if (!response.allTestsPassed) {
      throw StateError(response.formattedFailureDetails);
    }
    stdout.writeln('Background artwork lifecycle passed: ${output.path}');
  } finally {
    await driver.close();
  }
}

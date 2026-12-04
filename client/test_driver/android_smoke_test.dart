import 'dart:convert';
import 'dart:io';

import 'package:flutter_driver/flutter_driver.dart';

const timeout = Duration(seconds: 20);
const failure = 'Команда не выполнена: нет подтверждения от устройства';

Future<String> compose(List<String> args, {String? mode}) async {
  final result = await Process.run(
    'docker',
    ['compose', ...args],
    workingDirectory: '..',
    environment: {if (mode != null) 'SIM_MODE': mode},
  );
  if (result.exitCode != 0) {
    throw StateError('compose $args: ${result.stderr}');
  }
  return result.stdout as String;
}

Future<dynamic> api(String path) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final request = await client.getUrl(Uri.parse('http://127.0.0.1:8000$path'));
    final response = await request.close().timeout(const Duration(seconds: 3));
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode} for $path');
    }
    return jsonDecode(await response.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}

Future<void> waitOnline() async {
  final timer = Stopwatch()..start();
  while (timer.elapsed < timeout) {
    final devices = await api('/devices') as List<dynamic>;
    if (devices.single['online'] == true && devices.single['state'] == false) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  throw StateError('Fresh relay never became online and off');
}

Future<void> scenario(FlutterDriver driver, String mode) async {
  // A fresh API also gives each case its own immutable command log.
  await compose(['up', '-d', '--wait', '--force-recreate', 'api', 'simulator'],
      mode: mode);
  await waitOnline();
  Future<void> visible(String text) =>
      driver.waitFor(find.text(text), timeout: timeout);
  await visible('Онлайн');
  await visible('Выключено');
  await driver.tap(find.text('Включить'), timeout: timeout);
  final succeeds = mode == 'normal' || mode == 'slow';
  if (mode != 'normal') {
    await visible('Ждём подтверждения от устройства');
    await visible('Выключено');
  }
  if (succeeds) {
    await visible('Включено');
  } else {
    await visible(failure);
    await visible(mode == 'late' ? 'Включено' : 'Выключено');
  }
  final log = await compose(['logs', '--no-color', 'api']);
  final submissions =
      RegExp(r'device=light-1 command=([a-f0-9]+) status=pending').allMatches(log);
  final commandId = submissions.single.group(1)!;
  final command = await api('/commands/$commandId');
  final device = (await api('/devices') as List<dynamic>).single;
  if (command['status'] != (succeeds ? 'succeeded' : 'timed_out') ||
      device['state'] != (succeeds || mode == 'late') ||
      device['pending_command_id'] != null) {
    throw StateError('$mode: command=$command, device=$device');
  }
  stdout.writeln('Passed Android UI and server checks for $mode');
}

Future<void> main() async {
  final driver = await FlutterDriver.connect();
  try {
    for (final mode in ['normal', 'slow', 'silent', 'wrong_id', 'late']) {
      await scenario(driver, mode);
    }
    await compose(['stop', 'simulator']);
    await driver.waitFor(find.text('Офлайн'),
        timeout: const Duration(seconds: 45));
    final device = (await api('/devices') as List<dynamic>).single;
    if (device['online'] != false) throw StateError('Device still online');
  } finally {
    await driver.close();
  }
}

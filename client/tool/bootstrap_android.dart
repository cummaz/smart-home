import 'dart:convert';
import 'dart:io';

// Generate the Android host with the locally installed Flutter SDK. Never
// regenerate or overwrite application sources in this checkout.
Future<void> main() async {
  final root = File.fromUri(Platform.script).parent.parent;
  final android = Directory.fromUri(root.uri.resolve('android/'));
  if (android.existsSync()) {
    await installLauncherIcon(root, android);
    stdout.writeln('Android host already exists. Launcher icon updated.');
    return;
  }
  final staging = await Directory.systemTemp.createTemp('t41_flutter_');
  final target = Directory.fromUri(staging.uri.resolve('smart_home_t41/'));
  try {
    final result = await Process.run(
        'flutter',
        [
          'create',
          '--platforms=android',
          '--org',
          'dev.t41',
          '--project-name',
          'smart_home_t41',
          '--no-pub',
          target.path,
        ],
        runInShell: Platform.isWindows);
    if (result.exitCode != 0) {
      stderr.write(result.stdout);
      stderr.write(result.stderr);
      exitCode = result.exitCode;
      return;
    }
    final generated = Directory.fromUri(target.uri.resolve('android/'));
    if (Platform.isWindows && root.path.codeUnits.any((unit) => unit > 127)) {
      final properties = File.fromUri(
        generated.uri.resolve('gradle.properties'),
      );
      await properties.writeAsString(
        '\nandroid.overridePathCheck=true\n',
        mode: FileMode.append,
      );
    }
    final debugManifest = File.fromUri(
      generated.uri.resolve('app/src/debug/AndroidManifest.xml'),
    );
    await debugManifest.writeAsString('''
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET"/>
    <application android:usesCleartextTraffic="true"/>
</manifest>
''', encoding: utf8);
    final manifest = File.fromUri(
      generated.uri.resolve('app/src/main/AndroidManifest.xml'),
    );
    final xml = await manifest.readAsString();
    await manifest.writeAsString(
      xml
          .replaceFirst(
            '<application',
            '<uses-permission android:name="android.permission.INTERNET"/>\n    <application',
          )
          .replaceFirst(
            'android:label="smart_home_t41"',
            'android:label="Умный дом"',
          ),
    );
    await installLauncherIcon(root, generated);
    final local = Directory.fromUri(root.uri.resolve('android.bootstrap/'));
    await local.create();
    try {
      await for (final entity in generated.list(recursive: true)) {
        final relative = entity.path
            .substring(generated.path.length)
            .replaceFirst(RegExp(r'^[/\\]+'), '');
        final path = '${local.path}${Platform.pathSeparator}$relative';
        if (entity is Directory) {
          await Directory(path).create(recursive: true);
        } else if (entity is File) {
          await entity.copy(path);
        }
      }
      await local.rename(android.path);
    } finally {
      if (await local.exists()) await local.delete(recursive: true);
    }
  } finally {
    await staging.delete(recursive: true);
  }
}

Future<void> installLauncherIcon(Directory root, Directory android) async {
  final resources =
      Directory.fromUri(root.uri.resolve('tool/android_resources/'));
  await for (final entity in resources.list(recursive: true)) {
    if (entity is! File) continue;
    final relative = entity.uri.path.substring(resources.uri.path.length);
    final target =
        File.fromUri(android.uri.resolve('app/src/main/res/$relative'));
    await target.parent.create(recursive: true);
    await entity.copy(target.path);
  }
}

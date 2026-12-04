// Keep the SDK Material API until the client migrates to material_ui.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_home_t41/api.dart';
import 'package:smart_home_t41/main.dart';
import 'package:smart_home_t41/preferences.dart';

class MemoryPreferences implements SharedPreferencesAsync {
  final values = <String, Object>{};

  @override
  Future<String?> getString(String key) async => values[key] as String?;

  @override
  Future<bool?> getBool(String key) async => values[key] as bool?;

  @override
  Future<void> setString(String key, String value) async => values[key] = value;

  @override
  Future<void> setBool(String key, bool value) async => values[key] = value;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeHome implements HomeApi {
  final added = <Device>[];
  bool state = false;
  bool online = true;
  bool connected = true;
  String status = 'pending';
  int sent = 0;
  @override
  Future<List<Device>> devices() async {
    if (!connected) throw StateError('Node unavailable');
    return [Device('light', 'Свет в комнате', online, state, null), ...added];
  }

  @override
  Future<void> registerDevice(String id, String name) async {
    if (added.any((device) => device.id == id)) {
      throw const ApiResponseException(409);
    }
    added.add(Device(id, name, false, false, null));
  }

  @override
  Future<Command> send(String device, bool state) async {
    sent++;
    return const Command('one', 'pending');
  }

  @override
  Future<Command> command(String id) async => Command(id, status);
}

void main() {
  testWidgets('changes theme and restores preferences on startup',
      (tester) async {
    final storage = MemoryPreferences();
    final preferences = HomePreferences(storage);
    await tester.pumpWidget(HomeApp(api: FakeHome(), preferences: preferences));
    await tester.pump();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark);
    await tester.tap(find.byTooltip('Тема и уведомления'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Тёмная'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Светлая').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Устройство офлайн'));
    await tester.pumpAndSettle();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.light);
    final reloaded = HomePreferences(storage);
    await reloaded.load();
    expect(reloaded.theme, ThemeMode.light);
    expect(reloaded.offline, true);
    expect(reloaded.failures, false);
    await tester.pumpWidget(const SizedBox.shrink());
    preferences.dispose();
    reloaded.dispose();
  });

  testWidgets('records each enabled event only once', (tester) async {
    final api = FakeHome();
    final preferences = HomePreferences(MemoryPreferences());
    await preferences.setNotifications(HomeEvent.offline, true);
    await preferences.setNotifications(HomeEvent.commandFailed, true);
    await tester.pumpWidget(HomeApp(api: api, preferences: preferences));
    await tester.pump();
    await tester.tap(find.text('Включить'));
    await tester.pump();
    api.status = 'timed_out';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(preferences.recent.single, contains('Команда не выполнена'));
    api.online = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(preferences.recent, hasLength(2));
    expect(preferences.recent.first, 'Устройство офлайн: Свет в комнате');
    await tester.pumpWidget(const SizedBox.shrink());
    preferences.dispose();
  });

  testWidgets('registers a relay and shows it as offline', (tester) async {
    final api = FakeHome();
    await tester.pumpWidget(HomeApp(api: api));
    await tester.pump();
    Future<void> fill() async {
      await tester.tap(find.byTooltip('Добавить устройство'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), 'hall-light');
      await tester.enterText(
          find.byType(TextFormField).at(1), 'Свет в прихожей');
      await tester.tap(find.text('Добавить'));
      await tester.pumpAndSettle();
    }

    await fill();
    expect(api.added.single.id, 'hall-light');
    expect(find.text('Свет в прихожей'), findsOneWidget);
    expect(find.text('Офлайн'), findsOneWidget);
    await fill();
    expect(find.text('Устройство с таким ID уже добавлено'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('lost node replaces stale controls and retry restores devices',
      (tester) async {
    final api = FakeHome();
    await tester.pumpWidget(HomeApp(api: api));
    await tester.pump();
    expect(find.text('Узел на связи'), findsOneWidget);
    api.connected = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Нет связи с узлом'), findsOneWidget);
    expect(find.text('Включить'), findsNothing);
    api.connected = true;
    await tester.tap(find.text('Повторить'));
    await tester.pump();
    expect(find.text('Узел на связи'), findsOneWidget);
    expect(api.sent, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('node settings validate and return the LAN address',
      (tester) async {
    Uri? selected;
    await tester.pumpWidget(HomeApp(
      api: FakeHome(),
      configure: (context) async {
        selected = await showDialog<Uri>(
          context: context,
          builder: (_) =>
              AddressDialog(address: Uri.parse('http://10.0.2.2:8000')),
        );
      },
    ));
    await tester.tap(find.byTooltip('Адрес домашнего узла'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '192.168.1.42');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('Введите полный адрес HTTP или HTTPS'), findsOneWidget);
    await tester.enterText(
        find.byType(TextFormField), 'http://192.168.1.42:8000');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(selected, Uri.parse('http://192.168.1.42:8000'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final status in ['succeeded', 'timed_out']) {
    testWidgets('confirmed state and command outcome: $status', (tester) async {
      final api = FakeHome();
      await tester.pumpWidget(HomeApp(api: api));
      await tester.pump();
      await tester.tap(find.text('Включить'));
      await tester.pump();
      expect(find.text('Выключено'), findsOneWidget);
      expect(find.text('Ждём подтверждения от устройства'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(api.sent, 1);
      api.status = status;
      api.state = status == 'succeeded';
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text(api.state ? 'Включено' : 'Выключено'), findsOneWidget);
      if (!api.state) {
        expect(
          find.text('Команда не выполнена: нет подтверждения от устройства'),
          findsOneWidget,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('offline relay cannot be switched', (tester) async {
    await tester.pumpWidget(HomeApp(api: FakeHome()..online = false));
    await tester.pump();
    expect(find.text('Офлайн'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

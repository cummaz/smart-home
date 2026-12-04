import 'dart:async';

// Keep the SDK Material API until the client migrates to material_ui.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'api.dart';

void main() {
  const address = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );
  runApp(HomeApp(api: HttpHomeApi(Uri.parse(address))));
}

class HomeApp extends StatelessWidget {
  const HomeApp({super.key, required this.api});
  final HomeApi api;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Умный дом',
    theme: ThemeData(colorSchemeSeed: const Color(0xff146558)),
    home: DevicesScreen(api: api),
  );
}

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.api});
  final HomeApi api;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  List<Device>? devices;
  final commands = <String, String>{};
  final messages = <String, String>{};
  final sending = <String>{};
  bool unavailable = false;
  bool refreshing = false;
  int revision = 0;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    refresh();
    timer = Timer.periodic(const Duration(milliseconds: 750), (_) => refresh());
  }

  Future<void> refresh() async {
    if (refreshing || sending.isNotEmpty) return;
    refreshing = true;
    final version = revision;
    try {
      final terminal = <String, String>{};
      for (final entry in Map.of(commands).entries) {
        try {
          final result = await widget.api.command(entry.value);
          if (result.status != 'pending') terminal[entry.key] = result.status;
        } on ApiResponseException catch (error) {
          if (error.status != 404) rethrow;
          terminal[entry.key] = 'unknown';
        }
      }
      final snapshot = await widget.api.devices();
      if (!mounted || version != revision) return;
      setState(() {
        devices = snapshot;
        unavailable = false;
        for (final entry in terminal.entries) {
          commands.remove(entry.key);
          messages[entry.key] = switch (entry.value) {
            'succeeded' => '',
            'timed_out' =>
              'Команда не выполнена: нет подтверждения от устройства',
            'unknown' => 'У узла больше нет сведений об этой команде',
            _ => 'Устройство не выполнило команду',
          };
        }
        for (final device in snapshot) {
          if (device.pendingId != null) commands[device.id] = device.pendingId!;
        }
      });
    } catch (_) {
      if (mounted && version == revision) setState(() => unavailable = true);
    } finally {
      refreshing = false;
    }
  }

  Future<void> toggle(Device device) async {
    if (sending.contains(device.id) || commands.containsKey(device.id)) return;
    revision++;
    setState(() {
      sending.add(device.id);
      messages.remove(device.id);
    });
    try {
      final command = await widget.api.send(device.id, !device.state);
      if (mounted) setState(() => commands[device.id] = command.id);
    } on ApiResponseException catch (error) {
      if (mounted)
        setState(() {
          messages[device.id] = error.status == 409
              ? 'Узел отклонил команду. Проверьте доступность устройства.'
              : 'Узел отклонил команду (HTTP ${error.status})';
        });
    } catch (_) {
      if (mounted) {
        setState(() {
          unavailable = true;
          messages[device.id] = 'Не удалось получить ответ на отправку команды';
        });
      }
    } finally {
      sending.remove(device.id);
      if (mounted) await refresh();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = devices;
    Widget content;
    if (unavailable) {
      content = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Нет связи с узлом'),
            TextButton(onPressed: refresh, child: const Text('Повторить')),
          ],
        ),
      );
    } else if (snapshot == null) {
      content = const Center(child: CircularProgressIndicator());
    } else if (snapshot.isEmpty) {
      content = const Center(child: Text('Нет подключённых устройств'));
    } else {
      content = ListView(
        padding: const EdgeInsets.all(16),
        children: [for (final device in snapshot) card(device)],
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Умный дом')),
      body: content,
    );
  }

  Widget card(Device device) {
    final waiting =
        sending.contains(device.id) || commands.containsKey(device.id);
    final message = waiting
        ? 'Ждём подтверждения от устройства'
        : messages[device.id] ?? '';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(device.name, style: Theme.of(context).textTheme.titleLarge),
            Text(device.online ? 'Онлайн' : 'Офлайн'),
            const SizedBox(height: 12),
            Text(device.state ? 'Включено' : 'Выключено'),
            if (message.isNotEmpty)
              Semantics(liveRegion: true, child: Text(message)),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: device.online && !waiting
                  ? () => toggle(device)
                  : null,
              child: Text(device.state ? 'Выключить' : 'Включить'),
            ),
          ],
        ),
      ),
    );
  }
}

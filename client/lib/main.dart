import 'dart:async';

// Keep the SDK Material API until the client migrates to material_ui.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const address = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );
  final preferences = SharedPreferencesAsync();
  final saved = await preferences.getString('api_base_url');
  final homePreferences = HomePreferences(preferences);
  await homePreferences.load();
  runApp(ConfiguredHome(
    initialAddress: parseApiAddress(saved ?? '') ?? Uri.parse(address),
    preferences: preferences,
    homePreferences: homePreferences,
  ));
}

Uri? parseApiAddress(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !const ['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  return uri;
}

class ConfiguredHome extends StatefulWidget {
  const ConfiguredHome({
    super.key,
    required this.initialAddress,
    required this.preferences,
    required this.homePreferences,
  });

  final Uri initialAddress;
  final SharedPreferencesAsync preferences;
  final HomePreferences homePreferences;

  @override
  State<ConfiguredHome> createState() => _ConfiguredHomeState();
}

class _ConfiguredHomeState extends State<ConfiguredHome> {
  late HttpHomeApi api = HttpHomeApi(widget.initialAddress);

  @override
  void dispose() {
    api.close();
    widget.homePreferences.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HomeApp(
        api: api,
        preferences: widget.homePreferences,
        configure: (context) async {
          final next = await showDialog<Uri>(
            context: context,
            builder: (_) => AddressDialog(address: api.baseUrl),
          );
          if (!mounted || next == null || next == api.baseUrl) return;
          try {
            await widget.preferences.setString('api_base_url', next.toString());
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Не удалось сохранить адрес')),
              );
            }
            return;
          }
          if (!mounted) return;
          final previous = api;
          setState(() => api = HttpHomeApi(next));
          previous.close();
        },
      );
}

class AddressDialog extends StatefulWidget {
  const AddressDialog({super.key, required this.address});

  final Uri address;

  @override
  State<AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<AddressDialog> {
  final form = GlobalKey<FormState>();
  late final input = TextEditingController(text: widget.address.toString());

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Адрес домашнего узла'),
        content: Form(
          key: form,
          child: TextFormField(
            controller: input,
            keyboardType: TextInputType.url,
            decoration:
                const InputDecoration(hintText: 'http://192.168.1.42:8000'),
            validator: (value) => parseApiAddress(value ?? '') == null
                ? 'Введите полный адрес HTTP или HTTPS'
                : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, parseApiAddress(input.text));
              }
            },
            child: const Text('Сохранить'),
          ),
        ],
      );
}

class AddDeviceDialog extends StatefulWidget {
  const AddDeviceDialog({super.key, required this.api});

  final HomeApi api;

  @override
  State<AddDeviceDialog> createState() => _AddDeviceDialogState();
}

class _AddDeviceDialogState extends State<AddDeviceDialog> {
  final form = GlobalKey<FormState>();
  final deviceId = TextEditingController();
  final name = TextEditingController();
  bool saving = false;
  String? error;

  @override
  void dispose() {
    deviceId.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.api.registerDevice(deviceId.text.trim(), name.text.trim());
      if (mounted) Navigator.pop(context, true);
    } on ApiResponseException catch (failure) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = failure.status == 409
            ? 'Устройство с таким ID уже добавлено'
            : 'Узел отклонил регистрацию (HTTP ${failure.status})';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = 'Не удалось связаться с узлом. Проверьте соединение.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !saving,
        child: AlertDialog(
          scrollable: true,
          title: const Text('Добавить устройство'),
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Укажите ID из настроек MQTT-реле.'),
                const SizedBox(height: 12),
                TextFormField(
                  controller: deviceId,
                  enabled: !saving,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'ID устройства',
                    hintText: 'hall-light',
                  ),
                  validator: (value) => RegExp(r'^[a-z0-9][a-z0-9_-]{0,31}$')
                          .hasMatch(value?.trim() ?? '')
                      ? null
                      : 'До 32 символов: a–z, 0–9, дефис или подчёркивание',
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: name,
                  enabled: !saving,
                  decoration: const InputDecoration(labelText: 'Название'),
                  validator: (value) {
                    final text = value?.trim() ?? '';
                    return text.isEmpty || text.runes.length > 60
                        ? 'Введите название длиной до 60 символов'
                        : null;
                  },
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: saving ? null : save,
              child: Text(saving ? 'Добавляем…' : 'Добавить'),
            ),
          ],
        ),
      );
}

class HomeApp extends StatelessWidget {
  const HomeApp(
      {super.key, required this.api, this.configure, this.preferences});
  final HomeApi api;
  final void Function(BuildContext)? configure;
  final HomePreferences? preferences;

  ThemeData theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final colors = dark
        ? const ColorScheme.dark(
            primary: Color(0xff8ab7ff),
            surface: Color(0xff1a2330),
            onSurfaceVariant: Color(0xffb3becd),
            outlineVariant: Color(0xff344050),
            error: Color(0xffff9a9e),
          )
        : ColorScheme.fromSeed(seedColor: const Color(0xff2768ca));
    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor:
          dark ? const Color(0xff111822) : const Color(0xfff1f5fb),
      appBarTheme: AppBarTheme(
        backgroundColor: dark ? const Color(0xff18212c) : colors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xff2768ca),
          foregroundColor: Colors.white,
          disabledBackgroundColor:
              dark ? const Color(0xff273140) : colors.surfaceContainerHighest,
          disabledForegroundColor: colors.onSurfaceVariant,
          minimumSize: const Size(104, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = preferences;
    Widget app() => MaterialApp(
          title: 'Умный дом',
          debugShowCheckedModeBanner: false,
          theme: theme(Brightness.light),
          darkTheme: theme(Brightness.dark),
          themeMode: settings?.theme ?? ThemeMode.dark,
          home: DevicesScreen(
            key: ObjectKey(api),
            api: api,
            configure: configure,
            preferences: settings,
          ),
        );
    return settings == null
        ? app()
        : ListenableBuilder(listenable: settings, builder: (_, __) => app());
  }
}

class DevicesScreen extends StatefulWidget {
  const DevicesScreen(
      {super.key, required this.api, this.configure, this.preferences});
  final HomeApi api;
  final void Function(BuildContext)? configure;
  final HomePreferences? preferences;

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
      final previouslyOnline = {
        for (final device in devices ?? <Device>[])
          if (device.online) device.id
      };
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
      for (final device in snapshot) {
        if (!device.online && previouslyOnline.contains(device.id)) {
          notify(HomeEvent.offline, 'Устройство офлайн: ${device.name}');
        }
        final status = terminal[device.id];
        if (status == 'failed' || status == 'timed_out') {
          notify(HomeEvent.commandFailed,
              '${device.name}: ${messages[device.id]}');
        }
      }
    } catch (_) {
      if (mounted && version == revision) setState(() => unavailable = true);
    } finally {
      refreshing = false;
    }
  }

  void notify(HomeEvent event, String message) {
    if (widget.preferences?.record(event, message) ?? false) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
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
    final connected = snapshot != null && !unavailable;
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 76,
        title: Row(children: [
          const DecoratedBox(
            decoration: BoxDecoration(
                color: Color(0xff2768ca),
                borderRadius: BorderRadius.all(Radius.circular(9))),
            child: Padding(
                padding: EdgeInsets.all(9),
                child: Icon(Icons.home_rounded, color: Colors.white)),
          ),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const Text('Мой дом',
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(fontWeight: FontWeight.w700, fontSize: 20)),
                Text('Владелец',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: colors.onSurfaceVariant, fontSize: 13)),
              ])),
        ]),
        actions: [
          if (connected)
            IconButton(
              tooltip: 'Добавить устройство',
              onPressed: () async {
                final added = await showDialog<bool>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => AddDeviceDialog(api: widget.api),
                );
                if (mounted && added == true) await refresh();
              },
              icon: const Icon(Icons.add_rounded),
            ),
          if (widget.configure != null)
            IconButton(
              tooltip: 'Адрес домашнего узла',
              onPressed: () => widget.configure!(context),
              icon: const Icon(Icons.settings_outlined),
            ),
          if (widget.preferences case final preferences?)
            IconButton(
              tooltip: 'Тема и уведомления',
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => PreferencesDialog(preferences: preferences),
              ),
              icon: const Icon(Icons.tune),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                    child: Row(children: [
                      Icon(Icons.circle,
                          size: 10,
                          color: connected
                              ? (dark
                                  ? const Color(0xff55d68a)
                                  : const Color(0xff14783d))
                              : unavailable
                                  ? colors.error
                                  : Colors.grey),
                      const SizedBox(width: 9),
                      Expanded(
                          child: Text(connected
                              ? 'Узел на связи'
                              : unavailable
                                  ? 'Узел недоступен'
                                  : 'Подключение к узлу')),
                    ]),
                  ),
                  Expanded(
                      child: unavailable
                          ? Center(
                              child: SingleChildScrollView(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      CircleAvatar(
                                          radius: 32,
                                          backgroundColor:
                                              colors.errorContainer,
                                          child: Icon(
                                              Icons.priority_high_rounded,
                                              color: colors.onErrorContainer,
                                              size: 40)),
                                      const SizedBox(height: 18),
                                      Text('Нет связи с узлом',
                                          textAlign: TextAlign.center,
                                          style: Theme.of(context)
                                              .textTheme
                                              .headlineSmall),
                                      const SizedBox(height: 8),
                                      Text(
                                          'Команды не отправляются.\nСостояние устройств сейчас неизвестно.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              color: colors.onSurfaceVariant)),
                                      const SizedBox(height: 22),
                                      FilledButton(
                                          onPressed: refresh,
                                          child: const Text('Повторить')),
                                    ],
                                  )))
                          : snapshot == null
                              ? const Center(child: CircularProgressIndicator())
                              : ListView(
                                  padding:
                                      const EdgeInsets.fromLTRB(20, 8, 20, 24),
                                  children: [
                                    Text('Устройства',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge),
                                    const SizedBox(height: 12),
                                    if (snapshot.isEmpty)
                                      const Text('Нет подключённых устройств'),
                                    for (final device in snapshot) card(device),
                                  ],
                                )),
                ]),
          ),
        ),
      ),
    );
  }

  Widget card(Device device) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final waiting =
        sending.contains(device.id) || commands.containsKey(device.id);
    final message = messages[device.id];
    final online = device.online;
    final action = FilledButton(
      onPressed: online && !waiting ? () => toggle(device) : null,
      child: Text(device.state ? 'Выключить' : 'Включить'),
    );
    final details =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            Text('Состояние', style: TextStyle(color: colors.onSurfaceVariant)),
            Text(device.state ? 'Включено' : 'Выключено',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ]),
      const SizedBox(height: 6),
      Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            Text('Доступность',
                style: TextStyle(color: colors.onSurfaceVariant)),
            DecoratedBox(
              decoration: BoxDecoration(
                  color: online
                      ? (dark
                          ? const Color(0xff183c2c)
                          : const Color(0xffd5f0df))
                      : colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(7)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(online ? 'Онлайн' : 'Офлайн',
                    style: TextStyle(
                        color: online
                            ? (dark
                                ? const Color(0xff85e5aa)
                                : const Color(0xff125d32))
                            : colors.onSurfaceVariant,
                        fontSize: 13)),
              ),
            ),
          ]),
    ]);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(device.name,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, constraints) {
              if (constraints.maxWidth < 300 ||
                  MediaQuery.textScalerOf(context).scale(14) > 18) {
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [details, const SizedBox(height: 12), action]);
              }
              return Row(children: [
                Expanded(child: details),
                const SizedBox(width: 12),
                action
              ]);
            }),
            if (waiting || (message != null && message.isNotEmpty) || !online)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: _DeviceNotice(
                  text: waiting
                      ? 'Ждём подтверждения от устройства'
                      : (message != null && message.isNotEmpty)
                          ? message
                          : 'Управление недоступно: устройство офлайн',
                  error: !waiting && message != null && message.isNotEmpty,
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class _DeviceNotice extends StatelessWidget {
  const _DeviceNotice({required this.text, required this.error});
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final ink = error
        ? colors.onErrorContainer
        : (dark ? const Color(0xffffd27a) : const Color(0xff624400));
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
            color: error
                ? colors.errorContainer
                : (dark ? const Color(0xff372e1e) : const Color(0xffffe8b6)),
            borderRadius: BorderRadius.circular(7)),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(error ? Icons.error_outline : Icons.info_outline,
                size: 18, color: ink),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: TextStyle(color: ink))),
          ]),
        ),
      ),
    );
  }
}

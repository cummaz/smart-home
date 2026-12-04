// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum HomeEvent { offline, commandFailed }

class HomePreferences extends ChangeNotifier {
  HomePreferences(this.storage);

  final SharedPreferencesAsync storage;
  ThemeMode theme = ThemeMode.dark;
  bool offline = false;
  bool failures = false;
  final _recent = <String>[];
  List<String> get recent => List.unmodifiable(_recent);

  Future<void> load() async {
    final mode = await storage.getString('appearance');
    theme = ThemeMode.values.asNameMap()[mode] ?? ThemeMode.dark;
    offline = await storage.getBool('notify_offline') ?? false;
    failures = await storage.getBool('notify_failures') ?? false;
  }

  Future<void> setTheme(ThemeMode value) async {
    await storage.setString('appearance', value.name);
    theme = value;
    notifyListeners();
  }

  Future<void> setNotifications(HomeEvent event, bool value) async {
    switch (event) {
      case HomeEvent.offline:
        await storage.setBool('notify_offline', value);
        offline = value;
      case HomeEvent.commandFailed:
        await storage.setBool('notify_failures', value);
        failures = value;
    }
    notifyListeners();
  }

  bool record(HomeEvent event, String message) {
    if (!(event == HomeEvent.offline ? offline : failures)) return false;
    _recent.insert(0, message);
    if (_recent.length > 12) _recent.removeLast();
    notifyListeners();
    return true;
  }
}

class PreferencesDialog extends StatelessWidget {
  const PreferencesDialog({super.key, required this.preferences});

  final HomePreferences preferences;

  Future<void> save(BuildContext context, Future<void> operation) async {
    try {
      await operation;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось сохранить настройку')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: preferences,
        builder: (context, _) => AlertDialog(
          title: const Text('Тема и уведомления'),
          scrollable: true,
          content: SizedBox(
            width: 360,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<ThemeMode>(
                  initialValue: preferences.theme,
                  decoration: const InputDecoration(labelText: 'Тема'),
                  items: const [
                    DropdownMenuItem(
                        value: ThemeMode.light, child: Text('Светлая')),
                    DropdownMenuItem(
                        value: ThemeMode.dark, child: Text('Тёмная')),
                    DropdownMenuItem(
                        value: ThemeMode.system, child: Text('Как в системе')),
                  ],
                  onChanged: (mode) {
                    if (mode != null) save(context, preferences.setTheme(mode));
                  },
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Устройство офлайн'),
                  value: preferences.offline,
                  onChanged: (value) => save(context,
                      preferences.setNotifications(HomeEvent.offline, value)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Команда не выполнена'),
                  value: preferences.failures,
                  onChanged: (value) => save(
                      context,
                      preferences.setNotifications(
                          HomeEvent.commandFailed, value)),
                ),
                const Divider(),
                Text('Недавние уведомления',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                if (preferences.recent.isEmpty)
                  const Text('Пока нет уведомлений'),
                for (final item in preferences.recent)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(item),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Готово'),
            ),
          ],
        ),
      );
}

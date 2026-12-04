// Keep the SDK Material API until the client migrates to material_ui.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_home_t41/api.dart';
import 'package:smart_home_t41/main.dart';

class FakeHome implements HomeApi {
  bool state = false;
  bool online = true;
  String status = 'pending';
  int sent = 0;
  @override
  Future<List<Device>> devices() async => [
        Device('light', 'Свет в комнате', online, state, null),
      ];
  @override
  Future<Command> send(String device, bool state) async {
    sent++;
    return const Command('one', 'pending');
  }

  @override
  Future<Command> command(String id) async => Command(id, status);
}

void main() {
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

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class Device {
  const Device(this.id, this.name, this.online, this.state, this.pendingId);
  final String id;
  final String name;
  final bool online;
  final bool state;
  final String? pendingId;

  factory Device.fromJson(Map<String, dynamic> json) => Device(
        json['id'] as String,
        json['name'] as String,
        json['online'] as bool,
        json['state'] as bool,
        json['pending_command_id'] as String?,
      );
}

class Command {
  const Command(this.id, this.status);
  final String id;
  final String status;
  factory Command.fromJson(Map<String, dynamic> json) =>
      Command(json['id'] as String, json['status'] as String);
}

abstract interface class HomeApi {
  Future<List<Device>> devices();
  Future<void> registerDevice(String id, String name);
  Future<Command> send(String device, bool state);
  Future<Command> command(String id);
}

class ApiResponseException implements Exception {
  const ApiResponseException(this.status);
  final int status;
}

class HttpHomeApi implements HomeApi {
  HttpHomeApi(this.baseUrl);
  final Uri baseUrl;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5);

  Future<dynamic> _request(
    String method,
    List<String> path, [
    Map<String, dynamic>? body,
  ]) async {
    final url = baseUrl.replace(
      pathSegments: [
        ...baseUrl.pathSegments.where((segment) => segment.isNotEmpty),
        ...path,
      ],
    );
    final request = await _client.openUrl(method, url);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        request.abort();
        throw TimeoutException('Узел не отвечает');
      },
    );
    final text = await utf8.decoder
        .bind(response)
        .timeout(const Duration(seconds: 5))
        .join();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiResponseException(response.statusCode);
    }
    return jsonDecode(text);
  }

  @override
  Future<List<Device>> devices() async =>
      (await _request('GET', ['devices']) as List<dynamic>)
          .map((value) => Device.fromJson(value as Map<String, dynamic>))
          .toList();

  @override
  Future<void> registerDevice(String id, String name) async {
    await _request('POST', ['devices'], {'id': id, 'name': name});
  }

  @override
  Future<Command> send(String device, bool state) async => Command.fromJson(
        await _request(
            'POST', ['devices', device, 'commands'], {'state': state}),
      );

  @override
  Future<Command> command(String id) async =>
      Command.fromJson(await _request('GET', ['commands', id]));

  void close() => _client.close(force: true);
}

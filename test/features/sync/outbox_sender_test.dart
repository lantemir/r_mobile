import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:r_mobile/src/core/network/api_client.dart';
import 'package:r_mobile/src/core/storage/token_storage.dart';
import 'package:r_mobile/src/features/sync/data/outbox_sender_impl.dart';
import 'package:r_mobile/src/features/sync/domain/outbox_sender.dart';

import 'fakes.dart';

// Подменяем сеть под Dio: настоящий клиент, выдуманный ответ сервера
class _Server implements HttpClientAdapter {
  final int? status; // null — нет сети
  final String body;
  final String contentType;
  RequestOptions? request;

  _Server(this.status, this.body, this.contentType);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    if (status == null) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    }
    return ResponseBody.fromString(
      body,
      status!,
      headers: {
        Headers.contentTypeHeader: [contentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  late _Server server;

  Future<SendResult> send(
    int? status, {
    Object? json,
    String? html,
    bool visit = false,
  }) {
    server = _Server(
      status,
      html ?? jsonEncode(json),
      html == null ? 'application/json' : 'text/html',
    );
    final client = ApiClient(TokenStorage(const FlutterSecureStorage()));
    client.dio.httpClientAdapter = server;
    return OutboxSenderImpl(client).send(visit ? visitDoc('a') : doc('a'));
  }

  test('визит и заказ уходят каждый на свой адрес', () async {
    expect(await send(200, json: {'id': 'a'}), isA<SendAccepted>());
    expect(server.request!.path, 'route/orders/');
    expect(server.request!.data, {'id': 'a'});

    await send(200, json: {'id': 'a'}, visit: true);
    expect(server.request!.path, 'route/visits/');
  });

  test('повтор уже принятого документа — это успех', () async {
    final result = await send(
      400,
      json: {
        'id': ['Заказ с таким id уже существует.'],
      },
    );
    expect(result, isA<SendAccepted>());
  });

  test('конфликт номера заказа — отказ: на сервере заказа нет', () async {
    final result = await send(
      400,
      json: {
        'id': ['Объект с такими данными уже существует.'],
        'attempted_id': 'a',
        'attempted_number': '15',
      },
    );
    expect(result, isA<SendRejected>());
  });

  test('отказ — с понятной причиной, в том числе вложенной', () async {
    final result = await send(
      400,
      json: {
        'non_field_errors': ['Недостаточно остатков.'],
        'contents': [
          const <String, dynamic>{},
          {
            'quantity': ['Введите число.'],
          },
        ],
      },
    );
    expect(
      (result as SendRejected).reason,
      'Недостаточно остатков.\nquantity: Введите число.',
    );
  });

  test('страница Wi-Fi вместо сервера — не успех и не отказ', () async {
    expect(await send(200, html: '<html>'), isA<SendPostponed>());
    expect(await send(403, html: '<html>'), isA<SendPostponed>());
  });

  test('нет сети, 401, 429, 502 — позже; 500 — не держит остальных', () async {
    for (final status in [null, 401, 429, 502]) {
      final result = await send(status, json: {'detail': 'x'});
      expect((result as SendPostponed).stopAll, true, reason: '$status');
    }
    final result = await send(500, json: {'detail': 'x'});
    expect((result as SendPostponed).stopAll, false);
  });
}

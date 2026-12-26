import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:r_mobile/src/core/network/api_constants.dart';
import 'package:r_mobile/src/core/storage/local_cache.dart';
import 'package:r_mobile/src/features/auth/presentation/auth_providers.dart';
import 'package:r_mobile/src/features/tasks/presentation/task_providers.dart';

// Сервер, который отдаёт задачи того пользователя, чей токен пришёл
class _FakeServer implements HttpClientAdapter {
  Completer<void>? holdTasks; // если задан — ответ с задачами ждёт его

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final Object body;
    if (options.path == ApiConstants.login) {
      body = {'token': (options.data as Map)['username']};
    } else {
      final user = '${options.headers['Authorization']}'.split(' ').last;
      if (options.path == ApiConstants.tasks) {
        await holdTasks?.future;
        body = {
          'results': [
            {'id': 'task-$user', 'title': 'Задача $user', 'status': 'NEW'},
          ],
        };
      } else {
        body = {'id': 1, 'username': user};
      }
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late ProviderContainer container;
  late _FakeServer server;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('r_mobile_test');
    Hive.init(dir.path);
    FlutterSecureStorage.setMockInitialValues({});
    server = _FakeServer();
    container = ProviderContainer();
    container.read(apiClientProvider).dio.httpClientAdapter = server;
  });

  tearDown(() async {
    container.dispose();
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  AuthNotifier auth() => container.read(authProvider.notifier);
  Future<Iterable<String>> cachedTasks() async =>
      (await Hive.openBox<String>(LocalCache.tasksBox)).values;
  // Запись на диск — настоящая, поэтому ждём реальное время, а не только
  // очередь событий
  Future<void> settle() => Future.delayed(const Duration(milliseconds: 200));

  test('выход очищает кэш на диске', () async {
    await auth().login('first', '1');
    container.read(tasksProvider);
    await settle();
    expect((await cachedTasks()).single, contains('Задача first'));

    await auth().logout();
    expect(await cachedTasks(), isEmpty);
  });

  test('новый пользователь не видит задачи прежнего', () async {
    await auth().login('first', '1');
    container.read(tasksProvider);
    await settle();
    expect(container.read(tasksProvider).tasks.single.title, 'Задача first');

    await auth().logout();
    await auth().login('second', '1');
    expect(container.read(tasksProvider).tasks, isEmpty);
    await settle();
    expect(container.read(tasksProvider).tasks.single.title, 'Задача second');
  });

  test('ответ, пришедший после выхода, не попадает новому', () async {
    await auth().login('first', '1');
    server.holdTasks = Completer();
    container.read(tasksProvider); // запрос ушёл и ждёт
    await settle();

    await auth().logout();
    server.holdTasks!.complete(); // ответ прежнему пользователю
    server.holdTasks = null;
    await settle();

    await auth().login('second', '1');
    expect(await cachedTasks(), isEmpty);
    container.read(tasksProvider);
    await settle();
    expect(container.read(tasksProvider).tasks.single.title, 'Задача second');
  });
}

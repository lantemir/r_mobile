import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:r_mobile/src/core/network/api_client.dart';
import 'package:r_mobile/src/core/network/api_constants.dart';
import 'package:r_mobile/src/core/storage/local_cache.dart';
import 'package:r_mobile/src/core/storage/token_storage.dart';
import 'package:r_mobile/src/features/auth/data/auth_repository_impl.dart';
import 'package:r_mobile/src/features/auth/presentation/auth_providers.dart';

const _brandUrl = 'https://brand.example/api/v1/';
const _userJson = {'id': 1, 'username': '451', 'user_type': 'TRADE_AGENT'};

// Подменяет сеть: вместо реального запроса вызывает handler
class _FakeAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;

  _FakeAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

// Здесь проверяем только сессию — кэш на диске не нужен
class _NoCache extends LocalCache {
  const _NoCache();

  @override
  Future<void> clear() async {}
}

ResponseBody _json(Object data, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

Never _offline(RequestOptions options) => throw DioException(
  requestOptions: options,
  type: DioExceptionType.connectionError,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storage = FlutterSecureStorage();

  // «Запуск приложения»: новый ApiClient и новый AuthNotifier поверх того,
  // что лежит в storage
  (AuthNotifier, ApiClient) launch(
    Future<ResponseBody> Function(RequestOptions options) handler,
  ) {
    final client = ApiClient(const TokenStorage(storage));
    client.dio.httpClientAdapter = _FakeAdapter(handler);
    return (AuthNotifier(AuthRepositoryImpl(client, const _NoCache())), client);
  }

  void savedSession() => FlutterSecureStorage.setMockInitialValues({
    'auth_token': 'abc',
    'auth_base_url': _brandUrl,
    'auth_user': jsonEncode(_userJson),
  });

  test('без сети при запуске пользователь остаётся в приложении', () async {
    savedSession();
    final (auth, client) = launch((o) async => _offline(o));
    await pumpEventQueue();

    expect(auth.state.isLoggedIn, true);
    expect(auth.state.user?.username, '451');
    expect(client.dio.options.baseUrl, _brandUrl);
    expect(await storage.read(key: 'auth_token'), 'abc');
  });

  test('ошибка 500 при запуске не разлогинивает', () async {
    savedSession();
    final (auth, _) = launch((o) async => _json({}, 500));
    await pumpEventQueue();

    expect(auth.state.isLoggedIn, true);
  });

  test('при запуске запрос идёт на сохранённый сервер бренда', () async {
    savedSession();
    Uri? requested;
    final (auth, _) = launch((o) async {
      requested = o.uri;
      return _json({..._userJson, 'first_name': 'Новое'});
    });
    await pumpEventQueue();

    expect(requested.toString(), '${_brandUrl}accounts/users/me/');
    expect(auth.state.user?.firstName, 'Новое');
    expect(await storage.read(key: 'auth_user'), contains('Новое'));
  });

  test('401 при запуске — выход и очистка сессии', () async {
    savedSession();
    final (auth, client) = launch((o) async => _json({}, 401));
    await pumpEventQueue();

    expect(auth.state.isLoggedIn, false);
    expect(await storage.readAll(), isEmpty);
    expect(client.dio.options.baseUrl, ApiConstants.baseUrl);
  });

  test('запоздавший ответ после выхода не возвращает пользователя', () async {
    savedSession();
    final answer = Completer<ResponseBody>();
    final (auth, _) = launch((o) => answer.future);
    await pumpEventQueue();

    await auth.logout();
    answer.complete(_json(_userJson));
    await pumpEventQueue();

    expect(auth.state.isLoggedIn, false);
    expect(auth.state.user, null);
    expect(await storage.readAll(), isEmpty);
  });

  test('вход на сервер бренда переживает перезапуск', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final client = ApiClient(const TokenStorage(storage));
    client.dio.httpClientAdapter = _FakeAdapter(
      (o) async => _json({'token': 'new'}),
    );
    client.setBaseUrl(_brandUrl); // это делает resolveTenant
    await AuthRepositoryImpl(
      client,
      const _NoCache(),
    ).login(username: '451', password: '1');

    final (auth, restarted) = launch((o) async => _offline(o));
    await pumpEventQueue();

    expect(auth.state.isLoggedIn, true);
    expect(restarted.dio.options.baseUrl, _brandUrl);
  });

  test('логин без "@" идёт на сервер из сборки', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final (auth, client) = launch(
      (o) async => o.path == ApiConstants.login
          ? _json({'token': 'new'})
          : _json(_userJson),
    );
    client.setBaseUrl(_brandUrl); // остался от прошлого пользователя

    expect(await auth.login('451', '1'), true);
    expect(client.dio.options.baseUrl, ApiConstants.baseUrl);
    expect(await storage.read(key: 'auth_base_url'), null);
  });

  test('профиль не загрузился при входе — токен не остаётся', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final (auth, _) = launch(
      (o) async =>
          o.path == ApiConstants.login ? _json({'token': 'new'}) : _offline(o),
    );

    expect(await auth.login('451', '1'), false);
    expect(auth.state.isLoading, false);
    expect(auth.state.error, isNotNull);
    expect(await storage.read(key: 'auth_token'), null);
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/network/api_client.dart';
import '../../../core/storage/token_storage.dart';
import '../data/auth_repository_impl.dart';
import '../domain/auth_repository.dart';
import '../domain/user.dart';

// ─────────────────────────────────────────
// 1. Инфраструктурные провайдеры
// Создаём объекты один раз на всё приложение
// ─

final tokenStorageProvider = Provider<TokenStorage>((ref) {
  return TokenStorage(const FlutterSecureStorage());
});

final apiClientProvider = Provider<ApiClient>((ref) {
  // Получаем tokenStorage из провайдера выше
  return ApiClient(ref.read(tokenStorageProvider));
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepositoryImpl(ref.read(apiClientProvider));
});

// ─────────────────────────────────────────
// 2. Состояние авторизации
// Хранит все данные связанные с авторизацией
// ──

class AuthState {
  final bool isLoading; // идёт ли запрос логина прямо сейчас
  final bool isOtpLoading; // идёт ли запрос кода (OTP) прямо сейчас
  final String? error; // текст ошибки если есть
  final bool isLoggedIn; // залогинен ли пользователь
  final User? user; // данные пользователя

  const AuthState({
    this.isLoading = false,
    this.isOtpLoading = false,
    this.error,
    this.isLoggedIn = false,
    this.user,
  });

  // Создаём новое состояние на основе текущего
  // В Dart объекты неизменяемые — меняем через copyWith
  AuthState copyWith({
    bool? isLoading,
    bool? isOtpLoading,
    String? error,
    bool? isLoggedIn,
    User? user,
    bool clearError = false,
  }) {
    return AuthState(
      isLoading: isLoading ?? this.isLoading,
      isOtpLoading: isOtpLoading ?? this.isOtpLoading,
      error: clearError ? null : error ?? this.error,
      isLoggedIn: isLoggedIn ?? this.isLoggedIn,
      user: user ?? this.user,
    );
  }
}

// ─────────────────────────────────────────
// 3. AuthNotifier — управляет состоянием
// Аналог ViewModel или Controller
// ─────────────────────────────────────────

class AuthNotifier extends StateNotifier<AuthState> {
  final AuthRepository _repository;

  // Номер текущей сессии: растёт при каждом входе и выходе. По нему
  // запоздавший ответ users/me/ от прошлой сессии можно узнать и отбросить
  int _session = 0;

  AuthNotifier(this._repository) : super(const AuthState()) {
    // При создании сразу проверяем — есть ли токен
    // Это нужно чтобы не показывать логин если уже залогинен
    _checkAuth();
  }

  // Проверка при запуске приложения
  Future<void> _checkAuth() async {
    final session = _session;
    // true, если за время await пользователь успел войти или выйти сам
    bool isStale() => !mounted || session != _session;

    if (!await _repository.restoreSession()) return;
    final savedUser = await _repository.getSavedUser();
    if (isStale()) return;

    // Токен есть — пускаем сразу, с сохранённым профилем. Ждать сервер
    // нельзя: без сети агент смотрел бы на экран логина до таймаута
    state = state.copyWith(isLoggedIn: true, user: savedUser);

    try {
      // Уже в фоне проверяем токен и обновляем профиль
      final user = await _repository.getMe();
      if (isStale()) return;
      state = state.copyWith(user: user);
      await _repository.saveUser(user);
    } on SessionExpiredException {
      // Сервер отверг токен — вот теперь действительно выходим
      if (isStale()) return;
      await logout();
    } catch (_) {
      // Нет сети или сервер недоступен — остаёмся в приложении
    }
  }

  // Логин вида "451@raimbek.kz" — до похода в accounts/login/ нужно
  // сначала определить бэкенд этого бренда через rmt-api-ce и настроить
  // ApiClient на него. Возвращает "чистый" username без "@домен" для
  // отправки на сам бэкенд. Если "@" нет — мультитенантность не при делах,
  // логин уходит как есть (локальная сборка против одного бэкенда).
  Future<String> _resolveTenantIfNeeded(String username) async {
    final atIndex = username.indexOf('@');
    if (atIndex == -1) {
      _repository.useDefaultServer();
      return username;
    }

    final localPart = username.substring(0, atIndex);
    final rawDomain = username.substring(atIndex + 1);
    // "raimbek.kz" -> "raimbek"; "raimbek" без TLD остаётся как есть —
    // rmt-api-ce матчит по короткому имени, не по полному домену
    final tenantKey = rawDomain.split('.').first;

    await _repository.resolveTenant(tenantKey);
    return localPart;
  }

  // Запросить одноразовый код (OTP) — для торговых агентов
  // Код в ответе не приходит, его агенту сообщает супервайзер
  Future<bool> requestOtp(String username) async {
    state = state.copyWith(isOtpLoading: true, clearError: true);

    try {
      final resolvedUsername = await _resolveTenantIfNeeded(username);
      await _repository.requestOtp(username: resolvedUsername);
      state = state.copyWith(isOtpLoading: false);
      return true; // успех
    } catch (e) {
      state = state.copyWith(
        isOtpLoading: false,
        error: e.toString().replaceFirst('Exception: ', ''),
      );
      return false; // ошибка
    }
  }

  // Войти
  Future<bool> login(String username, String password) async {
    _session++;
    // Показываем лоадер, убираем старую ошибку
    state = state.copyWith(isLoading: true, clearError: true);

    try {
      final resolvedUsername = await _resolveTenantIfNeeded(username);
      await _repository.login(username: resolvedUsername, password: password);
      final user = await _repository.getMe();
      await _repository.saveUser(user);
      state = state.copyWith(isLoading: false, isLoggedIn: true, user: user);
      return true; //успех
    } on SessionExpiredException {
      await _repository.logout();
      state = state.copyWith(
        isLoading: false,
        error: 'Сервер не принял вход. Попробуйте ещё раз.',
      );
      return false;
    } catch (e) {
      // Токен мог уже сохраниться (вход прошёл, а профиль не загрузился) —
      // убираем его, иначе после перезапуска вход «случился» бы сам
      await _repository.logout();
      state = state.copyWith(
        isLoading: false,
        error: e.toString().replaceFirst('Exception: ', ''),
      );
      return false; //ошибка
    }
  }

  // Выйти
  Future<void> logout() async {
    _session++;
    await _repository.logout();
    state = const AuthState(); // сбрасываем всё состояние
  }
}

// Для провайдеров, которые хранят данные пользователя: ref.watch на этот
// провайдер пересоздаёт их при входе и выходе, то есть с пустым состоянием
final isLoggedInProvider = Provider<bool>(
  (ref) => ref.watch(authProvider.select((s) => s.isLoggedIn)),
);

// Финальный провайдер — его используют экраны
final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(ref.read(authRepositoryProvider));
});

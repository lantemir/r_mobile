import 'user.dart';

// Сервер не принял токен (401) — единственная причина разлогинить
// пользователя при запуске. Отсутствие сети такой причиной не является
class SessionExpiredException implements Exception {
  const SessionExpiredException();
}

// Абстрактный класс — только описание, без реализации
// Слой data/ будет реализовывать этот контракт

abstract class AuthRepository {
  // Резолвит бренд по короткому домену из логина (например "raimbek" из
  // "451@raimbek.kz") через общий на все бренды сервис rmt-api-ce и
  // переключает ApiClient на бэкенд этого бренда. Если мультитенантность
  // выключена (ApiConstants.tenantApiBaseUrl пуст) — ничего не делает.
  // Бросает исключение, если бренд не найден или отключён.
  Future<void> resolveTenant(String domain);

  // Вернуться на сервер из сборки (BASE_URL) — для логина без "@бренд",
  // если до этого в приложении входили на сервер другого бренда
  void useDefaultServer();

  // Запросить одноразовый код (OTP) для торгового агента
  // POST /api/v1/accounts/login/code/ — Django генерирует код и кладёт в кэш
  // на 5 минут; сам код агенту сообщает супервайзер (видит его в админке)
  Future<void> requestOtp({required String username});

  // Войти — отправляет username+password на Django
  // Возвращает токен при успехе
  Future<String> login({required String username, required String password});

  // Получить данные текущего пользователя
  // GET /api/v1/accounts/users/me/
  // Бросает SessionExpiredException, если токен больше не действует
  Future<User> getMe();

  // Сохранить профиль на устройстве и прочитать его без сети
  Future<void> saveUser(User user);
  Future<User?> getSavedUser();

  // Выйти из аккаунта — удалить токен, адрес сервера и профиль с устройства
  Future<void> logout();

  // Восстановить прошлый вход при запуске приложения: true — токен есть,
  // и ApiClient уже настроен на сервер, где этот токен получен
  Future<bool> restoreSession();
}

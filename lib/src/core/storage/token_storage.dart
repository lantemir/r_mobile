import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class TokenStorage {
  // Ключ под которым храним токен
  static const _tokenKey = 'auth_token';

  // Адрес бэкенда бренда, на котором получен токен. Без него после
  // перезапуска приложения запросы ушли бы на BASE_URL из сборки
  static const _baseUrlKey = 'auth_base_url';

  // Профиль пользователя (JSON) — чтобы открыть приложение без сети
  static const _userKey = 'auth_user';

  final FlutterSecureStorage _storage;

  // Принимаем storage снаружи — так удобнее тестировать
  const TokenStorage(this._storage);

  // Получить токен (null если не залогинен)
  Future<String?> getToken() => _storage.read(key: _tokenKey);

  // Сохранить токен после успешного логина
  Future<void> saveToken(String token) =>
      _storage.write(key: _tokenKey, value: token);

  Future<String?> getBaseUrl() => _storage.read(key: _baseUrlKey);

  // null — вход был на сервер из сборки, отдельный адрес хранить не нужно
  // (write с value: null удаляет ключ)
  Future<void> saveBaseUrl(String? url) =>
      _storage.write(key: _baseUrlKey, value: url);

  Future<String?> getUserJson() => _storage.read(key: _userKey);

  Future<void> saveUserJson(String json) =>
      _storage.write(key: _userKey, value: json);

  // Удалить всё, что относится к сессии, при выходе из аккаунта
  Future<void> clearSession() async {
    await _storage.delete(key: _tokenKey);
    await _storage.delete(key: _baseUrlKey);
    await _storage.delete(key: _userKey);
  }

  // Проверка — есть ли токен вообще
  Future<bool> hasToken() async {
    final token = await _storage.read(key: _tokenKey);
    return token != null && token.isNotEmpty;
  }
}


// import 'package:shared_preferences/shared_preferences.dart';

// class TokenStorage {
//   static const _tokenKey = 'auth_token';

//   Future<String?> getToken() async {
//     final prefs = await SharedPreferences.getInstance();
//     return prefs.getString(_tokenKey);
//   }

//   Future<void> saveToken(String token) async {
//     final prefs = await SharedPreferences.getInstance();
//     await prefs.setString(_tokenKey, token);
//   }

//   Future<void> deleteToken() async {
//     final prefs = await SharedPreferences.getInstance();
//     await prefs.remove(_tokenKey);
//   }

//   Future<bool> hasToken() async {
//     final prefs = await SharedPreferences.getInstance();
//     final token = prefs.getString(_tokenKey);
//     return token != null && token.isNotEmpty;
//   }
// }


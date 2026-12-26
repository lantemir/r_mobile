import 'package:hive_flutter/hive_flutter.dart';

// Копии серверных данных на диске — чтобы показывать их без сети.
// Имена боксов собраны здесь, чтобы при выходе очистить их все разом:
// новый кэш достаточно добавить в _all, и он тоже будет очищаться.
//
// ВАЖНО: сюда — только то, что можно заново скачать с сервера.
// Неотправленным документам здесь не место, иначе выход их сотрёт.
class LocalCache {
  static const tasksBox = 'tasks_cache';
  static const ordersBox = 'orders_cache';

  static const _all = [tasksBox, ordersBox];

  const LocalCache();

  Future<void> clear() async {
    for (final name in _all) {
      try {
        final box = await Hive.openBox<String>(name);
        await box.clear();
      } catch (_) {
        // Проблема с одним боксом не должна мешать очистить остальные
        // и выйти из аккаунта
      }
    }
  }
}

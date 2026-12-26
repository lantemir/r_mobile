import 'outbox_item.dart';

// Очередь отправки ("исходящие"): документ сначала сохраняется сюда
// и только потом уходит на сервер, поэтому не теряется без сети
abstract class OutboxRepository {
  // Положить документ в очередь. Когда Future завершился — документ уже
  // на диске и переживёт закрытие приложения
  Future<void> add(OutboxItem item);

  // Все документы текущего пользователя, от старых к новым
  Future<List<OutboxItem>> getAll();

  // Сервер принял документ — в очереди он больше не нужен
  Future<void> remove(String id);

  // Сервер отказал: документ остаётся на телефоне с причиной отказа
  Future<void> markRejected(String id, String reason);

  // Вернуть отклонённый документ в очередь — попробовать ещё раз
  Future<void> retry(String id);
}

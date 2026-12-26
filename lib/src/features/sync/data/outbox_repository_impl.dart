import 'dart:convert';

import 'package:hive_flutter/hive_flutter.dart';

import '../domain/outbox_item.dart';
import '../domain/outbox_repository.dart';
import 'outbox_item_model.dart';

class OutboxRepositoryImpl implements OutboxRepository {
  // ВАЖНО: этого бокса намеренно нет в LocalCache — выход из аккаунта
  // не должен стирать неотправленные документы
  static const boxName = 'outbox';

  // Чьи документы: сервер + логин. Очередь переживает выход, поэтому без
  // владельца чужой заказ ушёл бы на сервер от имени нового пользователя
  final String _owner;

  OutboxRepositoryImpl({required String baseUrl, required String username})
    : _owner = '$baseUrl|$username';

  // openBox для уже открытого бокса просто вернёт его же
  Future<Box<String>> _box() => Hive.openBox<String>(boxName);

  @override
  Future<void> add(OutboxItem item) async {
    final box = await _box();
    // Ключ — id документа: повторный add заменит запись, а не добавит вторую
    await box.put(
      item.id,
      jsonEncode({'owner': _owner, 'item': OutboxItemModel.toJson(item)}),
    );
    // flush — дождаться записи на диск, а не только в буфер системы
    await box.flush();
  }

  @override
  Future<List<OutboxItem>> getAll() async {
    final box = await _box();
    return box.values
        .map((value) => jsonDecode(value) as Map<String, dynamic>)
        .where((record) => record['owner'] == _owner)
        .map(
          (record) =>
              OutboxItemModel.fromJson(record['item'] as Map<String, dynamic>),
        )
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  @override
  Future<void> remove(String id) async {
    final box = await _box();
    await box.delete(id);
  }

  @override
  Future<void> markRejected(String id, String reason) =>
      _setRejection(id, reason);

  @override
  Future<void> retry(String id) => _setRejection(id, null);

  Future<void> _setRejection(String id, String? reason) async {
    final box = await _box();
    final value = box.get(id);
    if (value == null) return; // документ уже отправлен или удалён

    final record = jsonDecode(value) as Map<String, dynamic>;
    (record['item'] as Map<String, dynamic>)['rejection'] = reason;
    await box.put(id, jsonEncode(record));
  }
}

import 'package:r_mobile/src/features/sync/domain/outbox_item.dart';
import 'package:r_mobile/src/features/sync/domain/outbox_repository.dart';
import 'package:r_mobile/src/features/sync/domain/outbox_sender.dart';

OutboxItem doc(
  String id, {
  OutboxType type = OutboxType.order,
  String visit = 'v1',
  int minute = 0,
  bool isOpen = false,
  String? rejection,
}) => OutboxItem(
  id: id,
  type: type,
  visitId: type == OutboxType.visit ? id : visit,
  payload: {'id': id},
  createdAt: DateTime.utc(2026, 12, 26, 10, minute),
  isOpen: isOpen,
  rejection: rejection,
);

OutboxItem visitDoc(
  String id, {
  int minute = 0,
  bool isOpen = false,
  String? rejection,
}) => doc(
  id,
  type: OutboxType.visit,
  minute: minute,
  isOpen: isOpen,
  rejection: rejection,
);

// Очередь в памяти вместо Hive
class MemoryOutbox implements OutboxRepository {
  final Map<String, OutboxItem> docs;

  MemoryOutbox([List<OutboxItem> items = const []])
    : docs = {for (final i in items) i.id: i};

  @override
  Future<void> add(OutboxItem item) async => docs[item.id] = item;

  @override
  Future<List<OutboxItem>> getAll() async =>
      docs.values.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  @override
  Future<void> remove(String id) async => docs.remove(id);

  @override
  Future<void> markRejected(String id, String reason) async => _set(id, reason);

  @override
  Future<void> retry(String id) async => _set(id, null);

  void _set(String id, String? reason) {
    final i = docs[id]!;
    docs[id] = OutboxItem(
      id: i.id,
      type: i.type,
      visitId: i.visitId,
      payload: i.payload,
      createdAt: i.createdAt,
      rejection: reason,
    );
  }
}

// «Сервер»: ответ по id документа, по умолчанию — принято
class FakeSender implements OutboxSender {
  final Map<String, SendResult> results;
  final List<String> sent = [];
  Future<void> Function(OutboxItem item)? onSend;

  FakeSender([Map<String, SendResult>? results]) : results = results ?? {};

  @override
  Future<SendResult> send(OutboxItem item) async {
    sent.add(item.id);
    await onSend?.call(item);
    return results[item.id] ?? const SendAccepted();
  }
}

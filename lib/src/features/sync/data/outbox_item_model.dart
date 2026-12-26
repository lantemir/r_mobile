import '../domain/outbox_item.dart';

// Перевод документа очереди в JSON и обратно — для хранения в Hive
class OutboxItemModel {
  static Map<String, dynamic> toJson(OutboxItem item) => {
    'id': item.id,
    'type': item.type.name, // enum храним словом: 'visit' / 'order'
    'visit_id': item.visitId,
    'payload': item.payload,
    'created_at': item.createdAt.toUtc().toIso8601String(),
    'title': item.title,
    'rejection': item.rejection,
    'is_open': item.isOpen,
  };

  static OutboxItem fromJson(Map<String, dynamic> json) => OutboxItem(
    id: json['id'] as String,
    type: OutboxType.values.byName(json['type'] as String),
    visitId: json['visit_id'] as String,
    payload: json['payload'] as Map<String, dynamic>,
    createdAt: DateTime.parse(json['created_at'] as String),
    title: json['title'] as String? ?? '',
    rejection: json['rejection'] as String?,
    isOpen: json['is_open'] as bool? ?? false,
  );
}

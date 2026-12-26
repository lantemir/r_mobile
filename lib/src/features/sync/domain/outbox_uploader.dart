import 'outbox_item.dart';
import 'outbox_repository.dart';
import 'outbox_sender.dart';

// Один проход по очереди: в каком порядке отправлять и что делать с ответом
class OutboxUploader {
  final OutboxRepository _repository;
  final OutboxSender _sender;

  OutboxUploader(this._repository, this._sender);

  // Что можно отправить прямо сейчас: визит, за ним его заказы.
  // Идущий или отклонённый визит задерживает и свои заказы: сервер не примет
  // заказ с визитом, которого у него нет
  static List<OutboxItem> sendable(List<OutboxItem> items) {
    final visits = items.where((i) => i.type == OutboxType.visit);
    final blocked = {
      for (final v in visits)
        if (v.isOpen || v.isRejected) v.id,
    };
    final ready = items.where(
      (i) => !i.isRejected && !blocked.contains(i.visitId),
    );
    return [
      ...ready.where((i) => i.type == OutboxType.visit),
      ...ready.where((i) => i.type != OutboxType.visit),
    ];
  }

  // Возвращает причину, если что-то отложено и нужен повтор, иначе null.
  // isActive — не вышел ли пользователь, пока мы отправляем
  Future<String?> sendAll({required bool Function() isActive}) async {
    String? postponed;
    final skippedVisits = <String>{};

    for (final item in sendable(await _repository.getAll())) {
      if (!isActive()) return postponed;
      // Визит в этом проходе не дошёл — его заказы пока не трогаем
      if (skippedVisits.contains(item.visitId)) continue;

      switch (await _sender.send(item)) {
        case SendAccepted():
          await _repository.remove(item.id);
        case SendRejected(:final reason):
          await _repository.markRejected(item.id, reason);
          if (item.type == OutboxType.visit) skippedVisits.add(item.id);
        case SendPostponed(:final message, :final stopAll):
          postponed = message;
          if (stopAll) return postponed;
          if (item.type == OutboxType.visit) skippedVisits.add(item.id);
      }
    }
    return postponed;
  }
}

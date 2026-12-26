import 'outbox_item.dart';

// Чем закончилась попытка отправить один документ.
// sealed — Dart знает все варианты и заставит обработать каждый в switch
sealed class SendResult {
  const SendResult();
}

// Документ на сервере — из очереди можно убирать
class SendAccepted extends SendResult {
  const SendAccepted();
}

// Сервер отказал: повторять тот же документ бесполезно, нужно решение агента
class SendRejected extends SendResult {
  final String reason;
  const SendRejected(this.reason);
}

// Сейчас не получилось, но документ ни при чём — повторим позже
class SendPostponed extends SendResult {
  final String message;

  // true — не отвечает сам сервер, остальные документы пробовать незачем.
  // false — сервер споткнулся на этом документе, другие могут пройти
  final bool stopAll;

  const SendPostponed(this.message, {this.stopAll = true});
}

abstract class OutboxSender {
  Future<SendResult> send(OutboxItem item);
}

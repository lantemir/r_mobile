import 'package:dio/dio.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_constants.dart';
import '../domain/outbox_item.dart';
import '../domain/outbox_sender.dart';

class OutboxSenderImpl implements OutboxSender {
  final ApiClient _client;

  OutboxSenderImpl(this._client);

  @override
  Future<SendResult> send(OutboxItem item) async {
    final path = switch (item.type) {
      OutboxType.visit => ApiConstants.routeVisits,
      OutboxType.order => ApiConstants.routeOrders,
    };

    try {
      final response = await _client.dio.post(path, data: item.payload);
      // Код 200 — ещё не доказательство: страница входа в Wi-Fi тоже отвечает
      // 200. Верим, только если сервер вернул наш документ с тем же id
      final data = response.data;
      if (data is Map && data['id'] == item.id) return const SendAccepted();
      return const SendPostponed('Непонятный ответ сервера');
    } on DioException catch (e) {
      return _parseFailure(e);
    }
  }

  SendResult _parseFailure(DioException e) {
    final status = e.response?.statusCode;
    final data = e.response?.data;

    // Ответа нет вообще: нет сети или таймаут
    if (status == null) return SendPostponed(ApiClient.parseError(e));
    if (status == 401) {
      return const SendPostponed('Сессия истекла. Войдите заново.');
    }
    // Ошибка в коде сервера: возможно, только на этом документе
    if (status == 500) {
      return const SendPostponed('Ошибка сервера (500)', stopAll: false);
    }

    // Отказ — это 4xx с JSON от Django. 408/429 («долго», «слишком часто»)
    // и HTML от прокси к самому документу не относятся
    final isRefusal =
        status >= 400 &&
        status < 500 &&
        status != 408 &&
        status != 429 &&
        (data is Map || data is List);
    if (!isRefusal) return SendPostponed('Сервер недоступен ($status)');

    if (_isDuplicate(data)) return const SendAccepted();
    return SendRejected(_messages(data).join('\n'));
  }

  // {"id": ["... уже существует."]} — прошлая попытка дошла, потерялся только
  // ответ. Ошибка должна быть единственной: при конфликте НОМЕРА заказа
  // сервер пишет то же самое, но добавляет поля attempted_*, и такой заказ
  // не сохранён — убрать его из очереди значило бы потерять
  bool _isDuplicate(Object? data) {
    final errors = data is Map && data.length == 1 ? data['id'] : null;
    return errors is List &&
        errors.any((e) => '$e'.toLowerCase().contains('уже существует'));
  }

  // Ошибки Django бывают вложенными: {"contents": [{}, {"quantity": ["..."]}]}.
  // Обходим всё дерево и собираем строки вида «quantity: ...»
  Set<String> _messages(Object? data, [String? field]) {
    if (data is Map) {
      return {
        for (final entry in data.entries)
          ..._messages(entry.value, '${entry.key}'),
      };
    }
    if (data is List) {
      return {for (final value in data) ..._messages(value, field)};
    }
    final isGeneral =
        field == null || field == 'non_field_errors' || field == 'detail';
    return {isGeneral ? '$data' : '$field: $data'};
  }
}

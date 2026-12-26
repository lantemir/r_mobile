// Вид документа в очереди отправки
enum OutboxType { visit, order }

// Документ, который создан на телефоне и ждёт отправки на сервер
class OutboxItem {
  // id самого документа. Создаётся один раз на телефоне и уходит на сервер
  // при каждой попытке — по нему сервер узнаёт повтор и не создаёт дубль
  final String id;

  final OutboxType type;

  // Визит, к которому относится документ (у самого визита — его же id).
  // Нужен, чтобы отправить визит раньше его заказов
  final String visitId;

  // Готовое тело запроса — ровно то, что уйдёт на сервер
  final Map<String, dynamic> payload;

  final DateTime createdAt;

  // Название точки — показать агенту, о каком документе речь
  final String title;

  // Причина отказа сервера. null — документ ждёт отправки
  final String? rejection;

  // Визит ещё идёт: лежит на диске, чтобы не потеряться, но отправлять его
  // рано — нет времени окончания. При завершении запись заменяется закрытой
  final bool isOpen;

  const OutboxItem({
    required this.id,
    required this.type,
    required this.visitId,
    required this.payload,
    required this.createdAt,
    this.title = '',
    this.rejection,
    this.isOpen = false,
  });

  bool get isRejected => rejection != null;
}

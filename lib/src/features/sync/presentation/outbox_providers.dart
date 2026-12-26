import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/auth_providers.dart';
import '../data/outbox_repository_impl.dart';
import '../data/outbox_sender_impl.dart';
import '../domain/outbox_item.dart';
import '../domain/outbox_repository.dart';
import '../domain/outbox_sender.dart';
import '../domain/outbox_uploader.dart';

class OutboxState {
  final List<OutboxItem> items; // всё, что лежит в очереди
  final bool isSending;
  final String? error; // почему последняя попытка не удалась

  const OutboxState({
    this.items = const [],
    this.isSending = false,
    this.error,
  });
}

// Решает, КОГДА отправлять: сразу, по таймеру или по кнопке.
// Порядок и разбор ответов — в OutboxUploader
class OutboxNotifier extends StateNotifier<OutboxState> {
  static const firstPause = Duration(seconds: 30);
  static const maxPause = Duration(minutes: 15);

  // null — никто не вошёл, очереди нет
  final OutboxRepository? _repository;
  final OutboxSender _sender;

  Timer? _timer;
  Duration _pause = firstPause;
  Future<void>? _running; // идущая отправка
  bool _again = false; // пока отправляли, попросили ещё раз

  OutboxNotifier(this._repository, this._sender) : super(const OutboxState()) {
    // Первая попытка — сразу при запуске приложения или входе
    send();
  }

  // Сохранить документ и сразу попробовать отправить. Ждём только запись
  // на диск: сеть может быть медленной, а агенту нужно работать дальше
  Future<void> add(OutboxItem item) async {
    final repository = _repository;
    if (repository == null) {
      throw Exception('Профиль не загружен. Войдите заново.');
    }
    await repository.add(item);
    unawaited(send());
  }

  // Вернуть отклонённый документ в очередь и отправить
  Future<void> retry(String id) async {
    await _repository?.retry(id);
    await send();
  }

  // Две отправки одновременно не нужны: второй вызов присоединяется к первой
  // и просит её пройти очередь ещё раз — вдруг появился новый документ
  Future<void> send() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _send().whenComplete(() => _running = null);
  }

  Future<void> _send() async {
    final repository = _repository;
    if (repository == null) return;
    _timer?.cancel();

    // Ошибка чтения или записи на диск не должна остановить повторы навсегда
    var items = state.items;
    String? error;
    try {
      items = await repository.getAll();
      if (!mounted) return;
      state = OutboxState(items: items, isSending: true);

      final uploader = OutboxUploader(repository, _sender);
      do {
        _again = false;
        error = await uploader.sendAll(isActive: () => mounted);
      } while (_again && mounted);

      items = await repository.getAll();
    } catch (e) {
      error = 'Не удалось обработать очередь: $e';
    }
    if (!mounted) return;

    state = OutboxState(items: items, error: error);
    _scheduleRetry(failed: error != null);
  }

  // Неудача — следующая пауза вдвое длиннее: 30 с, 1, 2, 4, 8, 15 минут.
  // Успех — снова 30 секунд, и таймер не нужен: отправлять нечего
  void _scheduleRetry({required bool failed}) {
    if (!failed) {
      _pause = firstPause;
      return;
    }
    _timer = Timer(_pause, send);
    final doubled = _pause * 2;
    _pause = doubled > maxPause ? maxPause : doubled;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

// Очередь текущего пользователя. При входе и выходе создаётся заново
final outboxRepositoryProvider = Provider<OutboxRepository?>((ref) {
  final username = ref.watch(
    authProvider.select((s) => s.isLoggedIn ? s.user?.username : null),
  );
  if (username == null) return null;
  return OutboxRepositoryImpl(
    baseUrl: ref.read(apiClientProvider).dio.options.baseUrl,
    username: username,
  );
});

final outboxSenderProvider = Provider<OutboxSender>(
  (ref) => OutboxSenderImpl(ref.read(apiClientProvider)),
);

final outboxProvider = StateNotifierProvider<OutboxNotifier, OutboxState>(
  (ref) => OutboxNotifier(
    ref.watch(outboxRepositoryProvider),
    ref.read(outboxSenderProvider),
  ),
);

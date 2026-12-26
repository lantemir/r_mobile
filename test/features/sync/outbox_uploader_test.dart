import 'package:flutter_test/flutter_test.dart';
import 'package:r_mobile/src/features/sync/domain/outbox_sender.dart';
import 'package:r_mobile/src/features/sync/domain/outbox_uploader.dart';

import 'fakes.dart';

void main() {
  Future<String?> run(MemoryOutbox outbox, FakeSender sender) =>
      OutboxUploader(outbox, sender).sendAll(isActive: () => true);

  test('визит уходит раньше заказа, хотя заказ создан раньше', () async {
    final outbox = MemoryOutbox([doc('o1'), visitDoc('v1', minute: 5)]);
    final sender = FakeSender();

    expect(await run(outbox, sender), null);
    expect(sender.sent, ['v1', 'o1']);
    expect(outbox.docs, isEmpty);
  });

  test('идущий визит и его заказы ждут, другой визит уходит', () async {
    final outbox = MemoryOutbox([
      visitDoc('v1', isOpen: true),
      doc('o1'),
      visitDoc('v2'),
      doc('o2', visit: 'v2'),
    ]);
    final sender = FakeSender();

    expect(await run(outbox, sender), null);
    expect(sender.sent, ['v2', 'o2']);
    expect(outbox.docs.keys, ['v1', 'o1']);
  });

  test('отказ в визите задерживает его заказы, но не остальные', () async {
    final outbox = MemoryOutbox([
      visitDoc('v1'),
      doc('o1'),
      visitDoc('v2', minute: 1),
    ]);
    final sender = FakeSender({'v1': const SendRejected('нет координат')});

    // Повтор по таймеру не нужен: решать должен агент
    expect(await run(outbox, sender), null);
    expect(sender.sent, ['v1', 'v2']);
    expect(outbox.docs['v1']!.rejection, 'нет координат');
    expect(outbox.docs['o1']!.isRejected, false);
  });

  test('нет сети — останавливаемся, ничего не теряя', () async {
    final outbox = MemoryOutbox([visitDoc('v1'), visitDoc('v2', minute: 1)]);
    final sender = FakeSender({'v1': const SendPostponed('нет сети')});

    expect(await run(outbox, sender), 'нет сети');
    expect(sender.sent, ['v1']);
    expect(outbox.docs.length, 2);
  });

  test('ошибка 500 на одном визите не держит другие', () async {
    final outbox = MemoryOutbox([
      visitDoc('v1'),
      doc('o1'),
      visitDoc('v2', minute: 1),
    ]);
    final sender = FakeSender({
      'v1': const SendPostponed('500', stopAll: false),
    });

    expect(await run(outbox, sender), '500');
    expect(sender.sent, ['v1', 'v2']);
    expect(outbox.docs.keys, ['v1', 'o1']);
  });

  test('пользователь вышел — следующий документ не отправляем', () async {
    var active = true;
    final outbox = MemoryOutbox([visitDoc('v1'), doc('o1')]);
    final sender = FakeSender()..onSend = (_) async => active = false;

    await OutboxUploader(outbox, sender).sendAll(isActive: () => active);
    expect(sender.sent, ['v1']);
    expect(outbox.docs.keys, ['o1']);
  });
}

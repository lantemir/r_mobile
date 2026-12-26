import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:r_mobile/src/core/storage/local_cache.dart';
import 'package:r_mobile/src/features/sync/data/outbox_repository_impl.dart';
import 'package:r_mobile/src/features/sync/domain/outbox_item.dart';

OutboxRepositoryImpl _outbox({
  String baseUrl = 'https://one/',
  String username = '451',
}) => OutboxRepositoryImpl(baseUrl: baseUrl, username: username);

OutboxItem _order(String id, {int minute = 0, String comment = ''}) =>
    OutboxItem(
      id: id,
      type: OutboxType.order,
      visitId: 'visit-1',
      payload: {
        'id': id,
        'comment': comment,
        'contents': [
          {'product_match': 'p1', 'quantity': '2.0'},
        ],
      },
      createdAt: DateTime.utc(2026, 12, 26, 10, minute),
    );

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('r_mobile_outbox');
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  test('документ переживает перезапуск без потерь', () async {
    await _outbox().add(_order('a', comment: 'скидка 10% & "срочно"'));
    await Hive.close(); // приложение закрыли...
    Hive.init(dir.path); // ...и открыли снова

    final item = (await _outbox().getAll()).single;
    expect(item.type, OutboxType.order);
    expect(item.visitId, 'visit-1');
    expect(item.createdAt, DateTime.utc(2026, 12, 26, 10));
    expect(item.payload, _order('a', comment: 'скидка 10% & "срочно"').payload);
    expect(item.isRejected, false);
  });

  test('порядок — от старых к новым', () async {
    await _outbox().add(_order('a', minute: 5));
    await _outbox().add(_order('b', minute: 1));

    expect((await _outbox().getAll()).map((i) => i.id), ['b', 'a']);
  });

  test('повторное добавление того же id не создаёт дубль', () async {
    await _outbox().add(_order('a'));
    await _outbox().add(_order('a'));

    expect(await _outbox().getAll(), hasLength(1));
  });

  test('чужие документы не видны: другой логин или сервер', () async {
    await _outbox().add(_order('a'));

    expect(await _outbox(username: '452').getAll(), isEmpty);
    expect(await _outbox(baseUrl: 'https://two/').getAll(), isEmpty);
    expect(await _outbox().getAll(), hasLength(1));
  });

  test('отказ сохраняет документ и причину, retry её снимает', () async {
    await _outbox().add(_order('a'));

    await _outbox().markRejected('a', 'Недостаточно остатков');
    expect(
      (await _outbox().getAll()).single.rejection,
      'Недостаточно остатков',
    );

    await _outbox().retry('a');
    expect((await _outbox().getAll()).single.isRejected, false);
  });

  test('отправленный документ удаляется, отметка по нему не мешает', () async {
    await _outbox().add(_order('a'));
    await _outbox().remove('a');
    await _outbox().markRejected('a', 'поздно');

    expect(await _outbox().getAll(), isEmpty);
  });

  test('очистка кэша при выходе не трогает очередь', () async {
    await _outbox().add(_order('a'));
    await const LocalCache().clear();

    expect(await _outbox().getAll(), hasLength(1));
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:r_mobile/src/core/location/location_service.dart';
import 'package:r_mobile/src/features/orders/domain/create_order_params.dart';
import 'package:r_mobile/src/features/orders/presentation/order_providers.dart';
import 'package:r_mobile/src/features/route/presentation/visit_providers.dart';
import 'package:r_mobile/src/features/sync/presentation/outbox_providers.dart';

import '../sync/fakes.dart';

class _FakeLocation extends LocationService {
  final String? error;
  _FakeLocation([this.error]);

  @override
  Future<({double latitude, double longitude})> current() async {
    if (error != null) throw Exception(error);
    return (latitude: 43.2, longitude: 76.9);
  }
}

void main() {
  // Настоящие провайдеры, подменены только диск, сервер и GPS
  ProviderContainer app(
    MemoryOutbox outbox,
    FakeSender sender, {
    String? gpsError,
  }) {
    final container = ProviderContainer(
      overrides: [
        outboxRepositoryProvider.overrideWithValue(outbox),
        outboxSenderProvider.overrideWithValue(sender),
        locationServiceProvider.overrideWithValue(_FakeLocation(gpsError)),
        // Без этого провайдер полез бы в хранилище токена
        createOrderProvider.overrideWith(
          (ref) => CreateOrderNotifier(
            ref.read(orderRepositoryProvider),
            ref.watch(outboxProvider.notifier),
          ),
        ),
      ],
    );
    container.listen(outboxProvider, (_, _) {});
    addTearDown(container.dispose);
    return container;
  }

  // Открыть экран точки: слушатель держит autoDispose-провайдер живым
  Future<ProviderSubscription<VisitState>> open(
    ProviderContainer container,
    String outletId,
  ) async {
    final screen = container.listen(visitProvider(outletId), (_, _) {});
    await pumpEventQueue();
    return screen;
  }

  Future<bool> start(ProviderContainer container, String outletId) => container
      .read(visitProvider(outletId).notifier)
      .startVisit(outletName: 'Магазин $outletId', plannedOrder: 1);

  test('визит и заказ ждут завершения, потом уходят по порядку', () async {
    final outbox = MemoryOutbox();
    final sender = FakeSender();
    final container = app(outbox, sender);
    final screen = await open(container, 'A');

    expect(await start(container, 'A'), true);
    final visitId = screen.read().visitId!;
    expect(outbox.docs[visitId]!.payload.containsKey('ended'), false);
    expect(outbox.docs[visitId]!.payload['location'], {
      'type': 'Point',
      'coordinates': [76.9, 43.2],
    });

    final created = await container
        .read(createOrderProvider.notifier)
        .create(_order(visitId));
    expect(created, true);
    await pumpEventQueue();
    expect(sender.sent, isEmpty); // визит ещё идёт
    final orderId = outbox.docs.keys.last;
    expect(outbox.docs[orderId]!.payload['warehouse'], 'w');
    expect(outbox.docs[orderId]!.payload['visit'], visitId);

    Map<String, dynamic>? sentVisit;
    sender.onSend = (item) async {
      if (item.id == visitId) sentVisit = item.payload;
    };
    await container.read(visitProvider('A').notifier).endVisit();
    await pumpEventQueue();

    expect(sender.sent, [visitId, orderId]);
    expect(outbox.docs, isEmpty);
    expect(screen.read().isEnded, true);
    final started = DateTime.parse(sentVisit!['started'] as String);
    final ended = DateTime.parse(sentVisit!['ended'] as String);
    expect(ended.isBefore(started), false);
  });

  test('экран закрыли и открыли — визит продолжается', () async {
    final outbox = MemoryOutbox();
    final container = app(outbox, FakeSender());
    final screen = await open(container, 'A');
    await start(container, 'A');
    final before = screen.read();
    screen.close();
    await pumpEventQueue();

    final after = (await open(container, 'A')).read();
    expect(after.isSuccess, true);
    expect(after.visitId, before.visitId);
    expect(after.startedAt, before.startedAt);
  });

  test('второй визит нельзя начать, пока идёт первый', () async {
    final outbox = MemoryOutbox();
    final container = app(outbox, FakeSender());
    await open(container, 'A');
    await start(container, 'A');

    final other = await open(container, 'B');
    expect(other.read().isSuccess, false); // чужой визит не показываем
    expect(await start(container, 'B'), false);
    expect(other.read().error, 'Сначала завершите визит: Магазин A');
    expect(outbox.docs.length, 1);
  });

  test('без координат визит не начинается', () async {
    final outbox = MemoryOutbox();
    final container = app(outbox, FakeSender(), gpsError: 'Нет GPS');
    final screen = await open(container, 'A');

    expect(await start(container, 'A'), false);
    expect(screen.read().error, 'Нет GPS');
    expect(screen.read().isLoading, false);
    expect(outbox.docs, isEmpty);
  });
}

CreateOrderParams _order(String visitId) => CreateOrderParams(
  outletId: 'A',
  outletName: 'Магазин A',
  counterpartyId: 'cp',
  visitId: visitId,
  deliveryDate: DateTime(2026, 12, 27),
  comment: '',
  warehouseId: 'w',
  priceTypeId: 'pt',
  contractId: 'c',
  paymentTypeId: 'pay',
  items: const [CreateOrderItemParams(productMatchId: 'p', quantity: 2)],
);

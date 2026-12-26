import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:r_mobile/src/core/network/api_client.dart';
import 'package:r_mobile/src/core/storage/token_storage.dart';
import 'package:r_mobile/src/features/auth/presentation/auth_providers.dart';
import 'package:r_mobile/src/features/catalog/data/catalog_repository_impl.dart';
import 'package:r_mobile/src/features/catalog/domain/catalog_item.dart';
import 'package:r_mobile/src/features/catalog/presentation/catalog_providers.dart';
import 'package:r_mobile/src/features/orders/presentation/order_providers.dart';
import 'package:r_mobile/src/features/route/presentation/visit_providers.dart';

// Отвечает заготовленным JSON по адресу запроса. Как и настоящий сервер,
// параметры ?counterparty= и ?outlet= не учитывает
class _Server implements HttpClientAdapter {
  final Map<String, Object> answers;
  _Server(this.answers);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(answers[options.path] ?? []),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  @override
  void close({bool force = false}) {}
}

ApiClient _client(Map<String, Object> answers) {
  final client = ApiClient(TokenStorage(const FlutterSecureStorage()));
  client.dio.httpClientAdapter = _Server(answers);
  return client;
}

CartItem _cartItem(String id, double quantity, Map<String, double> stocks) =>
    CartItem(
      item: CatalogItem(
        id: id,
        productId: id,
        title: id,
        price: 1,
        stocks: stocks.map((k, v) => MapEntry(k, WarehouseStock(quantity: v))),
      ),
      quantity: quantity,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  ProviderContainer container(Map<String, Object> answers) {
    final c = ProviderContainer(
      overrides: [apiClientProvider.overrideWithValue(_client(answers))],
    );
    addTearDown(c.dispose);
    return c;
  }

  Map<String, Object?> contract(
    String id,
    String counterparty, {
    bool isDefault = false,
    String? priceType,
  }) => {
    'id': id,
    'title': id,
    'counterparty': counterparty,
    'is_default': isDefault,
    'price_type': priceType,
  };

  Future<OrderCreationRefs> refs(Map<String, Object> answers) =>
      container(answers).read(orderCreationRefsProvider('mine').future);

  test('берём договор только своего контрагента', () async {
    final result = await refs({
      'route/contracts/': [
        contract('чужой', 'other', isDefault: true),
        contract('свой', 'mine'),
      ],
    });
    expect(result.contracts.map((c) => c.id), ['свой']);
    expect(result.defaultContractId, 'свой');
  });

  test('один тип цены по умолчанию — берём его, а не из договора', () async {
    final result = await refs({
      'route/price-types/': [
        {'id': 'розница', 'title': '', 'is_default': true},
        {'id': 'опт', 'title': '', 'is_default': false},
      ],
      'route/contracts/': [contract('д', 'mine', priceType: 'опт')],
    });
    expect(result.priceTypeIdFor('д'), 'розница');
  });

  test('все типы по умолчанию — решает договор', () async {
    final result = await refs({
      'route/price-types/': [
        {'id': 'розница', 'title': '', 'is_default': true},
        {'id': 'опт', 'title': '', 'is_default': true},
      ],
      'route/contracts/': [contract('д', 'mine', priceType: 'опт')],
    });
    expect(result.priceTypeIdFor('д'), 'опт');
  });

  test('в истории визитов только эта точка', () async {
    final c = container({
      'route/visits/': [
        {'id': '1', 'outlet': 'a'},
        {'id': '2', 'outlet': 'b'},
      ],
    });
    c.listen(outletVisitsProvider('a'), (_, _) {});
    await pumpEventQueue();
    expect(c.read(outletVisitsProvider('a')).visits.map((v) => v.id), ['1']);
  });

  test('каталог помнит цены всех типов и остатки всех складов', () async {
    final items = await CatalogRepositoryImpl(
      _client({
        'route/product-matches/': [
          {'id': 'p', 'title': 'Сок'},
        ],
        'route/prices/': [
          {'product_match': 'p', 'price_type': 'розница', 'price': '658.00'},
          {'product_match': 'p', 'price_type': 'опт', 'price': '600.00'},
        ],
        'route/inventories/': [
          {
            'product_match': 'p',
            'warehouse': 'w1',
            'quantity': 10,
            'reserved': 2,
          },
          {
            'product_match': 'p',
            'warehouse': 'w2',
            'quantity': 0,
            'reserved': 0,
          },
        ],
      }),
    ).getCatalogItems();

    final item = items.single;
    expect(item.withPriceType('розница').price, 658);
    expect(item.withPriceType('опт').price, 600);
    expect(item.withPriceType('нет такого').formattedPrice, 'Нет цены');
    expect(item.available, 8); // пустой w2 не затирает w1
  });

  test('смена типа цены пересчитывает корзину', () {
    final cart = CartNotifier();
    cart.setQuantity(
      const CatalogItem(
        id: 'p',
        productId: 'p',
        title: 'Сок',
        price: 658,
        prices: {'розница': 658, 'опт': 600},
      ),
      2,
    );
    cart.setPriceType('опт');
    expect(cart.state.total, 1200);
  });

  group('склад заказа', () {
    test('общий склад находится, хотя первого товара больше на другом', () {
      final result = pickWarehouse([
        _cartItem('a', 2, {'w1': 100, 'w2': 5}),
        _cartItem('b', 1, {'w2': 3}),
      ]);
      expect(result, (ok: true, warehouseId: 'w2'));
    });

    test('общего склада нет', () {
      final result = pickWarehouse([
        _cartItem('a', 1, {'w1': 5}),
        _cartItem('b', 1, {'w2': 5}),
      ]);
      expect(result.ok, isFalse);
    });

    test('купленное и бонусное количество складываются', () {
      final result = pickWarehouse([
        _cartItem('a', 6, {'w1': 7}),
        _cartItem('a', 2, {'w1': 7}),
      ]);
      expect(result.ok, isFalse);
    });

    test('остатки неизвестны — склад выберет репозиторий', () {
      expect(pickWarehouse([_cartItem('a', 1, {})]), (
        ok: true,
        warehouseId: null,
      ));
    });
  });
}

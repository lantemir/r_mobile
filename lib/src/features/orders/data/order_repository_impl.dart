import 'package:dio/dio.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_constants.dart';
import '../../../core/storage/local_cache.dart';
import '../domain/order.dart';
import '../domain/order_repository.dart';
import '../domain/create_order_params.dart';
import 'order_model.dart';

class OrderRepositoryImpl implements OrderRepository {
  final ApiClient _client;
  static const _cacheBoxName = LocalCache.ordersBox;

  OrderRepositoryImpl(this._client);

  @override
  Future<PaginatedOrders> getOrders({String? cursor}) async {
    try {
      final response = await _client.dio.get(
        ApiConstants.orders,
        queryParameters: cursor != null ? {'cursor': cursor} : null,
      );

      final data = response.data as Map<String, dynamic>;

      // Извлекаем cursor из полного URL следующей страницы
      final nextUrl = data['next'] as String?;
      final nextCursor = _extractCursor(nextUrl);

      final results = (data['results'] as List)
          .map((e) => OrderModel.fromJson(e as Map<String, dynamic>))
          .toList();

      // Кэшируем только первую страницу
      if (cursor == null) {
        await cacheOrders(results);
      }

      return PaginatedOrders(
        results: results,
        next: nextCursor,
        previous: data['previous'] as String?,
      );
    } on DioException catch (_) {
      // Нет сети — читаем из Hive
      final cached = await getCachedOrders();
      return PaginatedOrders(results: cached);
    }
  }

  @override
  Future<List<Order>> getCachedOrders() async {
    try {
      final box = await Hive.openBox<String>(_cacheBoxName);
      final jsonStrings = box.values.toList();

      return jsonStrings.map((jsonStr) {
        final map = Map<String, dynamic>.from(
          Uri.splitQueryString(
            jsonStr,
          ).map((k, v) => MapEntry(k, v as dynamic)),
        );
        return OrderModel.fromJson(map);
      }).toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> cacheOrders(List<Order> orders) async {
    try {
      final box = await Hive.openBox<String>(_cacheBoxName);
      await box.clear();

      for (final order in orders) {
        await box.put(order.id, _orderToString(order));
      }
    } catch (_) {}
  }

  @override
  Future<Map<String, dynamic>> buildOrder(CreateOrderParams params) async {
    const uuid = Uuid();
    final now = DateTime.now().toUtc().toIso8601String();

    return {
      'id': uuid.v4(),
      'outlet': params.outletId,
      'counterparty': params.counterpartyId,
      'contract': params.contractId,
      'price_type': params.priceTypeId,
      'warehouse': params.warehouseId ?? await _firstWarehouseId(),
      'payment_type': params.paymentTypeId,
      'visit': params.visitId,
      'order_type': 'REGULAR_ORDER',
      'delivery_date': params.deliveryDate.toIso8601String().substring(0, 10),
      'comment': params.comment,
      'by_phone': false,
      'created': now,
      'contents': [
        for (final item in params.items)
          {
            'id': uuid.v4(),
            'product_match': item.productMatchId,
            'quantity': item.quantity.toString(),
            'created': now,
            // Передаём акцию, только если она есть у позиции
            if (item.activityMatchId != null)
              'activity_match': item.activityMatchId,
            if (item.activitySettingId != null)
              'activity_setting': item.activitySettingId,
          },
      ],
    };
  }

  // Склад по остаткам корзины определить не удалось — берём первый склад
  // маршрута. Это единственный случай, когда для заказа нужна сеть
  Future<String> _firstWarehouseId() async {
    final response = await _client.dio.get(ApiConstants.routeWarehouses);
    final warehouses = response.data as List;
    if (warehouses.isEmpty) throw Exception('Нет доступных складов');
    return (warehouses.first as Map)['id'] as String;
  }

  // Извлекаем cursor из полного URL
  String? _extractCursor(String? url) {
    if (url == null) return null;
    final uri = Uri.tryParse(url);
    return uri?.queryParameters['cursor'];
  }

  // Сохраняем заказ как строку key=value для Hive
  String _orderToString(Order order) {
    return [
      'id=${order.id}',
      'status=${order.status}',
      'status_display=${order.statusDisplay}',
      'order_type=${order.orderType}',
      'order_type_display=${order.orderTypeDisplay}',
      'created=${order.created}',
      'by_phone=${order.byPhone}',
      if (order.code != null) 'code=${order.code}',
      if (order.total != null) 'total=${order.total}',
      if (order.outletName != null) 'outlet=${order.outletName}',
      if (order.deliveryDate != null) 'delivery_date=${order.deliveryDate}',
      if (order.documentStatusDisplay != null)
        'document_status_display=${order.documentStatusDisplay}',
    ].join('&');
  }
}

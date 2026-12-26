import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:r_mobile/src/features/orders/domain/create_order_params.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_constants.dart';
import '../../../features/auth/presentation/auth_providers.dart';
import '../../sync/domain/outbox_item.dart';
import '../../sync/presentation/outbox_providers.dart';
import '../data/order_repository_impl.dart';
import '../domain/order.dart';
import '../domain/order_repository.dart';

// ─────────────────────────────────────────
// 1. Репозиторий
// ─────────────────────────────────────────

final orderRepositoryProvider = Provider<OrderRepository>((ref) {
  return OrderRepositoryImpl(ref.read(apiClientProvider));
});

// ─────────────────────────────────────────
// 2. Фильтр по статусу
// null = показать все
// ─────────────────────────────────────────

final orderStatusFilterProvider = StateProvider<String?>((ref) => null);

// ─────────────────────────────────────────
// 3. Состояние экрана заказов
// ─────────────────────────────────────────

class OrdersState {
  final List<Order> orders;
  final bool isLoading;
  final bool isLoadingMore;
  final String? error;
  final String? nextCursor;
  final bool isOffline;

  const OrdersState({
    this.orders = const [],
    this.isLoading = false,
    this.isLoadingMore = false,
    this.error,
    this.nextCursor,
    this.isOffline = false,
  });

  // Отфильтрованный список — применяется в UI
  List<Order> filtered(String? statusFilter) {
    if (statusFilter == null) return orders;
    return orders.where((o) => o.status == statusFilter).toList();
  }

  OrdersState copyWith({
    List<Order>? orders,
    bool? isLoading,
    bool? isLoadingMore,
    String? error,
    String? nextCursor,
    bool? isOffline,
    bool clearError = false,
    bool clearCursor = false,
  }) {
    return OrdersState(
      orders: orders ?? this.orders,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: clearError ? null : error ?? this.error,
      nextCursor: clearCursor ? null : nextCursor ?? this.nextCursor,
      isOffline: isOffline ?? this.isOffline,
    );
  }
}

// ─────────────────────────────────────────
// 4. Notifier
// ─────────────────────────────────────────

class OrdersNotifier extends StateNotifier<OrdersState> {
  final OrderRepository _repository;

  OrdersNotifier(this._repository) : super(const OrdersState()) {
    loadOrders();
  }

  Future<void> loadOrders() async {
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      clearCursor: true,
    );

    try {
      final result = await _repository.getOrders();
      if (!mounted) return;
      state = state.copyWith(
        isLoading: false,
        orders: result.results,
        nextCursor: result.next,
        isOffline: false,
      );
    } catch (e) {
      final cached = await _repository.getCachedOrders();
      if (!mounted) return;
      state = state.copyWith(
        isLoading: false,
        orders: cached,
        isOffline: true,
        error: cached.isEmpty ? 'Нет подключения к серверу' : null,
      );
    }
  }

  Future<void> loadMore() async {
    if (state.isLoadingMore || state.nextCursor == null) return;

    state = state.copyWith(isLoadingMore: true);

    try {
      final result = await _repository.getOrders(cursor: state.nextCursor);
      if (!mounted) return;
      state = state.copyWith(
        isLoadingMore: false,
        orders: [...state.orders, ...result.results],
        nextCursor: result.next,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(isLoadingMore: false);
    }
  }
}

final ordersProvider = StateNotifierProvider<OrdersNotifier, OrdersState>((
  ref,
) {
  ref.watch(isLoggedInProvider); // смена пользователя — данные с нуля
  return OrdersNotifier(ref.read(orderRepositoryProvider));
});

class CreateOrderState {
  final bool isCreating;
  final String? error;

  const CreateOrderState({this.isCreating = false, this.error});
}

class CreateOrderNotifier extends StateNotifier<CreateOrderState> {
  final OrderRepository _repository;
  final OutboxNotifier _outbox;

  CreateOrderNotifier(this._repository, this._outbox)
    : super(const CreateOrderState());

  // true — заказ сохранён на телефоне. На сервер он уйдёт вслед за визитом
  Future<bool> create(CreateOrderParams params) async {
    state = const CreateOrderState(isCreating: true);

    try {
      final payload = await _repository.buildOrder(params);
      await _outbox.add(
        OutboxItem(
          id: payload['id'] as String,
          type: OutboxType.order,
          visitId: params.visitId,
          title: params.outletName,
          createdAt: DateTime.now().toUtc(),
          payload: payload,
        ),
      );
      if (mounted) state = const CreateOrderState();
      return true;
    } on DioException catch (e) {
      if (mounted) state = CreateOrderState(error: ApiClient.parseError(e));
      return false;
    } catch (e) {
      if (mounted) {
        state = CreateOrderState(
          error: e.toString().replaceFirst('Exception: ', ''),
        );
      }
      return false;
    }
  }
}

final createOrderProvider =
    StateNotifierProvider<CreateOrderNotifier, CreateOrderState>((ref) {
      ref.watch(isLoggedInProvider); // смена пользователя — данные с нуля
      return CreateOrderNotifier(
        ref.read(orderRepositoryProvider),
        ref.watch(outboxProvider.notifier),
      );
    });

// ─────────────────────────────────────────
// 5. Справочники для экрана подтверждения заказа
// (тип цены / договор / тип оплаты) — нужны только когда у контрагента
// или маршрута их больше одного, иначе экран сам подставит единственный
// ─────────────────────────────────────────

class OrderRefOption {
  final String id;
  final String title;
  final bool isDefault;
  final String? counterpartyId; // только у договора: чей он
  final String? priceTypeId; // только у договора: тип цены по договору

  const OrderRefOption({
    required this.id,
    required this.title,
    this.isDefault = false,
    this.counterpartyId,
    this.priceTypeId,
  });

  factory OrderRefOption.fromJson(Map<String, dynamic> json) {
    return OrderRefOption(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      isDefault: json['is_default'] as bool? ?? false,
      counterpartyId: json['counterparty'] as String?,
      priceTypeId: json['price_type'] as String?,
    );
  }
}

class OrderCreationRefs {
  final List<OrderRefOption> priceTypes;
  final List<OrderRefOption> paymentTypes;
  final List<OrderRefOption> contracts;

  const OrderCreationRefs({
    required this.priceTypes,
    required this.paymentTypes,
    required this.contracts,
  });

  String? get defaultPaymentTypeId => _defaultId(paymentTypes);
  String? get defaultContractId => _defaultId(contracts);

  // Обычно в маршруте ровно один тип цены по умолчанию — берём его.
  // Если организация работает по ценам договоров, сервер помечает «по
  // умолчанию» все типы сразу — тогда решает договор, иначе заказ отклонят
  String? priceTypeIdFor(String? contractId) {
    final defaults = priceTypes.where((t) => t.isDefault);
    if (defaults.length == 1) return defaults.first.id;

    final fromContract = contracts
        .where((c) => c.id == contractId)
        .firstOrNull
        ?.priceTypeId;
    final known = priceTypes.any((t) => t.id == fromContract);
    return known ? fromContract : _defaultId(priceTypes);
  }

  static String? _defaultId(List<OrderRefOption> options) =>
      (options.where((o) => o.isDefault).firstOrNull ?? options.firstOrNull)
          ?.id;
}

// family по counterpartyId — у разных точек разные контрагенты и договоры
final orderCreationRefsProvider = FutureProvider.autoDispose
    .family<OrderCreationRefs, String>((ref, counterpartyId) async {
      final client = ref.read(apiClientProvider);

      final results = await Future.wait([
        client.dio.get(ApiConstants.routePriceTypes),
        client.dio.get(ApiConstants.routePaymentTypes),
        client.dio.get(ApiConstants.routeContracts),
      ]);

      List<OrderRefOption> parse(int index) => (results[index].data as List)
          .map((e) => OrderRefOption.fromJson(e as Map<String, dynamic>))
          .toList();

      return OrderCreationRefs(
        priceTypes: parse(0),
        paymentTypes: parse(1),
        // Сервер отдаёт договоры всех контрагентов маршрута — оставляем
        // договоры только этой точки, иначе заказ уйдёт с чужим
        contracts: parse(
          2,
        ).where((c) => c.counterpartyId == counterpartyId).toList(),
      );
    });

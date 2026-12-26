import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:r_mobile/src/features/orders/domain/create_order_params.dart';

import '../../../core/network/api_constants.dart';
import '../../../features/auth/presentation/auth_providers.dart';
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
  final Order? createdOrder;

  const CreateOrderState({
    this.isCreating = false,
    this.error,
    this.createdOrder,
  });

  CreateOrderState copyWith({
    bool? isCreating,
    String? error,
    Order? createdOrder,
    bool clearError = false,
  }) {
    return CreateOrderState(
      isCreating: isCreating ?? this.isCreating,
      error: clearError ? null : error ?? this.error,
      createdOrder: createdOrder ?? this.createdOrder,
    );
  }
}

class CreateOrderNotifier extends StateNotifier<CreateOrderState> {
  final OrderRepository _repository;

  CreateOrderNotifier(this._repository) : super(const CreateOrderState());

  Future<bool> create(CreateOrderParams params) async {
    state = state.copyWith(isCreating: true, clearError: true);

    try {
      final order = await _repository.createOrder(params);
      if (!mounted) return true;
      state = state.copyWith(isCreating: false, createdOrder: order);
      return true;
    } on DioException catch (e) {
      if (!mounted) return false;
      state = state.copyWith(
        isCreating: false,
        error: e.response?.data.toString() ?? e.message,
      );
      return false;
    } catch (e) {
      if (!mounted) return false;
      state = state.copyWith(
        isCreating: false,
        error: e.toString().replaceFirst('Exception: ', ''),
      );
      return false;
    }
  }

  void reset() {
    state = const CreateOrderState();
  }
}

final createOrderProvider =
    StateNotifierProvider<CreateOrderNotifier, CreateOrderState>((ref) {
      ref.watch(isLoggedInProvider); // смена пользователя — данные с нуля
      return CreateOrderNotifier(ref.read(orderRepositoryProvider));
    });

// ─────────────────────────────────────────
// 5. Справочники для экрана подтверждения заказа
// (тип цены / договор / тип оплаты) — нужны только когда у контрагента
// или маршрута их больше одного, иначе OrderRepositoryImpl сам подставит
// значение по умолчанию
// ─────────────────────────────────────────

class OrderRefOption {
  final String id;
  final String title;
  final bool isDefault;

  const OrderRefOption({
    required this.id,
    required this.title,
    this.isDefault = false,
  });

  factory OrderRefOption.fromJson(Map<String, dynamic> json) {
    return OrderRefOption(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      isDefault: json['is_default'] as bool? ?? false,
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
}

// family по counterpartyId — у разных точек разные контрагенты и договоры
final orderCreationRefsProvider = FutureProvider.autoDispose
    .family<OrderCreationRefs, String>((ref, counterpartyId) async {
      final client = ref.read(apiClientProvider);

      final results = await Future.wait([
        client.dio.get(ApiConstants.routePriceTypes),
        client.dio.get(ApiConstants.routePaymentTypes),
        client.dio.get(
          ApiConstants.routeContracts,
          queryParameters: {'counterparty': counterpartyId},
        ),
      ]);

      List<OrderRefOption> parse(int index) => (results[index].data as List)
          .map((e) => OrderRefOption.fromJson(e as Map<String, dynamic>))
          .toList();

      return OrderCreationRefs(
        priceTypes: parse(0),
        paymentTypes: parse(1),
        contracts: parse(2),
      );
    });

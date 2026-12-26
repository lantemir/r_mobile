import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:r_mobile/src/core/network/api_client.dart';

import '../../../core/location/location_service.dart';
import '../../../core/network/api_constants.dart';
import '../../../features/auth/presentation/auth_providers.dart';
import 'package:uuid/uuid.dart';

import '../data/route_visit_model.dart';
import '../domain/route_visit.dart';
import '../../sync/domain/outbox_item.dart';
import '../../sync/presentation/outbox_providers.dart';

// Состояние визита на экране точки. Сам визит лежит в очереди отправки
// (outbox): начали — открытая запись, завершили — закрытая, и она уходит
// на сервер. Поэтому визит не теряется, если закрыть экран или приложение.
class VisitState {
  final bool isLoading;
  final String? error;
  final bool isSuccess;
  final String? visitId; // id созданного визита
  final DateTime? startedAt; // локальное время начала — для таймера на экране
  final bool isEnded;
  final DateTime? endedAt; // локальное время завершения — для отображения

  const VisitState({
    this.isLoading = false,
    this.error,
    this.isSuccess = false,
    this.visitId,
    this.startedAt,
    this.isEnded = false,
    this.endedAt,
  });

  // Сколько идёт (или шёл) визит — считаем по локальным меткам времени
  Duration? get elapsed {
    if (startedAt == null) return null;
    return (endedAt ?? DateTime.now()).difference(startedAt!);
  }

  VisitState copyWith({
    bool? isLoading,
    String? error,
    bool? isSuccess,
    String? visitId,
    DateTime? startedAt,
    bool? isEnded,
    DateTime? endedAt,
    bool clearError = false,
  }) {
    return VisitState(
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : error ?? this.error,
      isSuccess: isSuccess ?? this.isSuccess,
      visitId: visitId ?? this.visitId,
      startedAt: startedAt ?? this.startedAt,
      isEnded: isEnded ?? this.isEnded,
      endedAt: endedAt ?? this.endedAt,
    );
  }
}

class VisitNotifier extends StateNotifier<VisitState> {
  final Ref _ref;
  final String _outletId;

  // Пока не проверили, нет ли уже начатого визита, кнопка заблокирована
  VisitNotifier(this._ref, this._outletId)
    : super(const VisitState(isLoading: true)) {
    _restore();
  }

  OutboxNotifier get _outbox => _ref.read(outboxProvider.notifier);

  // Экран открыли заново — подхватываем визит, начатый в этой точке
  Future<void> _restore() async {
    try {
      final visit = await _outbox.openVisit();
      if (!mounted) return;
      state = visit == null || visit.payload['outlet'] != _outletId
          ? const VisitState()
          : VisitState(
              isSuccess: true,
              visitId: visit.id,
              startedAt: DateTime.parse(visit.payload['started'] as String),
            );
    } catch (e) {
      if (mounted) state = VisitState(error: _message(e));
    }
  }

  // Начать визит: сохраняем на телефон, интернет не нужен
  Future<bool> startVisit({
    required String outletName,
    required int plannedOrder,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);

    try {
      final other = await _outbox.openVisit();
      if (other != null) {
        throw Exception('Сначала завершите визит: ${other.title}');
      }

      // Без координат сервер визит не примет. Говорим об этом сразу, а не
      // после завершения, когда агент уже ушёл из точки
      final location = await _ref.read(locationServiceProvider).current();
      // Агент закрыл экран, пока искали координаты, — визит не начинаем
      if (!mounted) return false;

      final started = DateTime.now().toUtc();
      final id = const Uuid().v4();
      await _outbox.add(
        OutboxItem(
          id: id,
          type: OutboxType.visit,
          visitId: id,
          title: outletName,
          createdAt: started,
          isOpen: true,
          payload: {
            'id': id,
            'outlet': _outletId,
            'created': started.toIso8601String(),
            'started': started.toIso8601String(),
            // 'ended' добавит endVisit()
            'status': 'MERCHANDISING_ACCEPTED',
            'planned_order': plannedOrder,
            // GeoJSON формат — Django ожидает именно так
            'location': {
              'type': 'Point',
              // longitude первый!
              'coordinates': [location.longitude, location.latitude],
            },
          },
        ),
      );
      if (!mounted) return true;
      state = VisitState(isSuccess: true, visitId: id, startedAt: started);
      return true;
    } catch (e) {
      if (mounted) state = state.copyWith(isLoading: false, error: _message(e));
      return false;
    }
  }

  // Завершить визит: дописываем время окончания и отдаём в отправку.
  // Запись с тем же id заменяет открытую
  Future<void> endVisit() async {
    try {
      final visit = await _outbox.openVisit();
      if (!mounted) return;
      if (visit == null || visit.id != state.visitId) {
        throw Exception('Визит не найден на телефоне.');
      }

      // Часы могли перевести назад, а сервер не примет ended раньше started
      final now = DateTime.now().toUtc();
      final ended = now.isBefore(visit.createdAt) ? visit.createdAt : now;
      await _outbox.add(
        OutboxItem(
          id: visit.id,
          type: visit.type,
          visitId: visit.visitId,
          title: visit.title,
          createdAt: visit.createdAt,
          payload: {...visit.payload, 'ended': ended.toIso8601String()},
        ),
      );
      if (!mounted) return;
      state = state.copyWith(isEnded: true, endedAt: ended, clearError: true);
    } catch (e) {
      if (mounted) state = state.copyWith(error: _message(e));
    }
  }

  String _message(Object e) => e.toString().replaceFirst('Exception: ', '');
}

class OutletVisitsState {
  final bool isLoading;
  final String? error;
  final List<RouteVisit> visits;

  const OutletVisitsState({
    this.isLoading = false,
    this.error,
    this.visits = const [],
  });

  OutletVisitsState copyWith({
    bool? isLoading,
    String? error,
    List<RouteVisit>? visits,
  }) {
    return OutletVisitsState(
      isLoading: isLoading ?? this.isLoading,
      error: error ?? this.error,
      visits: visits ?? this.visits,
    );
  }
}

class OutletVisitsNotifier extends StateNotifier<OutletVisitsState> {
  final Ref _ref;
  final String outletId;

  OutletVisitsNotifier(this._ref, this.outletId)
    : super(const OutletVisitsState()) {
    loadVisits();
  }

  Future<void> loadVisits() async {
    state = state.copyWith(isLoading: true);
    try {
      final client = _ref.read(apiClientProvider);
      final response = await client.dio.get(ApiConstants.routeVisits);

      final visits = (response.data as List)
          .map((e) => RouteVisitModel.fromJson(e as Map<String, dynamic>))
          // Сервер отдаёт визиты всего маршрута — оставляем только эту точку
          .where((visit) => visit.outletId == outletId)
          .toList();

      state = state.copyWith(isLoading: false, visits: visits);
    } on DioException catch (e) {
      state = state.copyWith(isLoading: false, error: ApiClient.parseError(e));
    }
  }
}

// autoDispose + family — создаётся отдельно для каждой точки
final outletVisitsProvider = StateNotifierProvider.autoDispose
    .family<OutletVisitsNotifier, OutletVisitsState, String>(
      (ref, outletId) => OutletVisitsNotifier(ref, outletId),
    );

// family по id точки — визит показываем только в той точке, где он начат
final visitProvider = StateNotifierProvider.autoDispose
    .family<VisitNotifier, VisitState, String>(
      (ref, outletId) => VisitNotifier(ref, outletId),
    );

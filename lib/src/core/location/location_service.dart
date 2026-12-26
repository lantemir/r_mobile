import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

// Координаты телефона. Отдельный класс — чтобы в тестах подставить свой:
// настоящего GPS там нет
class LocationService {
  // GPS работает и без интернета, но дольше: без сети спутники ищутся
  // с нуля. Без ограничения кнопка крутилась бы бесконечно
  static const _timeout = Duration(seconds: 30);

  // Насколько старые координаты ещё годятся, если новых не дождались
  static const _maxAge = Duration(minutes: 5);

  // Возвращает координаты или Exception с понятным агенту текстом
  Future<({double latitude, double longitude})> current() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Включите геолокацию на телефоне.');
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      throw Exception('Разрешите приложению доступ к геолокации.');
    }

    final position = await _position();
    return (latitude: position.latitude, longitude: position.longitude);
  }

  Future<Position> _position() async {
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: _timeout,
        ),
      );
    } on TimeoutException {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && DateTime.now().difference(last.timestamp) < _maxAge) {
        return last;
      }
      throw Exception(
        'Не удалось определить координаты. Подойдите к окну или выйдите '
        'на улицу и попробуйте ещё раз.',
      );
    }
  }
}

final locationServiceProvider = Provider((ref) => LocationService());

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'src/app/router/app_router.dart';
import 'src/features/sync/presentation/outbox_providers.dart';

void main() async {
  // Нужно вызвать до любого async кода
  WidgetsFlutterBinding.ensureInitialized();

  // Инициализируем Hive — локальная БД для офлайн-кэша
  await Hive.initFlutter();

  runApp(
    // ProviderScope — корневой контейнер Riverpod
    // Все провайдеры живут внутри него
    const ProviderScope(child: RmtApp()),
  );
}

// ConsumerStatefulWidget — виджет, который умеет читать провайдеры
// и хранить своё состояние (здесь — слушателя жизни приложения)
class RmtApp extends ConsumerStatefulWidget {
  const RmtApp({super.key});

  @override
  ConsumerState<RmtApp> createState() => _RmtAppState();
}

class _RmtAppState extends ConsumerState<RmtApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Приложение развернули — пробуем отправить сразу, не дожидаясь таймера:
    // в свёрнутом приложении Android таймеры останавливает
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.read(outboxProvider.notifier).send(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Провайдеры ленивые: пока никто не слушает, очередь не создана и ничего
    // не отправляет. Слушаем здесь — она живёт, пока живёт приложение
    ref.listen(outboxProvider, (_, _) {});

    // Получаем роутер из провайдера
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'RMT',
      debugShowCheckedModeBanner: false,

      // Тема — цвет как у оригинала RMT (тёмно-синий)
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1A5276),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
          ),
        ),
      ),

      routerConfig: router,
    );
  }
}

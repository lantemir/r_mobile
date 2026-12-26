import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:r_mobile/src/features/sync/domain/outbox_sender.dart';
import 'package:r_mobile/src/features/sync/presentation/outbox_providers.dart';

import 'fakes.dart';

// testWidgets даёт управляемые часы: pump(30 с) не ждёт, а «перематывает»
void main() {
  testWidgets('паузы растут до 15 минут, после успеха — снова 30 секунд', (
    tester,
  ) async {
    final outbox = MemoryOutbox([visitDoc('v1')]);
    final sender = FakeSender({'v1': const SendPostponed('нет сети')});
    final notifier = OutboxNotifier(outbox, sender);
    await tester.pump();
    expect(sender.sent.length, 1); // сразу при запуске
    expect(notifier.state.error, 'нет сети');

    var attempts = 1;
    for (final seconds in [30, 60, 120, 240, 480, 900, 900]) {
      await tester.pump(Duration(seconds: seconds - 1));
      expect(sender.sent.length, attempts, reason: 'рано: $seconds');
      await tester.pump(const Duration(seconds: 1));
      expect(sender.sent.length, ++attempts, reason: 'пора: $seconds');
    }

    sender.results.clear(); // сеть появилась
    await notifier.send();
    expect(notifier.state.items, isEmpty);
    expect(notifier.state.error, null);

    sender.results['v2'] = const SendPostponed('нет сети');
    await notifier.add(visitDoc('v2'));
    await tester.pump();
    final before = sender.sent.length;
    await tester.pump(const Duration(seconds: 30));
    expect(sender.sent.length, before + 1);
    notifier.dispose();
  });

  testWidgets('документ, добавленный во время отправки, тоже уходит', (
    tester,
  ) async {
    final gate = Completer<void>();
    final sender = FakeSender()
      ..onSend = (item) async {
        if (item.id == 'v1') await gate.future;
      };
    final notifier = OutboxNotifier(MemoryOutbox([visitDoc('v1')]), sender);
    await tester.pump();

    await notifier.add(visitDoc('v2')); // не ждёт сеть
    expect(sender.sent, ['v1']);
    gate.complete();
    await tester.pump();

    expect(sender.sent, ['v1', 'v2']);
    expect(notifier.state.items, isEmpty);
    notifier.dispose();
  });

  testWidgets('отклонённый не повторяется сам, только через retry', (
    tester,
  ) async {
    final sender = FakeSender({'v1': const SendRejected('нет координат')});
    final notifier = OutboxNotifier(MemoryOutbox([visitDoc('v1')]), sender);
    await tester.pump();
    await tester.pump(const Duration(hours: 1));
    expect(sender.sent, ['v1']);
    expect(notifier.state.items.single.rejection, 'нет координат');

    sender.results.clear();
    await notifier.retry('v1');
    expect(sender.sent, ['v1', 'v1']);
    expect(notifier.state.items, isEmpty);
    notifier.dispose();
  });

  testWidgets('после выхода таймер не срабатывает', (tester) async {
    final sender = FakeSender({'v1': const SendPostponed('нет сети')});
    final notifier = OutboxNotifier(MemoryOutbox([visitDoc('v1')]), sender);
    await tester.pump();
    notifier.dispose();
    await tester.pump(const Duration(hours: 1));
    expect(sender.sent, ['v1']);
  });
}

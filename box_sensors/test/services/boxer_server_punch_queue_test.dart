import 'dart:async';

import 'package:box_sensors/services/boxer_server_punch_queue.dart';
import 'package:flutter_test/flutter_test.dart';

/// A stand-in for the Bluetooth queue: it sends in arrival order and each
/// write ends only when the test finishes it.
class FakeBluetooth {
  final List<String> waiting = [];
  final List<Completer<void>> writes = [];
  final List<String> sent = [];

  Future<void> write(String message) {
    waiting.add(message);
    final c = Completer<void>();
    writes.add(c);
    return c.future;
  }

  /// Finishes the oldest write.
  Future<void> finishOne() async {
    sent.add(waiting.removeAt(0));
    writes.removeAt(0).complete();
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('hands punches to Bluetooth one at a time, in order', () async {
    final bt = FakeBluetooth();
    final q = BoxerServerPunchQueue(bt.write);
    for (var i = 1; i <= 5; i++) {
      q.add('p$i');
    }
    await Future<void>.delayed(Duration.zero);
    expect(bt.waiting, ['p1']);
    expect(q.length, 4);

    while (bt.waiting.isNotEmpty) {
      expect(bt.waiting.length, 1); // never two at once
      await bt.finishOne();
    }
    expect(bt.sent, ['p1', 'p2', 'p3', 'p4', 'p5']);
    expect(q.length, 0);
  });

  test('a command sent directly waits behind at most one punch (#29)', () async {
    final bt = FakeBluetooth();
    final q = BoxerServerPunchQueue(bt.write);
    for (var i = 1; i <= 100; i++) {
      q.add('p$i');
    }
    await Future<void>.delayed(Duration.zero);
    unawaited(bt.write('Pause')); // a command goes straight to Bluetooth

    await bt.finishOne();
    await bt.finishOne();
    expect(bt.sent, ['p1', 'Pause']);
  });

  test('keeps going after an idle time and after a failed send', () async {
    var calls = 0;
    final sent = <String>[];
    final q = BoxerServerPunchQueue((m) async {
      calls++;
      if (m == 'bad') throw Exception('write failed');
      sent.add(m);
    });
    q.add('a');
    q.add('bad');
    q.add('b');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    q.add('c'); // after the queue went idle
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(calls, 4);
    expect(sent, ['a', 'b', 'c']);
    expect(q.length, 0);
  });
}

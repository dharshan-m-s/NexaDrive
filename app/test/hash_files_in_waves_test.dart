import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/android_folder_backup.dart';

Future<String?> Function() syncThrowingFactory() {
  throw StateError('sync boom');
}

void main() {
  test('maxConcurrent must be greater than zero', () async {
    final empty = <Future<String?> Function()>[];
    await expectLater(
      hashFilesInWaves(empty, maxConcurrent: 0),
      throwsArgumentError,
    );
    await expectLater(
      hashFilesInWaves(empty, maxConcurrent: -1),
      throwsArgumentError,
    );
  });

  test('a task factory that throws synchronously fails only that task',
      () async {
    final factories = <Future<String?> Function()>[
      syncThrowingFactory,
      () async => 'ok-1',
      () async => 'ok-2',
    ];
    final results = await hashFilesInWaves(factories, maxConcurrent: 2);
    expect(results[0], isNull);
    expect(results[1], 'ok-1');
    expect(results[2], 'ok-2');
  });

  test('a failed task does not block the other tasks in its wave', () async {
    final factories = <Future<String?> Function()>[
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        throw StateError('boom');
      },
      () async => 'ok-1',
      () async => 'ok-2',
    ];
    final results = await hashFilesInWaves(factories, maxConcurrent: 2);
    expect(results[0], isNull);
    expect(results[1], 'ok-1');
    expect(results[2], 'ok-2');
  });

  test('results keep their original order', () async {
    final factories = <Future<String?> Function()>[
      () async => 'a',
      () async => 'b',
      () async => 'c',
    ];
    final results = await hashFilesInWaves(factories);
    expect(results, ['a', 'b', 'c']);
  });

  test('normal concurrency of 1 never exceeds one in flight', () async {
    var active = 0;
    var peak = 0;
    final factories = List<Future<String?> Function()>.generate(4, (i) {
      return () async {
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        active--;
        return 'r-$i';
      };
    });
    final results = await hashFilesInWaves(factories, maxConcurrent: 1);
    expect(peak, lessThanOrEqualTo(1),
        reason: 'at most one task may be in flight');
    expect(results, ['r-0', 'r-1', 'r-2', 'r-3']);
  });

  test('maxConcurrent of 2 never exceeds two in flight', () async {
    var active = 0;
    var peak = 0;
    final factories = List<Future<String?> Function()>.generate(5, (i) {
      return () async {
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        active--;
        return 'r-$i';
      };
    });
    final results = await hashFilesInWaves(factories, maxConcurrent: 2);
    expect(peak, lessThanOrEqualTo(2),
        reason: 'at most two tasks may be in flight');
    expect(results, ['r-0', 'r-1', 'r-2', 'r-3', 'r-4']);
  });

  test('the default concurrency stays at two', () async {
    var active = 0;
    var peak = 0;
    final factories = List<Future<String?> Function()>.generate(5, (i) {
      return () async {
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        active--;
        return 'r-$i';
      };
    });
    final results = await hashFilesInWaves(factories);
    expect(peak, lessThanOrEqualTo(2),
        reason: 'the default limit is maxConcurrentHash (2)');
    expect(results, ['r-0', 'r-1', 'r-2', 'r-3', 'r-4']);
  });
}

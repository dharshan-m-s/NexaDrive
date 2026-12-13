import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/android_folder_backup.dart';

void main() {
  test('hashFilesInWaves never exceeds two concurrent tasks', () async {
    var active = 0;
    var peak = 0;
    final factories = List<Future<String?> Function()>.generate(6, (i) {
      return () async {
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        active--;
        return 'hash-$i';
      };
    });
    final results = await hashFilesInWaves(factories);
    expect(peak, lessThanOrEqualTo(2),
        reason: 'at most two hash operations may be in flight');
    expect(results, ['hash-0', 'hash-1', 'hash-2', 'hash-3', 'hash-4', 'hash-5']);
  });

  test('a failed task does not block the other tasks in its wave', () async {
    final factories = <Future<String?> Function()>[
      () async {
        throw StateError('boom');
      },
      () async => 'ok-1',
    ];
    final results = await hashFilesInWaves(factories);
    expect(results[0], isNull);
    expect(results[1], 'ok-1');
  });
}

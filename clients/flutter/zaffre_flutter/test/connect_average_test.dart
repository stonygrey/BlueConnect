// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import 'package:flutter_test/flutter_test.dart';
import 'package:zaffre_flutter/domain/soak_loop.dart';

void main() {
  // A run of three cycles in which cycle 2 failed before its connection was
  // made. The loop adds no time for cycle 2, so the average is the mean of
  // cycles 1 and 3. An average weighted by the number of cycles gives
  // (100 × 2 + 200) / 3, about 133.3 ms.
  test('a connect after a failed cycle is averaged over the connects only', () {
    final average = const ConnectAverage().add(100).add(200);

    expect(average.count, 2);
    expect(average.averageMs, 150);
  });
}

// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'package:material_color_utilities/quantize/src/java_random.dart';
import 'package:test/test.dart';

void main() {
  test('JavaRandom gives the same values as java.util.Random', () {
    // Values from `new java.util.Random(0x42688).nextInt(bound)`, called in
    // this order. 16, 128 and 0x40000000 use the power-of-2 path, and the
    // first value for 0x50000001 is rejected.
    final random = JavaRandom(0x42688);
    final bounds = [
      128,
      7,
      1,
      1000,
      16,
      3,
      0x40000000,
      0x50000001,
      0x7fffffff,
      100,
    ];
    expect([
      for (final bound in bounds) random.nextInt(bound),
    ], equals([49, 1, 0, 565, 1, 0, 768225435, 160720855, 211423838, 61]));
  });

  test('JavaRandom with a negative seed', () {
    // Values from `new java.util.Random(-5)`.
    final random = JavaRandom(-5);
    expect(random.nextInt(1000), equals(411));
    expect(random.nextInt(64), equals(23));
  });
}

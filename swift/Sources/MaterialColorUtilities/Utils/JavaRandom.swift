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

/// A port of the linear congruential generator in `java.util.Random`.
///
/// For the same seed, `nextInt(_:)` returns the same sequence as `java.util.Random.nextInt(int)`,
/// so the quantizers give the same results as the Java library.
struct JavaRandom {
  private static let multiplier: UInt64 = 0x5_DEEC_E66D
  private static let addend: UInt64 = 0xB
  private static let mask: UInt64 = (1 << 48) - 1

  private var seed: UInt64

  init(_ seed: Int64) {
    self.seed = (UInt64(bitPattern: seed) ^ JavaRandom.multiplier) & JavaRandom.mask
  }

  /// Returns the next `bits` random bits, as `java.util.Random.next(int)`.
  private mutating func next(_ bits: Int) -> Int32 {
    seed = (seed &* JavaRandom.multiplier &+ JavaRandom.addend) & JavaRandom.mask
    return Int32(truncatingIfNeeded: Int64(bitPattern: seed) >> (48 - bits))
  }

  /// Returns a random value in `0..<bound`, as `java.util.Random.nextInt(int)`.
  mutating func nextInt(_ bound: Int) -> Int {
    precondition(bound > 0 && bound <= Int(Int32.max), "bound must be in 1...Int32.max")
    let bound32 = Int32(bound)
    var r = next(31)
    let m = bound32 &- 1
    if (bound32 & m) == 0 {
      // The bound is a power of 2.
      return Int((Int64(bound32) &* Int64(r)) >> 31)
    }
    var u = r
    r = u % bound32
    // Rejects values that would make the result biased. The sum overflows Int32 exactly as in
    // Java.
    while u &- r &+ m < 0 {
      u = next(31)
      r = u % bound32
    }
    return Int(r)
  }
}

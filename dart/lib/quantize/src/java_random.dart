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

/// A deterministic random number generator that gives the same values as
/// `java.util.Random`, so that quantizers give the same results as the Java
/// and Kotlin libraries.
///
/// The 48-bit seed is kept as two 24-bit words, so that all intermediate
/// values stay exact when ints are IEEE-754 doubles (Dart for the web).
final class JavaRandom {
  static const _wordSize = 0x1000000; // 2^24
  static const _multiplierLo = 0xece66d; // Low 24 bits of 0x5DEECE66D.
  static const _multiplierHi = 0x5de; // High bits of 0x5DEECE66D.
  static const _addend = 0xb;

  int _lo;
  int _hi;

  /// Creates a generator with the same initial state as
  /// `new java.util.Random(seed)`. Only the low 48 bits of [seed] are used.
  JavaRandom(int seed)
    : _lo = (seed % _wordSize) ^ _multiplierLo,
      _hi = ((seed % (_wordSize * _wordSize)) ~/ _wordSize) ^ _multiplierHi;

  /// Returns the next [bits] random bits, as `java.util.Random.next(bits)`
  /// does, for 24 <= [bits] <= 31.
  int _next(int bits) {
    final loProduct = _lo * _multiplierLo + _addend;
    final carry = loProduct ~/ _wordSize;
    final hiProduct = _hi * _multiplierLo + _lo * _multiplierHi + carry;
    _lo = loProduct % _wordSize;
    _hi = hiProduct % _wordSize;
    // (seed >>> (48 - bits)), with seed = _hi * 2^24 + _lo.
    final shift = 48 - bits;
    return (_hi << (24 - shift)) | (_lo >> shift);
  }

  /// Returns a random int in [0, bound), as `java.util.Random.nextInt(bound)`
  /// does. [bound] must be positive.
  int nextInt(int bound) {
    if (bound <= 0) {
      throw ArgumentError.value(bound, 'bound', 'must be positive');
    }
    if ((bound & -bound) == bound) {
      // bound is a power of 2: (int) ((bound * (long) next(31)) >> 31).
      return _next(31) >> (32 - bound.bitLength);
    }
    int bits;
    int value;
    do {
      bits = _next(31);
      value = bits % bound;
      // Java rejects the value when `bits - value + (bound - 1)` overflows an
      // int.
    } while (bits - value + (bound - 1) >= 0x80000000);
    return value;
  }
}

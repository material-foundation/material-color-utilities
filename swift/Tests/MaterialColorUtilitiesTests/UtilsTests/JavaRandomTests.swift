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

import XCTest

@testable import MaterialColorUtilities

/// The expected values come from `new java.util.Random(0x42688).nextInt(bound)` in Java.
final class JavaRandomTests: XCTestCase {
  private func sequence(_ bound: Int, _ count: Int) -> [Int] {
    var random = JavaRandom(0x42688)
    return (0..<count).map { _ in random.nextInt(bound) }
  }

  func testNextIntMatchesJava() {
    XCTAssertEqual(sequence(5, 10), [1, 3, 0, 0, 1, 1, 0, 4, 0, 3])
    XCTAssertEqual(sequence(7, 10), [5, 1, 1, 2, 0, 1, 3, 4, 1, 3])
  }

  func testNextIntPowerOfTwoMatchesJava() {
    XCTAssertEqual(sequence(16, 10), [6, 13, 4, 10, 1, 3, 11, 13, 1, 1])
    XCTAssertEqual(sequence(128, 10), [49, 111, 34, 84, 13, 30, 91, 105, 9, 12])
  }

  func testNextIntRejectionMatchesJava() {
    // With this bound, Java rejects the 2nd, 7th, 8th, and 11th values of next(31): 1878243718,
    // 1536450870, 1776571969, and 1984492161.
    XCTAssertEqual(
      sequence(1_500_000_000, 8),
      [
        831_207_361, 578_346_560, 1_419_484_565, 219_686_341, 508_700_151, 160_720_855, 211_423_838,
        408_571_296,
      ])
  }
}

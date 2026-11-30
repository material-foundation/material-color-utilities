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

final class QuantizeMapTests: XCTestCase {
  func testKeepsFirstOccurrenceOrder() {
    let result = QuantizerMap().quantize(
      [0xff00_00ff, 0xffff_0000, 0xff00_00ff, 0xff00_ff00, 0xffff_0000, 0xff00_00ff], 128)

    XCTAssertEqual(
      result.orderedColorToCount.map { $0.color }, [0xff00_00ff, 0xffff_0000, 0xff00_ff00])
    XCTAssertEqual(result.orderedColorToCount.map { $0.count }, [3, 2, 1])
    XCTAssertEqual(result.colorToCount, [0xff00_00ff: 3, 0xffff_0000: 2, 0xff00_ff00: 1])
  }

  func testCountsPixelsThatAreNotOpaque() {
    // As in the Java library, transparent pixels and color 0 are counted.
    let result = QuantizerMap().quantize([0x0000_0000, 0x80ff_0000, 0x0000_0000], 128)

    XCTAssertEqual(result.orderedColorToCount.map { $0.color }, [0x0000_0000, 0x80ff_0000])
    XCTAssertEqual(result.orderedColorToCount.map { $0.count }, [2, 1])
  }

  func testResultFromOrderedEntriesActsLikeLinkedHashMap() {
    let result = QuantizerResult(orderedColorToCount: [
      (color: 3, count: 30), (color: 1, count: 10), (color: 3, count: 31),
    ])

    XCTAssertEqual(result.orderedColorToCount.map { $0.color }, [3, 1])
    XCTAssertEqual(result.orderedColorToCount.map { $0.count }, [31, 10])
    XCTAssertEqual(result.colorToCount, [3: 31, 1: 10])
  }

  func testResultFromDictionaryIsSortedByUnsignedArgb() {
    let result = QuantizerResult([0xff00_0000: 1, 0x0000_0001: 2, 0x80ff_ffff: 3])

    XCTAssertEqual(
      result.orderedColorToCount.map { $0.color }, [0x0000_0001, 0x80ff_ffff, 0xff00_0000])
  }
}

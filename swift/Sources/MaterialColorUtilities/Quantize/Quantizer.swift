// Copyright 2023 Google LLC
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

protocol Quantizer {
  func quantize(_ pixels: [Int], _ maxColors: Int, returnInputPixelToClusterPixel: Bool)
    -> QuantizerResult
}

public class QuantizerResult {
  /// Map with keys of colors in ARGB format, values of how many of the input pixels belong to the
  /// color.
  ///
  /// A `Dictionary` has no stable iteration order. To get the colors in a deterministic order, use
  /// `orderedColorToCount`.
  public let colorToCount: [Int: Int]

  /// The same colors and counts as `colorToCount`, without duplicate colors, in the order that the
  /// quantizer created them.
  ///
  /// The quantizers create the colors in the same order as the insertion order of the result map in
  /// the Java library, so this order is the same on all platforms.
  public let orderedColorToCount: [(color: Int, count: Int)]

  public let inputPixelToClusterPixel: [Int: Int]

  /// Creates a result from an unordered map. `orderedColorToCount` is sorted by unsigned ARGB
  /// value.
  public init(_ colorToCount: [Int: Int], inputPixelToClusterPixel: [Int: Int] = [:]) {
    self.colorToCount = colorToCount
    self.orderedColorToCount = colorToCount.map { (color: $0.key, count: $0.value) }
      .sorted { UInt32(truncatingIfNeeded: $0.color) < UInt32(truncatingIfNeeded: $1.color) }
    self.inputPixelToClusterPixel = inputPixelToClusterPixel
  }

  /// Creates a result with colors in a given order.
  ///
  /// If a color occurs more than once, it keeps the position of its first occurrence and the count
  /// of its last occurrence, as when the entries are put into a Java `LinkedHashMap`.
  public init(
    orderedColorToCount: [(color: Int, count: Int)], inputPixelToClusterPixel: [Int: Int] = [:]
  ) {
    var colorToCount: [Int: Int] = [:]
    var ordered: [(color: Int, count: Int)] = []
    var positions: [Int: Int] = [:]
    for entry in orderedColorToCount {
      if let position = positions[entry.color] {
        ordered[position].count = entry.count
      } else {
        positions[entry.color] = ordered.count
        ordered.append(entry)
      }
      colorToCount[entry.color] = entry.count
    }
    self.colorToCount = colorToCount
    self.orderedColorToCount = ordered
    self.inputPixelToClusterPixel = inputPixelToClusterPixel
  }
}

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

/// Creates a map of each distinct color to its count. The colors are in the order of their first
/// occurrence in the input, as in the Java library. All pixels are counted, including pixels that
/// are not opaque.
public class QuantizerMap: Quantizer {
  public init() {}

  public func quantize(
    _ pixels: [Int], _ maxColors: Int, returnInputPixelToClusterPixel: Bool = false
  )
    -> QuantizerResult
  {
    let pixelCounts = PixelCounts(pixels)
    return QuantizerResult(
      orderedColorToCount: zip(pixelCounts.colors, pixelCounts.counts).map {
        (color: $0, count: $1)
      })
  }
}

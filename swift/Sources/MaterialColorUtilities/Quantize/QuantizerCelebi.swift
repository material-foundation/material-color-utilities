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

import Foundation

public class QuantizerCelebi: Quantizer {
  public init() {}
  public func quantize(
    _ pixels: [Int], _ maxColors: Int, returnInputPixelToClusterPixel: Bool = false
  )
    -> QuantizerResult
  {
    let wu = QuantizerWu()
    let wuResult = wu.quantize(pixels, maxColors)
    // The distinct Wu colors, in the order that Wu created them, as in the Java library.
    let wuClusters = wuResult.orderedColorToCount.map { $0.color }
    let wsmeansResult = QuantizerWsmeans.quantize(
      pixels,
      maxColors,
      startingClusters: wuClusters,
      pointProvider: PointProviderLab(),
      returnInputPixelToClusterPixel: returnInputPixelToClusterPixel
    )
    return wsmeansResult
  }
}

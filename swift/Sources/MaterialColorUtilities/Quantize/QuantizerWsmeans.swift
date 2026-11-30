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

/// The distance from one cluster to another cluster, as the `Distance` class in the Java library.
///
/// This is a class, so that the quantizer can sort the rows of the distance matrix and then write
/// to the same objects by position, exactly as the Java library does.
final class DistanceAndIndex {
  var distance: Double
  var index: Int

  init(_ distance: Double, _ index: Int) {
    self.distance = distance
    self.index = index
  }
}

/// An image quantizer that improves on the speed of a standard K-Means algorithm by implementing
/// several optimizations, including deduping identical pixels and a triangle inequality rule that
/// reduces the number of comparisons needed to identify which cluster a point should be moved to.
///
/// Wsmeans stands for Weighted Square Means.
///
/// This algorithm was designed by M. Emre Celebi, and was found in their 2011 paper, Improving
/// the Performance of K-Means for Color Quantization. https://arxiv.org/abs/1101.0395
///
/// For the same input, the result (colors, counts, and their order) is the same as in the Java
/// library.
public class QuantizerWsmeans {
  static let minMovementDistance: Double = 3.0

  /// Reduces the number of colors needed to represent the input, minimizing the difference between
  /// the original image and the recolored image.
  ///
  /// - Parameters:
  ///   - inputPixels: Colors in ARGB format.
  ///   - maxColors: The number of colors to divide the image into. A lower number of colors may be
  ///     returned.
  ///   - startingClusters: The initial state of the quantizer, for example the result of Wu
  ///     quantization. If it is not empty, at most `startingClusters.count` colors are returned.
  ///     If it is empty, the initial clusters are distinct input colors that are selected with a
  ///     seeded random number generator, so the result is reproducible. (The Java library
  ///     requires starting clusters.)
  ///   - pointProvider: Converts colors to and from the space where the distance is measured.
  ///   - maxIterations: The maximum number of k-means iterations. The Java library uses 10.
  ///   - returnInputPixelToClusterPixel: Whether to also return the cluster color for each input
  ///     color.
  /// - Returns: The colors and the count of input pixels that belong to each color, in the order of
  ///   the clusters.
  public static func quantize(
    _ inputPixels: [Int],
    _ maxColors: Int,
    startingClusters: [Int] = [],
    pointProvider: PointProvider = PointProviderLab(),
    maxIterations: Int = 10,
    returnInputPixelToClusterPixel: Bool = false
  ) -> QuantizerResult {
    if pointProvider is PointProviderLab {
      return quantizeLab(
        inputPixels, maxColors, startingClusters: startingClusters, maxIterations: maxIterations,
        returnInputPixelToClusterPixel: returnInputPixelToClusterPixel)
    }
    // Uses a seeded random number generator to ensure consistent results.
    var random = JavaRandom(0x42688)

    var pixelToCount: [Int: Int] = [:]
    var points: [[Double]] = []
    var pixels: [Int] = []
    var pointCount = 0
    for inputPixel in inputPixels {
      if let pixelCount = pixelToCount[inputPixel] {
        pixelToCount[inputPixel] = pixelCount + 1
      } else {
        points.append(pointProvider.fromInt(inputPixel))
        pixels.append(inputPixel)
        pointCount += 1
        pixelToCount[inputPixel] = 1
      }
    }

    var counts = [Int](repeating: 0, count: pointCount)
    for i in 0..<pointCount {
      counts[i] = pixelToCount[pixels[i]]!
    }

    var clusterCount = min(maxColors, pointCount)
    if !startingClusters.isEmpty {
      clusterCount = min(clusterCount, startingClusters.count)
    }

    var clusters = startingClusters.prefix(clusterCount).map { pointProvider.fromInt($0) }
    let additionalClustersNeeded = clusterCount - clusters.count
    if additionalClustersNeeded > 0 {
      // Only when there are no starting clusters. Uses distinct input colors as the initial
      // clusters. Random centroids tend to be far from all pixels and stay empty. A separate
      // generator keeps the initial cluster indices below the same as in the Java library.
      var clusterRandom = JavaRandom(0x42688)
      var indices: [Int] = []
      var used = Set<Int>()
      for _ in 0..<additionalClustersNeeded {
        var index = clusterRandom.nextInt(points.count)
        while used.contains(index) {
          index = clusterRandom.nextInt(points.count)
        }
        used.insert(index)
        indices.append(index)
      }
      for index in indices {
        clusters.append(points[index])
      }
    }

    var clusterIndices = [Int](repeating: 0, count: pointCount)
    for i in 0..<pointCount {
      clusterIndices[i] = random.nextInt(clusterCount)
    }

    var distanceToIndexMatrix: [[DistanceAndIndex]] = (0..<clusterCount).map { _ in
      (0..<clusterCount).map { _ in DistanceAndIndex(-1, -1) }
    }

    var pixelCountSums = [Int](repeating: 0, count: clusterCount)
    for iteration in 0..<maxIterations {
      for i in 0..<clusterCount {
        for j in (i + 1)..<clusterCount {
          let distance = pointProvider.distance(clusters[i], clusters[j])
          distanceToIndexMatrix[j][i].distance = distance
          distanceToIndexMatrix[j][i].index = i
          distanceToIndexMatrix[i][j].distance = distance
          distanceToIndexMatrix[i][j].index = j
        }
        // A stable sort by distance, as Arrays.sort in Java.
        distanceToIndexMatrix[i].sort { $0.distance < $1.distance }
      }

      var pointsMoved = 0
      for i in 0..<pointCount {
        let point = points[i]
        let previousClusterIndex = clusterIndices[i]
        let previousCluster = clusters[previousClusterIndex]
        let previousDistance = pointProvider.distance(point, previousCluster)

        var minimumDistance = previousDistance
        var newClusterIndex = -1
        for j in 0..<clusterCount {
          if distanceToIndexMatrix[previousClusterIndex][j].distance >= 4 * previousDistance {
            continue
          }
          let distance = pointProvider.distance(point, clusters[j])
          if distance < minimumDistance {
            minimumDistance = distance
            newClusterIndex = j
          }
        }
        if newClusterIndex != -1 {
          let distanceChange = abs(minimumDistance.squareRoot() - previousDistance.squareRoot())
          if distanceChange > minMovementDistance {
            pointsMoved += 1
            clusterIndices[i] = newClusterIndex
          }
        }
      }

      if pointsMoved == 0 && iteration != 0 {
        break
      }

      var componentASums = [Double](repeating: 0, count: clusterCount)
      var componentBSums = [Double](repeating: 0, count: clusterCount)
      var componentCSums = [Double](repeating: 0, count: clusterCount)
      for i in 0..<clusterCount {
        pixelCountSums[i] = 0
      }
      for i in 0..<pointCount {
        let clusterIndex = clusterIndices[i]
        let point = points[i]
        let count = counts[i]
        pixelCountSums[clusterIndex] += count
        componentASums[clusterIndex] += (point[0] * Double(count))
        componentBSums[clusterIndex] += (point[1] * Double(count))
        componentCSums[clusterIndex] += (point[2] * Double(count))
      }

      for i in 0..<clusterCount {
        let count = pixelCountSums[i]
        if count == 0 {
          clusters[i] = [0, 0, 0]
          continue
        }
        let a = componentASums[i] / Double(count)
        let b = componentBSums[i] / Double(count)
        let c = componentCSums[i] / Double(count)
        clusters[i] = [a, b, c]
      }
    }

    var argbToPopulation: [(color: Int, count: Int)] = []
    var createdColors = Set<Int>()
    for i in 0..<clusterCount {
      let count = pixelCountSums[i]
      if count == 0 {
        continue
      }

      let possibleNewCluster = pointProvider.toInt(clusters[i])
      if createdColors.contains(possibleNewCluster) {
        continue
      }

      createdColors.insert(possibleNewCluster)
      argbToPopulation.append((color: possibleNewCluster, count: count))
    }

    var inputPixelToClusterPixel: [Int: Int] = [:]
    if returnInputPixelToClusterPixel {
      for i in 0..<pixels.count {
        let inputPixel = pixels[i]
        let clusterIndex = clusterIndices[i]
        let cluster = clusters[clusterIndex]
        let clusterPixel = pointProvider.toInt(cluster)
        inputPixelToClusterPixel[inputPixel] = clusterPixel
      }
    }

    return QuantizerResult(
      orderedColorToCount: argbToPopulation, inputPixelToClusterPixel: inputPixelToClusterPixel)
  }

  /// The same as `quantize` with a `PointProviderLab`, with identical results, but faster.
  ///
  /// The steps, the order of the arithmetic, and the random numbers are the same as in `quantize`.
  /// Only the way the data is stored and walked through is different:
  ///
  /// * The colors are counted in `PixelCounts` instead of a `Dictionary`.
  /// * The points and the clusters are in flat arrays of L*a*b* triples, and the distances are
  ///   computed inline instead of with `PointProvider` calls.
  /// * Each row of the distance matrix is a flat array of distances that is sorted in place. Only
  ///   the sorted distances are read, never which clusters they belong to, as in `quantize`.
  /// * The search for a closer cluster stops at the first distance in the sorted row that is too
  ///   large, because all the later distances are too large as well.
  private static func quantizeLab(
    _ inputPixels: [Int],
    _ maxColors: Int,
    startingClusters: [Int],
    maxIterations: Int,
    returnInputPixelToClusterPixel: Bool
  ) -> QuantizerResult {
    // Uses a seeded random number generator to ensure consistent results.
    var random = JavaRandom(0x42688)

    let pixelCounts = PixelCounts(inputPixels)
    let pixels = pixelCounts.colors
    let counts = pixelCounts.counts
    let pointCount = pixels.count
    var points = [Double](repeating: 0, count: pointCount * 3)
    for i in 0..<pointCount {
      PointProviderLab.labFromArgb(pixels[i], into: &points, at: i * 3)
    }

    var clusterCount = min(maxColors, pointCount)
    if !startingClusters.isEmpty {
      clusterCount = min(clusterCount, startingClusters.count)
    }

    // `prefix` stops with a precondition failure if `clusterCount` is negative, as in `quantize`.
    let initialClusters = startingClusters.prefix(clusterCount)
    var clusters = [Double](repeating: 0, count: clusterCount * 3)
    for (i, argb) in initialClusters.enumerated() {
      PointProviderLab.labFromArgb(argb, into: &clusters, at: i * 3)
    }
    let additionalClustersNeeded = clusterCount - initialClusters.count
    if additionalClustersNeeded > 0 {
      // Only when there are no starting clusters, as in `quantize`.
      var clusterRandom = JavaRandom(0x42688)
      var indices: [Int] = []
      var used = Set<Int>()
      for _ in 0..<additionalClustersNeeded {
        var index = clusterRandom.nextInt(pointCount)
        while used.contains(index) {
          index = clusterRandom.nextInt(pointCount)
        }
        used.insert(index)
        indices.append(index)
      }
      for (i, index) in indices.enumerated() {
        let cluster = (initialClusters.count + i) * 3
        clusters[cluster] = points[index * 3]
        clusters[cluster + 1] = points[index * 3 + 1]
        clusters[cluster + 2] = points[index * 3 + 2]
      }
    }

    // Stops with a precondition failure if `clusterCount` is 0 and there are pixels, as in
    // `quantize`.
    var clusterIndices = [Int](repeating: 0, count: pointCount)
    for i in 0..<pointCount {
      clusterIndices[i] = random.nextInt(clusterCount)
    }

    // Row `i` holds the distances from cluster `i` to all clusters, sorted. Each iteration writes
    // the new distances by position into the rows sorted in the previous iteration, and position
    // `i` of row `i` keeps its previous value, as in `quantize`.
    var distanceMatrix = [Double](repeating: -1, count: clusterCount * clusterCount)

    var pixelCountSums = [Int](repeating: 0, count: clusterCount)
    var componentASums = [Double](repeating: 0, count: clusterCount)
    var componentBSums = [Double](repeating: 0, count: clusterCount)
    var componentCSums = [Double](repeating: 0, count: clusterCount)
    for iteration in 0..<maxIterations {
      for i in 0..<clusterCount {
        let iL = clusters[i * 3]
        let iA = clusters[i * 3 + 1]
        let iB = clusters[i * 3 + 2]
        for j in (i + 1)..<clusterCount {
          let dL = iL - clusters[j * 3]
          let dA = iA - clusters[j * 3 + 1]
          let dB = iB - clusters[j * 3 + 2]
          let distance = dL * dL + dA * dA + dB * dB
          distanceMatrix[j * clusterCount + i] = distance
          distanceMatrix[i * clusterCount + j] = distance
        }
        // The distances are never NaN, so the values are in the same order as after the sort of
        // `DistanceAndIndex` objects in `quantize`.
        distanceMatrix[(i * clusterCount)..<((i + 1) * clusterCount)].sort()
      }

      var pointsMoved = 0
      for i in 0..<pointCount {
        let pointL = points[i * 3]
        let pointA = points[i * 3 + 1]
        let pointB = points[i * 3 + 2]
        let previousClusterIndex = clusterIndices[i]
        let previousL = pointL - clusters[previousClusterIndex * 3]
        let previousA = pointA - clusters[previousClusterIndex * 3 + 1]
        let previousB = pointB - clusters[previousClusterIndex * 3 + 2]
        let previousDistance = previousL * previousL + previousA * previousA + previousB * previousB

        var minimumDistance = previousDistance
        var newClusterIndex = -1
        let rowStart = previousClusterIndex * clusterCount
        let maximumDistance = 4 * previousDistance
        for j in 0..<clusterCount {
          // The row is sorted, so the rest of the row is too far as well.
          if distanceMatrix[rowStart + j] >= maximumDistance {
            break
          }
          let dL = pointL - clusters[j * 3]
          let dA = pointA - clusters[j * 3 + 1]
          let dB = pointB - clusters[j * 3 + 2]
          let distance = dL * dL + dA * dA + dB * dB
          if distance < minimumDistance {
            minimumDistance = distance
            newClusterIndex = j
          }
        }
        if newClusterIndex != -1 {
          let distanceChange = abs(minimumDistance.squareRoot() - previousDistance.squareRoot())
          if distanceChange > minMovementDistance {
            pointsMoved += 1
            clusterIndices[i] = newClusterIndex
          }
        }
      }

      if pointsMoved == 0 && iteration != 0 {
        break
      }

      for i in 0..<clusterCount {
        pixelCountSums[i] = 0
        componentASums[i] = 0
        componentBSums[i] = 0
        componentCSums[i] = 0
      }
      for i in 0..<pointCount {
        let clusterIndex = clusterIndices[i]
        let count = counts[i]
        pixelCountSums[clusterIndex] += count
        componentASums[clusterIndex] += (points[i * 3] * Double(count))
        componentBSums[clusterIndex] += (points[i * 3 + 1] * Double(count))
        componentCSums[clusterIndex] += (points[i * 3 + 2] * Double(count))
      }

      for i in 0..<clusterCount {
        let count = pixelCountSums[i]
        if count == 0 {
          clusters[i * 3] = 0
          clusters[i * 3 + 1] = 0
          clusters[i * 3 + 2] = 0
          continue
        }
        clusters[i * 3] = componentASums[i] / Double(count)
        clusters[i * 3 + 1] = componentBSums[i] / Double(count)
        clusters[i * 3 + 2] = componentCSums[i] / Double(count)
      }
    }

    var argbToPopulation: [(color: Int, count: Int)] = []
    var createdColors = Set<Int>()
    for i in 0..<clusterCount {
      let count = pixelCountSums[i]
      if count == 0 {
        continue
      }

      let possibleNewCluster = ColorUtils.argbFromLab(
        clusters[i * 3], clusters[i * 3 + 1], clusters[i * 3 + 2])
      if createdColors.contains(possibleNewCluster) {
        continue
      }

      createdColors.insert(possibleNewCluster)
      argbToPopulation.append((color: possibleNewCluster, count: count))
    }

    var inputPixelToClusterPixel: [Int: Int] = [:]
    if returnInputPixelToClusterPixel {
      for i in 0..<pointCount {
        let cluster = clusterIndices[i] * 3
        inputPixelToClusterPixel[pixels[i]] = ColorUtils.argbFromLab(
          clusters[cluster], clusters[cluster + 1], clusters[cluster + 2])
      }
    }

    return QuantizerResult(
      orderedColorToCount: argbToPopulation, inputPixelToClusterPixel: inputPixelToClusterPixel)
  }
}

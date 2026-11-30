/*
 * Copyright 2022 Google LLC
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

#include "cpp/quantize/wsmeans.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <map>
#include <utility>
#include <vector>

#include "absl/container/flat_hash_map.h"
#include "cpp/quantize/lab.h"
#include "cpp/utils/utils.h"

constexpr int kMaxIterations = 10;
constexpr double kMinMovementDistance = 3.0;

namespace material_color_utilities {

namespace {

// A port of java.util.Random, so that the initial cluster assignment, and
// therefore the result, is the same as in the Java library.
class JavaRandom {
 public:
  explicit JavaRandom(int64_t seed)
      : seed_((static_cast<uint64_t>(seed) ^ kMultiplier) & kMask) {}

  // Returns a value in [0, bound), as java.util.Random.nextInt(int bound).
  // `bound` must be positive.
  int32_t NextInt(int32_t bound) {
    int32_t r = Next(31);
    int32_t m = bound - 1;
    if ((bound & m) == 0) {
      return static_cast<int32_t>((bound * static_cast<int64_t>(r)) >> 31);
    }
    for (int32_t u = r;
         static_cast<int32_t>(static_cast<uint32_t>(u) -
                              static_cast<uint32_t>(r = u % bound) +
                              static_cast<uint32_t>(m)) < 0;
         u = Next(31)) {
    }
    return r;
  }

 private:
  static constexpr uint64_t kMultiplier = 0x5DEECE66DULL;
  static constexpr uint64_t kAddend = 0xBULL;
  static constexpr uint64_t kMask = (1ULL << 48) - 1;

  int32_t Next(int bits) {
    seed_ = (seed_ * kMultiplier + kAddend) & kMask;
    return static_cast<int32_t>(seed_ >> (48 - bits));
  }

  uint64_t seed_;
};

}  // namespace

QuantizerResult QuantizeWsmeans(const std::vector<Argb>& input_pixels,
                                const std::vector<Argb>& starting_clusters,
                                uint16_t max_colors) {
  if (max_colors == 0 || input_pixels.empty()) {
    return QuantizerResult();
  }

  if (max_colors > 256) {
    // If colors is outside the range, just set it the max.
    max_colors = 256;
  }

  // Uses a seeded random number generator to ensure consistent results.
  JavaRandom random(0x42688);

  // The distinct colors, in the order that they first appear, with their Lab
  // points and counts. The map gives the index of each color in `pixels`.
  absl::flat_hash_map<Argb, int> pixel_to_index;
  std::vector<Argb> pixels;
  pixels.reserve(input_pixels.size());
  std::vector<Lab> points;
  points.reserve(input_pixels.size());
  std::vector<int> counts;
  for (Argb pixel : input_pixels) {
    auto [it, inserted] =
        pixel_to_index.try_emplace(pixel, static_cast<int>(pixels.size()));
    if (inserted) {
      pixels.push_back(pixel);
      points.push_back(LabFromInt(pixel));
      counts.push_back(1);
    } else {
      counts[it->second]++;
    }
  }
  int point_count = points.size();

  // As in the Java library, no clusters are made up: the number of clusters is
  // limited by the number of starting clusters.
  int cluster_count = std::min(static_cast<int>(max_colors), point_count);
  cluster_count =
      std::min(cluster_count, static_cast<int>(starting_clusters.size()));
  if (cluster_count == 0) {
    return QuantizerResult();
  }

  std::vector<Lab> clusters;
  clusters.reserve(cluster_count);
  for (int i = 0; i < cluster_count; i++) {
    clusters.push_back(LabFromInt(starting_clusters[i]));
  }

  std::vector<int> cluster_indices(point_count);
  for (int i = 0; i < point_count; i++) {
    cluster_indices[i] = random.NextInt(cluster_count);
  }

  // The distances between clusters, one row per cluster, in a flat array. As
  // in the Java library, each row is sorted in place, and the diagonal is
  // never written, so this matrix is kept between iterations, and the
  // diagonal slot of a row keeps whatever distance the last sort left there.
  // The Java library also keeps the index of each distance, but never reads
  // it, so only the distances are kept here. Equal distances cannot be told
  // apart, so sorting plain numbers gives the same rows as Java's stable sort
  // of objects.
  std::vector<double> distance_matrix(
      static_cast<size_t>(cluster_count) * cluster_count, -1.0);

  std::vector<int> pixel_count_sums(cluster_count, 0);
  for (int iteration = 0; iteration < kMaxIterations; iteration++) {
    for (int i = 0; i < cluster_count; i++) {
      double* row = &distance_matrix[static_cast<size_t>(i) * cluster_count];
      for (int j = i + 1; j < cluster_count; j++) {
        double distance = clusters[i].DeltaE(clusters[j]);
        distance_matrix[static_cast<size_t>(j) * cluster_count + i] = distance;
        row[j] = distance;
      }
      std::sort(row, row + cluster_count);
    }

    int points_moved = 0;
    for (int i = 0; i < point_count; i++) {
      Lab point = points[i];
      int previous_cluster_index = cluster_indices[i];
      Lab previous_cluster = clusters[previous_cluster_index];
      double previous_distance = point.DeltaE(previous_cluster);

      double minimum_distance = previous_distance;
      int new_cluster_index = -1;
      // As in the Java library, the j-th smallest distance of the row decides
      // whether cluster j is measured. The row is sorted, so once a distance
      // is too far, so are all the distances after it.
      const double* row =
          &distance_matrix[static_cast<size_t>(previous_cluster_index) *
                           cluster_count];
      double limit = 4 * previous_distance;
      for (int j = 0; j < cluster_count && row[j] < limit; j++) {
        double distance = point.DeltaE(clusters[j]);
        if (distance < minimum_distance) {
          minimum_distance = distance;
          new_cluster_index = j;
        }
      }
      if (new_cluster_index != -1) {
        double distance_change = std::abs(std::sqrt(minimum_distance) -
                                          std::sqrt(previous_distance));
        if (distance_change > kMinMovementDistance) {
          points_moved++;
          cluster_indices[i] = new_cluster_index;
        }
      }
    }

    if (points_moved == 0 && iteration != 0) {
      break;
    }

    std::vector<double> component_a_sums(cluster_count, 0.0);
    std::vector<double> component_b_sums(cluster_count, 0.0);
    std::vector<double> component_c_sums(cluster_count, 0.0);
    std::fill(pixel_count_sums.begin(), pixel_count_sums.end(), 0);
    for (int i = 0; i < point_count; i++) {
      int cluster_index = cluster_indices[i];
      Lab point = points[i];
      int count = counts[i];
      pixel_count_sums[cluster_index] += count;
      component_a_sums[cluster_index] += (point.l * count);
      component_b_sums[cluster_index] += (point.a * count);
      component_c_sums[cluster_index] += (point.b * count);
    }

    for (int i = 0; i < cluster_count; i++) {
      int count = pixel_count_sums[i];
      if (count == 0) {
        clusters[i] = {0, 0, 0};
        continue;
      }
      double a = component_a_sums[i] / count;
      double b = component_b_sums[i] / count;
      double c = component_c_sums[i] / count;
      clusters[i] = {a, b, c};
    }
  }

  // As in the Java library, a color that is made by more than one cluster
  // keeps the population of the first cluster.
  std::map<Argb, uint32_t> color_to_count;
  std::vector<Argb> cluster_argbs(cluster_count);
  for (int i = 0; i < cluster_count; i++) {
    Argb possible_new_cluster = IntFromLab(clusters[i]);
    cluster_argbs[i] = possible_new_cluster;

    int count = pixel_count_sums[i];
    if (count == 0) {
      continue;
    }
    color_to_count.try_emplace(possible_new_cluster, count);
  }

  // The input colors are distinct, so the map can be filled in key order, with
  // each new entry placed at the end, instead of searching for each key.
  std::vector<std::pair<Argb, Argb>> pixel_to_cluster_pixel(point_count);
  for (int i = 0; i < point_count; i++) {
    pixel_to_cluster_pixel[i] = {pixels[i], cluster_argbs[cluster_indices[i]]};
  }
  std::sort(pixel_to_cluster_pixel.begin(), pixel_to_cluster_pixel.end());
  std::map<Argb, Argb> input_pixel_to_cluster_pixel;
  for (const std::pair<Argb, Argb>& entry : pixel_to_cluster_pixel) {
    input_pixel_to_cluster_pixel.emplace_hint(
        input_pixel_to_cluster_pixel.end(), entry);
  }

  return {color_to_count, input_pixel_to_cluster_pixel};
}

}  // namespace material_color_utilities

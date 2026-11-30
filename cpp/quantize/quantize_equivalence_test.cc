/*
 * Copyright 2026 Google LLC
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

// Checks that the optimized quantizers return exactly what the reference
// implementations below return. The reference implementations are frozen
// copies of `LabFromInt`, `QuantizeWsmeans` and `QuantizeCelebi` from before
// they were optimized. The only change since they were frozen is the
// alignment with the Java reference (b/586564671): a java.util.Random port
// instead of `srand()` and `rand()`, 10 iterations, no random clusters,
// stable row sorts, non-opaque pixels kept and distinct Wu starting clusters.

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <map>
#include <random>
#include <vector>

#include "testing/base/public/gunit.h"
#include "absl/container/flat_hash_map.h"
#include "absl/container/flat_hash_set.h"
#include "cpp/quantize/celebi.h"
#include "cpp/quantize/lab.h"
#include "cpp/quantize/wsmeans.h"
#include "cpp/quantize/wu.h"
#include "cpp/utils/utils.h"

namespace material_color_utilities {
namespace {

// ---------------------------------------------------------------------------
// Reference implementations. Do not change them: they define the expected
// output.
// ---------------------------------------------------------------------------

Lab ReferenceLabFromInt(const Argb argb) {
  int red = (argb & 0x00ff0000) >> 16;
  int green = (argb & 0x0000ff00) >> 8;
  int blue = (argb & 0x000000ff);
  double red_l = Linearized(red);
  double green_l = Linearized(green);
  double blue_l = Linearized(blue);
  double x = 0.41233895 * red_l + 0.35762064 * green_l + 0.18051042 * blue_l;
  double y = 0.2126 * red_l + 0.7152 * green_l + 0.0722 * blue_l;
  double z = 0.01932141 * red_l + 0.11916382 * green_l + 0.95034478 * blue_l;
  double y_normalized = y / kWhitePointD65[1];
  double e = 216.0 / 24389.0;
  double kappa = 24389.0 / 27.0;
  double fy;
  if (y_normalized > e) {
    fy = pow(y_normalized, 1.0 / 3.0);
  } else {
    fy = (kappa * y_normalized + 16) / 116;
  }

  double x_normalized = x / kWhitePointD65[0];
  double fx;
  if (x_normalized > e) {
    fx = pow(x_normalized, 1.0 / 3.0);
  } else {
    fx = (kappa * x_normalized + 16) / 116;
  }

  double z_normalized = z / kWhitePointD65[2];
  double fz;
  if (z_normalized > e) {
    fz = pow(z_normalized, 1.0 / 3.0);
  } else {
    fz = (kappa * z_normalized + 16) / 116;
  }

  double l = 116.0 * fy - 16;
  double a = 500.0 * (fx - fy);
  double b = 200.0 * (fy - fz);
  return {l, a, b};
}

class ReferenceJavaRandom {
 public:
  explicit ReferenceJavaRandom(int64_t seed)
      : seed_((static_cast<uint64_t>(seed) ^ kMultiplier) & kMask) {}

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

struct ReferenceDistance {
  int index = -1;
  double distance = -1;

  bool operator<(const ReferenceDistance& other) const {
    return distance < other.distance;
  }
};

QuantizerResult ReferenceQuantizeWsmeans(
    const std::vector<Argb>& input_pixels,
    const std::vector<Argb>& starting_clusters, uint16_t max_colors) {
  constexpr int kMaxIterations = 10;
  constexpr double kMinMovementDistance = 3.0;

  if (max_colors == 0 || input_pixels.empty()) {
    return QuantizerResult();
  }

  if (max_colors > 256) {
    max_colors = 256;
  }

  ReferenceJavaRandom random(0x42688);

  absl::flat_hash_map<Argb, int> pixel_to_count;
  std::vector<Argb> pixels;
  std::vector<Lab> points;
  for (Argb pixel : input_pixels) {
    auto [it, inserted] = pixel_to_count.try_emplace(pixel, 1);
    if (inserted) {
      pixels.push_back(pixel);
      points.push_back(ReferenceLabFromInt(pixel));
    } else {
      it->second++;
    }
  }
  int point_count = points.size();

  std::vector<int> counts(point_count);
  for (int i = 0; i < point_count; i++) {
    counts[i] = pixel_to_count[pixels[i]];
  }

  int cluster_count = std::min(static_cast<int>(max_colors), point_count);
  cluster_count =
      std::min(cluster_count, static_cast<int>(starting_clusters.size()));
  if (cluster_count == 0) {
    return QuantizerResult();
  }

  std::vector<Lab> clusters;
  clusters.reserve(cluster_count);
  for (int i = 0; i < cluster_count; i++) {
    clusters.push_back(ReferenceLabFromInt(starting_clusters[i]));
  }

  std::vector<int> cluster_indices(point_count);
  for (int i = 0; i < point_count; i++) {
    cluster_indices[i] = random.NextInt(cluster_count);
  }

  std::vector<std::vector<ReferenceDistance>> distance_to_index_matrix(
      cluster_count, std::vector<ReferenceDistance>(cluster_count));

  std::vector<int> pixel_count_sums(cluster_count, 0);
  for (int iteration = 0; iteration < kMaxIterations; iteration++) {
    for (int i = 0; i < cluster_count; i++) {
      for (int j = i + 1; j < cluster_count; j++) {
        double distance = clusters[i].DeltaE(clusters[j]);
        distance_to_index_matrix[j][i].distance = distance;
        distance_to_index_matrix[j][i].index = i;
        distance_to_index_matrix[i][j].distance = distance;
        distance_to_index_matrix[i][j].index = j;
      }
      std::stable_sort(distance_to_index_matrix[i].begin(),
                       distance_to_index_matrix[i].end());
    }

    int points_moved = 0;
    for (int i = 0; i < point_count; i++) {
      Lab point = points[i];
      int previous_cluster_index = cluster_indices[i];
      Lab previous_cluster = clusters[previous_cluster_index];
      double previous_distance = point.DeltaE(previous_cluster);

      double minimum_distance = previous_distance;
      int new_cluster_index = -1;
      for (int j = 0; j < cluster_count; j++) {
        if (distance_to_index_matrix[previous_cluster_index][j].distance >=
            4 * previous_distance) {
          continue;
        }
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

  std::map<Argb, Argb> input_pixel_to_cluster_pixel;
  for (int i = 0; i < point_count; i++) {
    input_pixel_to_cluster_pixel[pixels[i]] = cluster_argbs[cluster_indices[i]];
  }

  return {color_to_count, input_pixel_to_cluster_pixel};
}

QuantizerResult ReferenceQuantizeCelebi(const std::vector<Argb>& pixels,
                                        uint16_t max_colors) {
  if (max_colors == 0 || pixels.empty()) {
    return QuantizerResult();
  }
  if (max_colors > 256) {
    max_colors = 256;
  }
  std::vector<Argb> wu_result = QuantizeWu(pixels, max_colors);
  std::vector<Argb> starting_clusters;
  absl::flat_hash_set<Argb> seen;
  for (Argb argb : wu_result) {
    if (seen.insert(argb).second) {
      starting_clusters.push_back(argb);
    }
  }
  return ReferenceQuantizeWsmeans(pixels, starting_clusters, max_colors);
}

// ---------------------------------------------------------------------------
// Test inputs and checks.
// ---------------------------------------------------------------------------

constexpr uint16_t kMaxColors[] = {0, 1, 2, 3, 16, 128, 255, 256, 257, 65535};

void ExpectSameResult(const QuantizerResult& expected,
                      const QuantizerResult& actual) {
  EXPECT_EQ(actual.color_to_count, expected.color_to_count);
  EXPECT_EQ(actual.input_pixel_to_cluster_pixel,
            expected.input_pixel_to_cluster_pixel);
}

void ExpectSameCelebi(const std::vector<Argb>& pixels) {
  for (uint16_t max_colors : kMaxColors) {
    SCOPED_TRACE(testing::Message() << "max_colors=" << max_colors);
    ExpectSameResult(ReferenceQuantizeCelebi(pixels, max_colors),
                     QuantizeCelebi(pixels, max_colors));
  }
}

void ExpectSameWsmeans(const std::vector<Argb>& pixels,
                       const std::vector<Argb>& starting_clusters) {
  for (uint16_t max_colors : kMaxColors) {
    SCOPED_TRACE(testing::Message() << "max_colors=" << max_colors);
    ExpectSameResult(
        ReferenceQuantizeWsmeans(pixels, starting_clusters, max_colors),
        QuantizeWsmeans(pixels, starting_clusters, max_colors));
  }
}

enum class ImageKind {
  kRandom,         // Any ARGB value, so mostly distinct colors.
  kPalette,        // A few hundred colors, each used many times.
  kNoisyPalette,   // Palette colors with low-bit noise.
  kGradient,       // Smooth ramps, as in photos of skies.
  kBlackAndWhite,  // Two colors that are far apart.
  kAlphaVariants,  // One RGB color with different alpha values.
};

constexpr ImageKind kImageKinds[] = {
    ImageKind::kRandom,   ImageKind::kPalette,       ImageKind::kNoisyPalette,
    ImageKind::kGradient, ImageKind::kBlackAndWhite, ImageKind::kAlphaVariants,
};

std::vector<Argb> MakeImage(ImageKind kind, int size, std::mt19937& random) {
  std::vector<Argb> palette(1 + random() % 300);
  for (Argb& color : palette) {
    color = random();
  }
  std::vector<Argb> pixels(size);
  for (int i = 0; i < size; i++) {
    switch (kind) {
      case ImageKind::kRandom:
        pixels[i] = random();
        break;
      case ImageKind::kPalette:
        pixels[i] = palette[random() % palette.size()];
        break;
      case ImageKind::kNoisyPalette:
        pixels[i] = palette[random() % palette.size()] ^ (random() & 0x070707);
        break;
      case ImageKind::kGradient:
        pixels[i] = 0xff000000 | ((i * 7) & 0xff) << 16 |
                    ((i / 3) & 0xff) << 8 | (i & 0xff);
        break;
      case ImageKind::kBlackAndWhite:
        pixels[i] = random() % 2 == 0 ? 0xff000000 : 0xffffffff;
        break;
      case ImageKind::kAlphaVariants:
        pixels[i] = (palette[0] & 0x00ffffff) | (random() % 4) << 30;
        break;
    }
  }
  return pixels;
}

TEST(QuantizeEquivalenceTest, LinearizedTableMatchesEveryRgbColor) {
  // LabFromInt linearizes each channel with a table. Every RGB color must give
  // bit-identical Lab values. Alpha is ignored by both.
  for (uint32_t rgb = 0; rgb < (1u << 24); rgb++) {
    Argb argb = 0xff000000 | rgb;
    Lab expected = ReferenceLabFromInt(argb);
    Lab actual = LabFromInt(argb);
    if (std::memcmp(&expected.l, &actual.l, sizeof(double)) != 0 ||
        std::memcmp(&expected.a, &actual.a, sizeof(double)) != 0 ||
        std::memcmp(&expected.b, &actual.b, sizeof(double)) != 0) {
      FAIL() << "LabFromInt differs for " << HexFromArgb(argb);
    }
  }
}

TEST(QuantizeEquivalenceTest, CelebiRandomImages) {
  std::mt19937 random(0x42688);
  for (ImageKind kind : kImageKinds) {
    for (int size : {1, 2, 3, 100, 1000, 128 * 128}) {
      SCOPED_TRACE(testing::Message()
                   << "kind=" << static_cast<int>(kind) << " size=" << size);
      ExpectSameCelebi(MakeImage(kind, size, random));
    }
  }
}

TEST(QuantizeEquivalenceTest, CelebiEmptyImage) { ExpectSameCelebi({}); }

TEST(QuantizeEquivalenceTest, WsmeansStartingClusters) {
  std::mt19937 random(12345);
  std::vector<Argb> pixels =
      MakeImage(ImageKind::kNoisyPalette, 64 * 64, random);
  std::vector<Argb> random_clusters(300);
  for (Argb& color : random_clusters) {
    color = random();
  }
  std::vector<Argb> duplicate_clusters = {0xff0000ff, 0xff00ff00, 0xff0000ff,
                                          0xffff0000, 0xff00ff00, 0xff0000ff};
  // Wu colors are the usual starting clusters.
  std::vector<Argb> wu_clusters = QuantizeWu(pixels, 128);
  // More starting clusters than distinct colors.
  std::vector<Argb> few_pixels = {0xff112233, 0xff445566, 0xff112233};

  ExpectSameWsmeans(pixels, {});
  ExpectSameWsmeans(pixels, {pixels[0]});
  ExpectSameWsmeans(pixels, random_clusters);
  ExpectSameWsmeans(pixels, duplicate_clusters);
  ExpectSameWsmeans(pixels, wu_clusters);
  ExpectSameWsmeans(few_pixels, random_clusters);
  ExpectSameWsmeans({}, random_clusters);
}

}  // namespace
}  // namespace material_color_utilities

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

#include "cpp/quantize/celebi.h"

#include <cstdint>
#include <vector>

#include "absl/container/flat_hash_set.h"
#include "cpp/quantize/wsmeans.h"
#include "cpp/quantize/wu.h"
#include "cpp/utils/utils.h"

namespace material_color_utilities {

QuantizerResult QuantizeCelebi(const std::vector<Argb>& pixels,
                               uint16_t max_colors) {
  if (max_colors == 0 || pixels.empty()) {
    return QuantizerResult();
  }

  if (max_colors > 256) {
    max_colors = 256;
  }

  // As in the Java library, pixels that are not opaque are quantized too.
  std::vector<Argb> wu_result = QuantizeWu(pixels, max_colors);

  // The Java library puts the Wu result in a LinkedHashMap, so the starting
  // clusters are the unique Wu colors, in the order that they first appear.
  std::vector<Argb> starting_clusters;
  starting_clusters.reserve(wu_result.size());
  absl::flat_hash_set<Argb> seen;
  for (Argb argb : wu_result) {
    if (seen.insert(argb).second) {
      starting_clusters.push_back(argb);
    }
  }

  QuantizerResult result =
      QuantizeWsmeans(pixels, starting_clusters, max_colors);

  return result;
}

}  // namespace material_color_utilities

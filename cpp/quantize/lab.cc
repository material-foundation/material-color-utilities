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

#include "cpp/quantize/lab.h"

#include <math.h>

#include <array>

#include "cpp/utils/utils.h"

namespace material_color_utilities {

namespace {

double LabInvf(double ft) {
  double e = 216.0 / 24389.0;
  double kappa = 24389.0 / 27.0;
  double ft3 = ft * ft * ft;
  if (ft3 > e) {
    return ft3;
  } else {
    return (116 * ft - 16) / kappa;
  }
}

// Linearized() of each 8-bit channel value, computed once with the same
// formula, so a lookup returns exactly what Linearized() returns.
const std::array<double, 256>& LinearizedTable() {
  static const std::array<double, 256> kTable = [] {
    std::array<double, 256> table;
    for (int i = 0; i < 256; i++) {
      table[i] = Linearized(i);
    }
    return table;
  }();
  return kTable;
}

}  // namespace

// Same as ColorUtils.argbFromLab in the Java library.
Argb IntFromLab(const Lab lab) {
  double fy = (lab.l + 16.0) / 116.0;
  double fx = lab.a / 500.0 + fy;
  double fz = fy - lab.b / 200.0;
  double x_normalized = LabInvf(fx);
  double y_normalized = LabInvf(fy);
  double z_normalized = LabInvf(fz);
  double x = x_normalized * kWhitePointD65[0];
  double y = y_normalized * kWhitePointD65[1];
  double z = z_normalized * kWhitePointD65[2];

  // ArgbFromXyz
  double r_l = 3.2413774792388685 * x + -1.5376652402851851 * y +
               -0.49885366846268053 * z;
  double g_l = -0.9691452513005321 * x + 1.8758853451067872 * y +
               0.04156585616912061 * z;
  double b_l = 0.05562093689691305 * x + -0.20395524564742123 * y +
               1.0571799111220335 * z;

  int red = Delinearized(r_l);
  int green = Delinearized(g_l);
  int blue = Delinearized(b_l);

  return ArgbFromRgb(red, green, blue);
}

Lab LabFromInt(const Argb argb) {
  int red = (argb & 0x00ff0000) >> 16;
  int green = (argb & 0x0000ff00) >> 8;
  int blue = (argb & 0x000000ff);
  const std::array<double, 256>& linearized = LinearizedTable();
  double red_l = linearized[red];
  double green_l = linearized[green];
  double blue_l = linearized[blue];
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

}  // namespace material_color_utilities

#include "Thermal.h"
#include <math.h>
#include <stdlib.h>
static float g(uint32_t k) {
  k ^= k >> 16;
  k *= 0x7feb352d;
  k ^= k >> 15;
  k *= 0x846ca68b;
  k ^= k >> 16;
  return (k & 65535) / 65535.f;
}
static float sat(float v) { return fminf(1, fmaxf(0, v)); }
static int black(const uint8_t *m) {
  return m[3] && m[1] * 255 < 155 * m[3] && abs(m[0] - m[1]) * 5 <= m[3] &&
         abs(m[0] - m[2]) * 5 <= m[3];
}
void imprint(uint8_t *paper, const uint8_t *ink, int w, int h, int limit,
             uint32_t seed, int white) {
  int stride = w * 4;
  for (int y = 0; y < h; y++) {
    float row = g(728641 + y);
    float heat =
        white ? .959 + .042 * (row - .5) + .032 * (g(5291 + y / 4) - .5) -
                    .034 * (row < .052)
              : .91 + .07 * row - .09 * (row < .034) - .045 * (y % 5 == 0);
    uint32_t line = seed + y * 0x9e3779b9u;
    for (int x = 0; x < w; x++) {
      int i = y * w + x;
      uint8_t *out = paper + 4 * i;
      if (!out[3])
        continue;
      const uint8_t *p = ink + 4 * i;
      float a0 = out[3] / 255.f;
      float bg = .57f * (out[1] / a0 - 236);
      int l = x > 0, r = x + 1 < w, t = y > 0, b = y + 1 < h;
      float n = ((l ? p[-1] : 0) + (r ? p[7] : 0) + (t ? p[3 - stride] : 0) +
                 (b ? p[3 + stride] : 0)) /
                1020.f;
      if (!p[3] && !n) {
        if (white)
          for (int k = 0; k < 3; k++)
            out[k] = a0 * ((k == 2 ? 241 : 244) + bg) + .5;
        continue;
      }
      float cell = g(y / 2 * w + x / 2 + 57), dot = g(i),
            pad = g(19 + (white ? x / 2 : x));
      const uint8_t *m =
          white ? p : p + 4 * ((cell > .92 && r) - (cell < .08 && l));
      float a = m[3] / 255.f, c;
      if (white) {
        float z = heat + .045 * (pad - .5) + .059 * (dot - .5) +
                  .066 * (cell - .5) - .043 * (cell < .032) -
                  .047 * (dot < .018);
        z = fmaxf(.8, z) + .56 * a * (1 - a) * (cell - .5);
        c = sat(z * (a + .148 * (1 - a) * (a + n)));
      } else {
        float pressure =
            heat * (.935 + .11 * cell + .065 * dot - .085 * (pad < .05));
        if (dot < .036)
          pressure *= .53 + .35 * cell;
        if (pad < .008)
          pressure *= .80;
        c = sat((.91 * a + .16 * n - 6 / 255.) * pressure);
      }
      int dark = black(m);
      if (y < limit &&
          (dark || (white && !a && n &&
                    ((l && black(p - 4)) || (r && black(p + 4)) ||
                     (t && black(p - stride)) || (b && black(p + stride)))))) {
        float speck = g(line + x),
              patch = g(seed + (y / 2) * 0x85ebca6bu + x / 2);
        float skip = g((line ^ 0xa34d57bd) + (x + (line & 7)) / 8),
              tooth = .66 * patch + .34 * speck;
        float rim = sat(4 * (fabsf(n - a) + a * (1 - a))),
              grow = sat((tooth - .54) * 2.9) * sat(3.4 * n);
        float chip = sat((.40 - tooth) * 2.8),
              rough = c + rim * (.75 * grow * (1 - c) - .72 * chip * c);
        float hole = sat((.038 - patch) * 51) * (.58 + .42 * speck),
              gap = sat((.023 - skip) * 73) * (.53 + .44 * speck);
        float core = sat((n - .48) * 2),
              loss = fmaxf(hole, gap) * (.46 + .54 * core);
        float weight = (white ? 1 : .4) * (.74 + .26 * sat(n * 1.6));
        c = sat(c +
                weight * (fmaxf(rough * (1 - loss), c * .56 * (1 - core)) - c));
      }
      for (int k = 0; k < 3; k++) {
        float base = white ? (k == 2 ? 241 : 244) + bg : out[k] / a0;
        float tone = white && (dark || !a)
                         ? 20 + k + (a ? fmaxf(0, m[1] / a - 21) : 0)
                         : (a ? m[k] / a : 34);
        out[k] = fminf(out[3], a0 * (base + (tone - base) * c) + .5f);
      }
    }
    // Feather the outer two texels of the 3x master before CPU or GPU sampling.
    for (int x = 0; x < 2 && x < w / 2; x++) {
      uint8_t *left = paper + y * stride + 4 * x;
      uint8_t *right = paper + y * stride + 4 * (w - 1 - x);
      for (int k = 0; k < 4; k++) {
        left[k] = (left[k] * x + 1) / 2;
        right[k] = (right[k] * x + 1) / 2;
      }
    }
  }
}

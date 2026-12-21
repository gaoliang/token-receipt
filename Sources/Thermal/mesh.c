#include "Thermal.h"
#include <dispatch/dispatch.h>
#include <math.h>
#include <string.h>
static inline double sat(double a) { return fmin(1, fmax(0, a)); }
static inline double ease(double a) {
  a = sat(a);
  return a * a * (3 - 2 * a);
}
static inline double gauss(double a) { return exp(-a * a); }
static double run(double p) {
  p = sat(p);
  double q = fmin(p, 1 - p), a = (q < .12 ? q * q / .24 : q - .06) / .88;
  return p <= .5 ? a : 1 - a;
}
double advance(double t) {
  return .31 * run((t - .04) / .275) + .37 * run((t - .345) / .330) +
         .32 * run((t - .710) / .290);
}

int mesh(Vertex *out, Pose k, double L, double progress, double scale,
         int width, int photo) {
  double A = L * sat(progress), h = fmax(3.75, L / maxRows);
  if (A <= 0)
    return 0;
  int n = fmin(maxRows, ceil(A / h));
  double t = k.time, r = sat(k.tear), g = k.gripX, d = k.dragX, v = k.flick;
  double release = ease((r - .29) / .71), crack = ease(r / .305),
         swing = sin(M_PI * release);
  double motor = ease(A / 48) * (1 - ease((t - .91) / .56)),
         gy = .12 + .88 * sat(k.gripY);
  double side = g + .008 * d < 0 ? -1 : 1,
         load = sat(k.pull / 61 + fabs(d) / 140) * (1 - release);
  double tug = fmin(67, k.pull), follow = d * (1 - .82 * release) +
                                          13 * v * sin(7.6 * r) * (1 - release);
  double lever = tanh(4 * (g + .008 * d)),
         bend = lever + (side - lever) * ease(r / .14);
  double twist = bend * load * (4 + 8 * gy) + .12 * d,
         kick = (22 * side + 7 * v) * sin(9.1 * r) * crack * (1 - release);
  // Anchor every vertex except the first row to the free end of the stock.
  for (int i = 0; i <= columns; i++) {
    double u = (double)i / columns, x = 2 * u - 1, edge = x * x * x * x * x * x;
    double across = (1 - x * side) / 2, loaded = (1 + x * bend) / 2,
           split = fmax(0, crack - across);
    double cut = r > 0 ? ease((crack - across + .025) * 18) : 0;
    double rip =
        cut * ((i % 3 ? 5.4 : .12) + .58 * sin(71 * i) + .29 * sin(17 * i));
    double Y = split * (42 + 9 * load) * (1 - release) + 35 * release,
           Z = 36 * split * (1 - release);
    double hand = gauss((x - g) / .64),
           lip = 16 + motor * (28 + 6 * sin(16 * t + x)) + 35 * swing, prev = 0;
    double folds[] = {
        6.5 * gauss((x + .82) / .45), 7.2 * gauss((x - .75) / .65),
        8.9 * gauss((x + .96) / .38), 6.2 * gauss((x - .93) / .43)};
    for (int j = 0; j <= n; j++) {
      double tail = j ? (n - j) * h : A, s = A - tail, m = L - tail, f = s / A,
             lift = 1 - exp(-s / 24);
      double theta = (photo ? .18 : 1) *
                         (.66 * exp(-s / 15) - .09 * gauss((s - 44) / 25)) *
                         (1 - release) +
                     .045 * sin(.027 * m + 1.3 * x) +
                     .034 * sin(.064 * m - .81 * x) +
                     motor *
                         (.062 * sin(.032 * m - 7 * t + .50 * x) +
                          .043 * sin(.074 * m - 11 * t)) *
                         (.25 + f) +
                     (.21 + .25 * x * x +
                      motor * (.71 + .18 * sin(3 * x + 14 * t)) + .82 * swing) *
                         exp(-tail / lip) +
                     load * loaded *
                         (.74 * gauss((s - 12 - 44 * (1 - loaded)) / 26) -
                          .31 * gauss((s - 71 - 44 * (1 - loaded)) / 29)) +
                     .55 * swing * sin(.023 * m + 1.5 * x - 5 * release);
      if (j) {
        double ds = j == 1 ? s : h, a = (prev + theta) * .5;
        Y += cos(a) * ds;
        Z += sin(a) * ds;
      }
      prev = theta;
      // The local crease displacements must never feed back into the
      // integrator.
      double ridge = (x * bend - 1 + 2 * crack) * 151 + .43 * s;
      double z = Z +
                 lift * (3.3 * sin(4.5 * x + .014 * m) + 5.9 * x * x +
                         1.9 * sin(9 * x + .012 * m)) +
                 load * lift *
                     (18 * gauss(ridge / 26) - 5 * gauss((ridge - 24) / 20)) *
                     exp(-s / 230) +
                 motor * lift * x * 6 * sin(.008 * m + 12 * t) +
                 lift * (folds[0] * gauss((m - 83 - 61 * x) / 13) +
                         folds[1] * gauss((m - 183 + 49 * x) / 16) +
                         folds[2] * gauss((m - 379 - 48 * x) / 15) +
                         folds[3] * gauss((m - 573 + 36 * x) / 14));
      double weight = fmin(1.12, f / gy) * (.67 + .33 * hand),
             pinch = hand * gauss((f - gy) / .20) * lift;
      z += load * (23 * pinch - 11 * lift * sin(3.7 * f + 2.4 * x)) +
           .41 * d * x * lift * (1 - release);
      double ragged = (1.05 * sin(.059 * m + x) + .63 * sin(.109 * m + x) +
                       .28 * sin(.43 * m + x)) *
                      edge * lift;
      double sway =
          3.5 * sin(13 * t + 1.7 * f) * motor * f + 2.4 * sin(.012 * m) * lift;
      double slip = (follow + twist) * weight * (1 - .52 * crack) +
                    (cut + (1 - cut) * lift) *
                        (.42 * crack * follow + kick * (.23 + .77 * f) +
                         18 * side * swing * (.45 - f));
      double limit = 42 + 26 * crack;
      double py =
          Y + rip * exp(-s / 11) +
          lift * (.71 * x * sin(.038 * m) + 1.5 * x * x * sin(.017 * m)) +
          (1 - release) * (.28 * tug * weight +
                           (.15 * tug * g - .22 * d) * x * lift * (1 - crack));
      if (photo) {
        py += L / 30 + 1.6 * x +
              (.55 * sin(13 * u) + 1.15 * sin(5 * u)) * exp(-s / 23);
        z += edge * (3.1 * cos(.047 * m + x) + 1.5 * sin(.12 * m + 3 * x));
      }
      double px = (x * 151 + ragged + sway + limit * tanh(slip / limit)) *
                  (1 + .00058 * z);
      out[j * 97 + i] = (Vertex){width * .5 + scale * px,
                                 scale * py,
                                 scale * z,
                                 u * 906 - .5,
                                 m * 3 - .5,
                                 1};
    }
  }
  for (int j = 0; j <= n; j++)
    for (int i = 0; i <= 96; i++) {
      Vertex *p = out + j * 97 + i, *l = p - (i > 0), *b = p + (i < 96),
             *up = p - 97 * (j > 0), *down = p + 97 * (j < n);
      float ax = b->x - l->x, ay = b->y - l->y, az = b->z - l->z;
      float bx = down->x - up->x, by = down->y - up->y, bz = down->z - up->z;
      float x = ay * bz - az * by, y = az * bx - ax * bz, z = ax * by - ay * bx;
      double lambert = .744 + .35 * (-.5 * x - .51 * y + .7 * z) /
                                  sqrt(x * x + y * y + z * z + .00001);
      double shadow =
          1 - .40 * exp(-p->y / (6 * scale)) - .12 * exp(-p->y / (19 * scale));
      p->light =
          (photo ? .36 + .64 * lambert : shadow * (.55 + .45 * lambert)) +
          .42 * (lambert - 1) * fmax(motor, fmax(load, swing));
    }
  return n;
}

void triangles(uint16_t *indices) {
  for (int j = 0; j < 217; j++)
    for (int i = 0; i < 96; i++) {
      int k = j * 97 + i;
      uint16_t ix[] = {k, k + 1, k + 98, k, k + 98, k + 97};
      memcpy(indices, ix, sizeof(ix));
      indices += 6;
    }
}

typedef float V4 __attribute__((ext_vector_type(4)));
typedef uint8_t RGBA __attribute__((ext_vector_type(4), aligned(1)));
static inline V4 sample(const uint8_t *ptr) {
  return __builtin_convertvector(*(const RGBA *)ptr, V4);
}
static void tri(uint8_t *out, int w, int top, int bottom, Vertex a, Vertex b,
                Vertex c, const uint8_t *in, int tw, int th) {
  float dx = b.x - a.x, dy = b.y - a.y, ex = c.x - a.x, ey = c.y - a.y,
        area = dx * ey - ex * dy;
  if (fabsf(area) < .00001f)
    return;
  int x0 = fmaxf(0, fminf(a.x, fminf(b.x, c.x))),
      x1 = fminf(w - 1, fmaxf(a.x, fmaxf(b.x, c.x)));
  int y0 = fmaxf(top, fminf(a.y, fminf(b.y, c.y))),
      y1 = fminf(bottom - 1, fmaxf(a.y, fmaxf(b.y, c.y)));
  float inv = 1 / area;
  for (int y = y0; y <= y1; y++)
    for (int x = x0; x <= x1; x++) {
      float px = x + .5f - a.x, py = y + .5f - a.y;
      float r = (px * ey - py * ex) * inv, s = (py * dx - px * dy) * inv;
      if (r < -.00001f || s < -.00001f || r + s > 1.00001f)
        continue;
#define interp(d) (a.d + r * (b.d - a.d) + s * (c.d - a.d))
      float u = fmaxf(0, fminf(tw - 1, interp(u))),
            v = fmaxf(0, fminf(th - 1, interp(v)));
      int i = u, j = v, xs = (i + 1 < tw) * 4, ys = (j + 1 < th) * tw * 4;
      u -= i;
      v -= j;
      const uint8_t *p = in + 4 * (j * tw + i);
      V4 q = (sample(p) * (1 - u) + sample(p + xs) * u) * (1 - v) +
             (sample(p + ys) * (1 - u) + sample(p + xs + ys) * u) * v;
      float alpha = q.w;
      if (alpha < 2)
        continue;
      if (area < 0)
        q = q * .2f + .72f * alpha;
      q *= interp(light);
#undef interp
      for (int k = 0; k < 3; k++)
        q[k] = fminf(alpha, fmaxf(0, q[k]));
      q.w = alpha;
      *(RGBA *)(out + 4 * (y * w + x)) = __builtin_convertvector(q + .5f, RGBA);
    }
}
typedef struct {
  uint8_t *output;
  const uint8_t *texture;
  const Vertex *vertices;
  int width, height, textureWidth, textureHeight, rows, bands;
  struct {
    float low, high;
  } bounds[maxRows + 1];
} RasterJob;

// Folds can project several triangles onto the same pixel. Give each worker
// exclusive scanlines while preserving the original draw order within them.
static void drawBand(void *context, size_t index) {
  const RasterJob *job = context;
  // dispatch_apply_f guarantees index < bands, so both bounds fit in height.
  const int top = (int)(job->height * index / job->bands);
  const int bottom = (int)(job->height * (index + 1) / job->bands);
  const int stride = columns + 1;
  for (int j = 0; j < job->rows; j++) {
    if (fmaxf(job->bounds[j].high, job->bounds[j + 1].high) < top ||
        fminf(job->bounds[j].low, job->bounds[j + 1].low) >= bottom)
      continue;
    for (int i = 0; i < columns; i++) {
      const Vertex *p = job->vertices + j * stride + i;
      tri(job->output, job->width, top, bottom, p[0], p[1], p[stride + 1],
          job->texture, job->textureWidth, job->textureHeight);
      tri(job->output, job->width, top, bottom, p[0], p[stride + 1], p[stride],
          job->texture, job->textureWidth, job->textureHeight);
    }
  }
}

void raster(uint8_t *out, int w, int h, const Vertex *v, int rows,
            const uint8_t *in, int tw, int th) {
  memset(out, 0, (size_t)w * h * 4);
  if (rows < 1 || rows > maxRows)
    return;
  RasterJob job = {.output = out,
                   .texture = in,
                   .vertices = v,
                   .width = w,
                   .height = h,
                   .textureWidth = tw,
                   .textureHeight = th,
                   .rows = rows,
                   .bands = h < 512 ? 2 : 8};
  for (int j = 0; j <= rows; j++) {
    const Vertex *row = v + j * (columns + 1);
    job.bounds[j].low = job.bounds[j].high = row[0].y;
    for (int i = 1; i <= columns; i++) {
      job.bounds[j].low = fminf(job.bounds[j].low, row[i].y);
      job.bounds[j].high = fmaxf(job.bounds[j].high, row[i].y);
    }
  }
  dispatch_apply_f(job.bands, DISPATCH_APPLY_AUTO, &job, drawBand);
}
void ripTop(uint8_t *out, int w, int h) {
  for (int i = 0; i < w; i++) {
    double p = (i - w * .5) / (2.79 * 302 / 32),
           tooth = 1 - fabs(2 * (p - floor(p)) - 1);
    double edge =
        2.79 * (h / 90. + 1 + .82 * sin(.014 * i) + 1.13 * cos(.022 * i) +
                .38 * sin(8.33 * i) + .27 * sin(3.3 * i) +
                tooth * (4.9 + 1.15 * sin(.074 * i) + .71 * sin(.26 * i)));
    for (int j = 0; j < edge + 4 && j < h; j++) {
      uint8_t *q = out + 4 * (j * w + i);
      if (j < edge)
        memset(q, 0, 4);
      else
        for (int k = 0; k < 3; k++)
          q[k] = fmin(q[3], q[k] * (j - edge < 1.25 ? .81 : 1.065));
    }
  }
}

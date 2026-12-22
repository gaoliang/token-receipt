#pragma once
#include <stdint.h>
typedef struct {
  float x, y, z, u, v, light;
} Vertex;
typedef struct {
  double time, tear, gripX, gripY, dragX, flick, pull;
} Pose;
enum {
  columns = 96,
  cutterTeeth = columns / 2,
  maxRows = 217,
  vertexCount = 97 * 218,
  indexCount = 96 * 217 * 6
};
double advance(double t);
int mesh(Vertex *out, Pose state, double length, double progress, double scale,
         int width, int photo);
void triangles(uint16_t *indices);
void raster(uint8_t *rgba, int w, int h, const Vertex *v, int rows,
            const uint8_t *texture, int tw, int th);
void ripTop(uint8_t *rgba, int w, int h, double scale);
void imprint(uint8_t *paper, const uint8_t *ink, int w, int h, int limit,
             uint32_t seed, int white);

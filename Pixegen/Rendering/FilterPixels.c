#include "FilterPixels.h"
#include <dispatch/dispatch.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

static inline int clamp_int(int v, int low, int high) { return v < low ? low : v > high ? high : v; }
static inline float clamp_unit(float v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
static inline uint8_t to_byte(float v) { return (uint8_t)(clamp_unit(v / 255.0f) * 255.0f + 0.5f); }

static inline uint32_t mix(uint32_t x) {
    x ^= x >> 16; x *= 0x7feb352dU;
    x ^= x >> 15; x *= 0x846ca68bU;
    x ^= x >> 16;
    return x;
}
static inline uint32_t hash2(int x, int y, uint32_t seed) { return mix(seed ^ mix((uint32_t)x * 0x9e3779b9U ^ mix((uint32_t)y * 0x85ebca6bU))); }
static inline float unit2(int x, int y, uint32_t seed) { return (float)(hash2(x, y, seed) >> 8) * (1.0f / 16777216.0f); }

// Rows in bands across the cores.
static void in_rows(size_t height, void (^body)(size_t first, size_t end)) {
    size_t bands = height < 64 ? 1 : 32;
    dispatch_apply(bands, DISPATCH_APPLY_AUTO, ^(size_t band) { body(height * band / bands, height * (band + 1) / bands); });
}

// The color of a premultiplied pixel as it looks, 0–255; black where clear.
static inline void straight(const uint8_t *p, uint8_t *rgb) {
    unsigned a = p[3];
    for (int c = 0; c < 3; ++c) rgb[c] = a == 255 ? p[c] : a == 0 ? 0 : (uint8_t)clamp_int((p[c] * 255 + a / 2) / a, 0, 255);
}
static inline void store(uint8_t *p, float r, float g, float b, unsigned a) {
    p[0] = (uint8_t)(to_byte(r) * a / 255.0f + 0.5f);
    p[1] = (uint8_t)(to_byte(g) * a / 255.0f + 0.5f);
    p[2] = (uint8_t)(to_byte(b) * a / 255.0f + 0.5f);
    p[3] = (uint8_t)a;
}

// MARK: Noise

void filter_median(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                   int radius, int threshold) {
    if (radius < 1) radius = 1;
    int *half = malloc(sizeof(int) * (size_t)(radius * 2 + 1));
    uint8_t *color = malloc(width * height * 3);
    if (!half || !color) { free(half); free(color); memcpy(destination, source, stride * height); return; }
    for (int dy = -radius; dy <= radius; ++dy) half[dy + radius] = (int)floor(sqrt((radius + 0.5) * (radius + 0.5) - dy * dy));
    in_rows(height, ^(size_t first, size_t end) {
        for (size_t y = first; y < end; ++y)
            for (size_t x = 0; x < width; ++x) straight(source + y * stride + x * 4, color + (y * width + x) * 3);
    });
    int w = (int)width, h = (int)height;
    in_rows(height, ^(size_t first, size_t end) {
        for (int y = (int)first; y < (int)end; ++y) {
            // A histogram per channel of the disc around the pixel, its two edge columns swapped at each step along.
            // Coarse counts of sixteen levels each find the middle quickly.
            int fine[3][256], coarse[3][16];
            memset(fine, 0, sizeof fine); memset(coarse, 0, sizeof coarse);
            int count = 0;
#define TAKE(px, py, n) do { const uint8_t *s = color + ((size_t)(py) * width + (size_t)(px)) * 3; \
            for (int c = 0; c < 3; ++c) { fine[c][s[c]] += (n); coarse[c][s[c] >> 4] += (n); } count += (n); } while (0)
            for (int dy = -radius; dy <= radius; ++dy) {
                int row = clamp_int(y + dy, 0, h - 1), reach = half[dy + radius];
                for (int dx = -reach; dx <= reach; ++dx) TAKE(clamp_int(dx, 0, w - 1), row, 1);
            }
            for (int x = 0; x < w; ++x) {
                if (x > 0) for (int dy = -radius; dy <= radius; ++dy) {
                    int row = clamp_int(y + dy, 0, h - 1), reach = half[dy + radius];
                    TAKE(clamp_int(x - 1 - reach, 0, w - 1), row, -1);
                    TAKE(clamp_int(x + reach, 0, w - 1), row, 1);
                }
                int middle = count / 2, median[3];
                for (int c = 0; c < 3; ++c) {
                    int seen = 0, bin = 0;
                    while (seen + coarse[c][bin] <= middle) seen += coarse[c][bin++];
                    int level = bin * 16;
                    while (seen + fine[c][level] <= middle) seen += fine[c][level++];
                    median[c] = level;
                }
                const uint8_t *s = color + ((size_t)y * width + (size_t)x) * 3;
                int differs = threshold <= 0;
                for (int c = 0; c < 3; ++c) if (abs(median[c] - s[c]) > threshold) differs = 1;
                const uint8_t *from = source + (size_t)y * stride + (size_t)x * 4;
                uint8_t *to = destination + (size_t)y * stride + (size_t)x * 4;
                if (differs) store(to, median[0], median[1], median[2], from[3]);
                else memcpy(to, from, 4);
            }
#undef TAKE
        }
    });
    free(half); free(color);
}

static inline float luma(const uint8_t *p) { return 0.299f * p[0] + 0.587f * p[1] + 0.114f * p[2]; }

void filter_despeckle(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride) {
    filter_median(source, destination, width, height, stride, 1, 0);
    int w = (int)width, h = (int)height;
    in_rows(height, ^(size_t first, size_t end) {
        for (int y = (int)first; y < (int)end; ++y)
            for (int x = 0; x < w; ++x) {
                // Where the picture changes over two pixels (a real edge, not one speck), it stays as it was.
                float sum[2][2] = {{0, 0}, {0, 0}};
                for (int d = -1; d <= 1; ++d) {
                    sum[0][0] += luma(source + (size_t)clamp_int(y + d, 0, h - 1) * stride + (size_t)clamp_int(x - 2, 0, w - 1) * 4);
                    sum[0][1] += luma(source + (size_t)clamp_int(y + d, 0, h - 1) * stride + (size_t)clamp_int(x + 2, 0, w - 1) * 4);
                    sum[1][0] += luma(source + (size_t)clamp_int(y - 2, 0, h - 1) * stride + (size_t)clamp_int(x + d, 0, w - 1) * 4);
                    sum[1][1] += luma(source + (size_t)clamp_int(y + 2, 0, h - 1) * stride + (size_t)clamp_int(x + d, 0, w - 1) * 4);
                }
                if (hypotf(sum[0][1] - sum[0][0], sum[1][1] - sum[1][0]) / 3.0f > 48.0f)
                    memcpy(destination + (size_t)y * stride + (size_t)x * 4, source + (size_t)y * stride + (size_t)x * 4, 4);
            }
    });
}

// The mean over a square of `radius` around each value, edges held.
static void box_mean(const float *in, float *out, float *scratch, int w, int h, int radius) {
    in_rows((size_t)h, ^(size_t first, size_t end) {
        for (size_t y = first; y < end; ++y) {
            const float *row = in + y * (size_t)w;
            float sum = 0;
            for (int d = -radius; d <= radius; ++d) sum += row[clamp_int(d, 0, w - 1)];
            for (int x = 0; x < w; ++x) {
                scratch[y * (size_t)w + (size_t)x] = sum / (radius * 2 + 1);
                sum += row[clamp_int(x + radius + 1, 0, w - 1)] - row[clamp_int(x - radius, 0, w - 1)];
            }
        }
    });
    in_rows((size_t)w, ^(size_t first, size_t end) {
        for (size_t x = first; x < end; ++x) {
            float sum = 0;
            for (int d = -radius; d <= radius; ++d) sum += scratch[(size_t)clamp_int(d, 0, h - 1) * (size_t)w + x];
            for (int y = 0; y < h; ++y) {
                out[(size_t)y * (size_t)w + x] = sum / (radius * 2 + 1);
                sum += scratch[(size_t)clamp_int(y + radius + 1, 0, h - 1) * (size_t)w + x]
                    - scratch[(size_t)clamp_int(y - radius, 0, h - 1) * (size_t)w + x];
            }
        }
    });
}

void filter_reduce_noise(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                         float strength, float preserve, float color, float sharpen, int jpeg) {
    size_t count = width * height;
    float *planes = malloc(sizeof(float) * count * 9);
    if (!planes) { memcpy(destination, source, stride * height); return; }
    float *y = planes, *cb = y + count, *cr = cb + count, *a = cr + count, *b = a + count, *mean = b + count,
          *square = mean + count, *out = square + count, *scratch = out + count;
    int w = (int)width, h = (int)height;
    for (size_t row = 0; row < height; ++row)
        for (size_t x = 0; x < width; ++x) {
            uint8_t rgb[3];
            straight(source + row * stride + x * 4, rgb);
            size_t i = row * width + x;
            y[i] = 0.299f * rgb[0] + 0.587f * rgb[1] + 0.114f * rgb[2];
            cb[i] = rgb[2] - y[i];
            cr[i] = rgb[0] - y[i];
        }
    if (jpeg) {
        // The steps at JPEG's 8-pixel block edges, eased where they are small enough to be the blocks and not the picture.
        for (int pass = 0; pass < 2; ++pass) {
            int along = pass == 0 ? w : h, across = pass == 0 ? h : w;
            for (int line = 0; line < across; ++line)
                for (int edge = 8; edge + 1 < along; edge += 8) {
                    size_t step = pass == 0 ? 1 : width;
                    size_t at = pass == 0 ? (size_t)line * width + (size_t)edge : (size_t)edge * width + (size_t)line;
                    float gap = y[at] - y[at - step];
                    if (fabsf(gap) > 24) continue;
                    y[at - step] += gap * 0.33f; y[at] -= gap * 0.33f;
                    y[at - 2 * step] += gap * 0.12f; y[at + step] -= gap * 0.12f;
                }
        }
    }
    if (strength > 0) {
        // A guided filter on brightness: flat areas are averaged, while places that vary more than `eps` keep their edges.
        float spread = strength * 3.0f * (1.0f - preserve / 125.0f);
        float eps = spread * spread + 0.01f;
        int radius = strength > 6 ? 3 : 2;
        box_mean(y, mean, scratch, w, h, radius);
        for (size_t i = 0; i < count; ++i) square[i] = y[i] * y[i];
        box_mean(square, out, scratch, w, h, radius);
        for (size_t i = 0; i < count; ++i) {
            float variance = fmaxf(0, out[i] - mean[i] * mean[i]);
            a[i] = variance / (variance + eps);
            b[i] = mean[i] * (1 - a[i]);
        }
        box_mean(a, mean, scratch, w, h, radius);
        box_mean(b, out, scratch, w, h, radius);
        for (size_t i = 0; i < count; ++i) y[i] = mean[i] * y[i] + out[i];
    }
    if (color > 0) {
        int radius = 1 + (int)(color / 12.0f);
        float share = clamp_unit(color / 60.0f);
        float *channels[2] = { cb, cr };
        for (int c = 0; c < 2; ++c) {
            box_mean(channels[c], mean, scratch, w, h, radius);
            box_mean(mean, out, scratch, w, h, radius);
            for (size_t i = 0; i < count; ++i) channels[c][i] += (out[i] - channels[c][i]) * share;
        }
    }
    if (sharpen > 0) {
        box_mean(y, mean, scratch, w, h, 1);
        for (size_t i = 0; i < count; ++i) out[i] = y[i] + (y[i] - mean[i]) * sharpen / 100.0f * 1.5f;
        memcpy(y, out, sizeof(float) * count);
    }
    for (size_t row = 0; row < height; ++row)
        for (size_t x = 0; x < width; ++x) {
            size_t i = row * width + x;
            float r = y[i] + cr[i], blue = y[i] + cb[i];
            store(destination + row * stride + x * 4, r, (y[i] - 0.299f * r - 0.114f * blue) / 0.587f, blue,
                  source[row * stride + x * 4 + 3]);
        }
    free(planes);
}

// MARK: Pixelate

void filter_color_halftone(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                           float max_radius, const float *angles) {
    float radius = fmaxf(4, max_radius), spacing = radius * 1.41421356f;
    int w = (int)width, h = (int)height;
    float turns[6];
    for (int c = 0; c < 3; ++c) {
        turns[c * 2] = cosf(angles[c] * (float)M_PI / 180); turns[c * 2 + 1] = sinf(angles[c] * (float)M_PI / 180);
    }
    const float *turn = turns;
    in_rows(height, ^(size_t first, size_t end) {
        for (int y = (int)first; y < (int)end; ++y)
            for (int x = 0; x < w; ++x) {
                const uint8_t *from = source + (size_t)y * stride + (size_t)x * 4;
                float value[3];
                for (int c = 0; c < 3; ++c) {
                    float cs = turn[c * 2], sn = turn[c * 2 + 1];
                    float u = ((x + 0.5f) * cs + (y + 0.5f) * sn) / spacing, v = (-(x + 0.5f) * sn + (y + 0.5f) * cs) / spacing;
                    float ink = 0;
                    // The pixel may be inside the dot of its own cell or a neighbor's.
                    for (int j = -1; j <= 1; ++j)
                        for (int i = -1; i <= 1; ++i) {
                            float cu = (floorf(u) + i + 0.5f) * spacing, cv = (floorf(v) + j + 0.5f) * spacing;
                            int sx = clamp_int((int)(cu * cs - cv * sn), 0, w - 1), sy = clamp_int((int)(cu * sn + cv * cs), 0, h - 1);
                            uint8_t rgb[3];
                            straight(source + (size_t)sy * stride + (size_t)sx * 4, rgb);
                            float dot = radius * sqrtf(1 - rgb[c] / 255.0f);
                            float gap = hypotf(u * spacing - cu, v * spacing - cv);
                            if (dot > 0) ink = fmaxf(ink, clamp_unit(dot - gap + 0.5f));
                        }
                    value[c] = 255 * (1 - ink);
                }
                store(destination + (size_t)y * stride + (size_t)x * 4, value[0], value[1], value[2], from[3]);
            }
    });
}

// The nearest of the points scattered one to a grid square of `cell`, and its square.
static inline void nearest_point(int x, int y, int cell, uint32_t seed, int *gx, int *gy, float *px, float *py, float *gap) {
    int cx = x / cell, cy = y / cell;
    float best = 1e30f;
    for (int j = cy - 2; j <= cy + 2; ++j)
        for (int i = cx - 2; i <= cx + 2; ++i) {
            float sx = (i + unit2(i, j, seed)) * cell, sy = (j + unit2(i, j, seed ^ 0x5bd1e995U)) * cell;
            float d = (sx - x - 0.5f) * (sx - x - 0.5f) + (sy - y - 0.5f) * (sy - y - 0.5f);
            if (d < best) { best = d; *gx = i; *gy = j; *px = sx; *py = sy; }
        }
    *gap = sqrtf(best);
}

void filter_crystallize(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                        int cell, uint32_t seed) {
    if (cell < 3) cell = 3;
    // A grid square beyond every edge, whose points reach in.
    int columns = (int)width / cell + 5, rows = (int)height / cell + 5;
    size_t cells = (size_t)columns * (size_t)rows;
    uint64_t *sums = calloc(cells * 5, sizeof(uint64_t));
    int32_t *owner = malloc(sizeof(int32_t) * width * height);
    if (!sums || !owner) { free(sums); free(owner); memcpy(destination, source, stride * height); return; }
    in_rows(height, ^(size_t first, size_t end) {
        for (size_t y = first; y < end; ++y)
            for (size_t x = 0; x < width; ++x) {
                int gx = 0, gy = 0; float px, py, gap;
                nearest_point((int)x, (int)y, cell, seed, &gx, &gy, &px, &py, &gap);
                owner[y * width + x] = (gy + 2) * columns + gx + 2;
            }
    });
    for (size_t y = 0; y < height; ++y)
        for (size_t x = 0; x < width; ++x) {
            uint64_t *sum = sums + (size_t)owner[y * width + x] * 5;
            for (int c = 0; c < 4; ++c) sum[c] += source[y * stride + x * 4 + c];
            sum[4] += 1;
        }
    for (size_t y = 0; y < height; ++y)
        for (size_t x = 0; x < width; ++x) {
            uint64_t *sum = sums + (size_t)owner[y * width + x] * 5;
            for (int c = 0; c < 4; ++c) destination[y * stride + x * 4 + c] = (uint8_t)((sum[c] + sum[4] / 2) / sum[4]);
        }
    free(sums); free(owner);
}

// Each pixel takes the average of whichever 3×3 square touching it varies least, which gathers like colors into facets.
void filter_facet(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride) {
    int w = (int)width, h = (int)height;
    in_rows(height, ^(size_t first, size_t end) {
        for (int y = (int)first; y < (int)end; ++y)
            for (int x = 0; x < w; ++x) {
                float best = 1e30f, chosen[4] = {0, 0, 0, 0};
                for (int q = 0; q < 4; ++q) {
                    int left = q & 1 ? x : x - 2, top = q & 2 ? y : y - 2;
                    float sum[4] = {0, 0, 0, 0}, light = 0, square = 0;
                    for (int j = top; j < top + 3; ++j)
                        for (int i = left; i < left + 3; ++i) {
                            const uint8_t *p = source + (size_t)clamp_int(j, 0, h - 1) * stride + (size_t)clamp_int(i, 0, w - 1) * 4;
                            for (int c = 0; c < 4; ++c) sum[c] += p[c];
                            float l = luma(p); light += l; square += l * l;
                        }
                    float variance = square / 9 - (light / 9) * (light / 9);
                    if (variance < best) { best = variance; for (int c = 0; c < 4; ++c) chosen[c] = sum[c] / 9; }
                }
                uint8_t *to = destination + (size_t)y * stride + (size_t)x * 4;
                for (int c = 0; c < 4; ++c) to[c] = (uint8_t)(chosen[c] + 0.5f);
            }
    });
}

// Four copies, each moved 4 pixels diagonally, averaged.
void filter_fragment(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride) {
    int w = (int)width, h = (int)height;
    in_rows(height, ^(size_t first, size_t end) {
        for (int y = (int)first; y < (int)end; ++y)
            for (int x = 0; x < w; ++x) {
                int sum[4] = {0, 0, 0, 0};
                for (int q = 0; q < 4; ++q) {
                    int sx = clamp_int(x + (q & 1 ? 4 : -4), 0, w - 1), sy = clamp_int(y + (q & 2 ? 4 : -4), 0, h - 1);
                    for (int c = 0; c < 4; ++c) sum[c] += source[(size_t)sy * stride + (size_t)sx * 4 + c];
                }
                for (int c = 0; c < 4; ++c) destination[(size_t)y * stride + (size_t)x * 4 + c] = (uint8_t)((sum[c] + 2) / 4);
            }
    });
}

void filter_mezzotint(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                      int type, uint32_t seed) {
    type = clamp_int(type, 0, 9);
    int w = (int)width;
    in_rows(height, ^(size_t first, size_t end) {
        for (int y = (int)first; y < (int)end; ++y)
            for (int x = 0; x < w; ++x) {
                const uint8_t *from = source + (size_t)y * stride + (size_t)x * 4;
                uint8_t rgb[3];
                straight(from, rgb);
                float value[3];
                for (int c = 0; c < 3; ++c) {
                    uint32_t key = seed + (uint32_t)c * 0x9e3779b9U;
                    float threshold;
                    if (type == 0) threshold = unit2(x, y, key);
                    else if (type == 1) threshold = unit2(x / 2, y / 2, key);
                    // Grainy: clumps with single pixels breaking them up.
                    else if (type == 2) threshold = 0.6f * unit2(x / 2, y / 2, key) + 0.4f * unit2(x, y, key ^ 0x1234U);
                    else if (type == 3) threshold = unit2(x / 4, y / 4, key);
                    else {
                        // Runs along a line, or down a diagonal, each row's started somewhere of its own.
                        int length = type % 3 == 1 ? 4 : type % 3 == 2 ? 9 : 18;
                        int line = type < 7 ? y : x + y, along = type < 7 ? x : x;
                        int start = (int)(hash2(line, c, key) % (uint32_t)length);
                        threshold = unit2((along + start) / length, line, key);
                    }
                    value[c] = rgb[c] / 255.0f > threshold ? 255 : 0;
                }
                store(destination + (size_t)y * stride + (size_t)x * 4, value[0], value[1], value[2], from[3]);
            }
    });
}

void filter_mosaic(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride, int cell) {
    if (cell < 2) cell = 2;
    size_t size = (size_t)cell;
    in_rows((height + size - 1) / size, ^(size_t first, size_t end) {
        for (size_t row = first; row < end; ++row)
            for (size_t left = 0; left < width; left += size) {
                size_t right = left + size < width ? left + size : width, top = row * size;
                size_t bottom = top + size < height ? top + size : height;
                uint64_t sum[4] = {0, 0, 0, 0}, count = (right - left) * (bottom - top);
                for (size_t y = top; y < bottom; ++y)
                    for (size_t x = left; x < right; ++x)
                        for (int c = 0; c < 4; ++c) sum[c] += source[y * stride + x * 4 + c];
                for (size_t y = top; y < bottom; ++y)
                    for (size_t x = left; x < right; ++x)
                        for (int c = 0; c < 4; ++c) destination[y * stride + x * 4 + c] = (uint8_t)((sum[c] + count / 2) / count);
            }
    });
}

void filter_pointillize(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                        int cell, const float *background, uint32_t seed) {
    if (cell < 3) cell = 3;
    int w = (int)width, h = (int)height;
    float canvas[3] = { background[0] * 255, background[1] * 255, background[2] * 255 };
    const float *paper = canvas;
    in_rows(height, ^(size_t first, size_t end) {
        for (int y = (int)first; y < (int)end; ++y)
            for (int x = 0; x < w; ++x) {
                float value[3] = { paper[0], paper[1], paper[2] }, dot = cell * 0.62f;
                int cx = x / cell, cy = y / cell;
                // Dots painted over one another, each in the color under its middle.
                for (int j = cy - 2; j <= cy + 2; ++j)
                    for (int i = cx - 2; i <= cx + 2; ++i) {
                        float sx = (i + unit2(i, j, seed)) * cell, sy = (j + unit2(i, j, seed ^ 0x5bd1e995U)) * cell;
                        float cover = clamp_unit(dot - hypotf(sx - x - 0.5f, sy - y - 0.5f) + 0.5f);
                        if (cover <= 0) continue;
                        uint8_t rgb[3];
                        straight(source + (size_t)clamp_int((int)sy, 0, h - 1) * stride + (size_t)clamp_int((int)sx, 0, w - 1) * 4, rgb);
                        for (int c = 0; c < 3; ++c) value[c] += (rgb[c] - value[c]) * cover;
                    }
                store(destination + (size_t)y * stride + (size_t)x * 4, value[0], value[1], value[2],
                      source[(size_t)y * stride + (size_t)x * 4 + 3]);
            }
    });
}

// MARK: Render

// Smooth noise 0–1 between random values on a unit grid.
static inline float value_noise(float x, float y, uint32_t seed) {
    float fx = floorf(x), fy = floorf(y);
    int ix = (int)fx, iy = (int)fy;
    float tx = x - fx, ty = y - fy;
    tx = tx * tx * (3 - 2 * tx); ty = ty * ty * (3 - 2 * ty);
    float top = unit2(ix, iy, seed) + (unit2(ix + 1, iy, seed) - unit2(ix, iy, seed)) * tx;
    float bottom = unit2(ix, iy + 1, seed) + (unit2(ix + 1, iy + 1, seed) - unit2(ix, iy + 1, seed)) * tx;
    return top + (bottom - top) * ty;
}

void filter_clouds(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                   const float *foreground, const float *background, int difference, uint32_t seed) {
    float inks[6];
    for (int c = 0; c < 3; ++c) { inks[c] = foreground[c] * 255; inks[c + 3] = background[c] * 255; }
    const float *ink = inks;
    in_rows(height, ^(size_t first, size_t end) {
        for (size_t y = first; y < end; ++y)
            for (size_t x = 0; x < width; ++x) {
                // Eight octaves from broad 256-pixel billows down to 2-pixel grain, each half as strong as the last.
                float sum = 0, total = 0, weight = 1, cell = 256;
                for (int octave = 0; octave < 8; ++octave) {
                    uint32_t key = seed + (uint32_t)octave * 0x632be5abU;
                    // Each octave turned a little, so the grids don't line up into squares.
                    float a = octave * 0.7f, cs = cosf(a), sn = sinf(a);
                    float u = (x * cs - y * sn) / cell, v = (x * sn + y * cs) / cell;
                    sum += value_noise(u, v, key) * weight;
                    total += weight; weight *= 0.55f; cell *= 0.5f;
                }
                float t = clamp_unit((sum / total - 0.5f) * 2.1f + 0.5f);
                float value[3];
                for (int c = 0; c < 3; ++c) value[c] = ink[c + 3] + (ink[c] - ink[c + 3]) * t;
                if (difference) {
                    const uint8_t *from = source + y * stride + x * 4;
                    // What shows there, clear counting as black.
                    for (int c = 0; c < 3; ++c) value[c] = fabsf(value[c] - from[c]);
                }
                store(destination + y * stride + x * 4, value[0], value[1], value[2], 255);
            }
    });
}

// `value` at `at`, on a line through `points` (pairs of a setting and what it gives), held past its ends.
static float along_curve(float at, const float (*points)[2], int count) {
    if (at <= points[0][0]) return points[0][1];
    for (int i = 1; i < count; ++i)
        if (at <= points[i][0])
            return points[i - 1][1] + (points[i][1] - points[i - 1][1]) * (at - points[i - 1][0]) / (points[i][0] - points[i - 1][0]);
    return points[count - 1][1];
}

void filter_fibers(uint8_t *destination, size_t width, size_t height, size_t stride, float variance, float strength,
                   const float *foreground, const float *background, uint32_t seed) {
    float inks[6];
    for (int c = 0; c < 3; ++c) { inks[c] = foreground[c] * 255; inks[c + 3] = background[c] * 255; }
    const float *ink = inks;
    // As Photoshop's behaves: at variance 1 a pale wash of long soft streaks, hardly any foreground in it; by 20 half
    // foreground, mottled and streaked; from there the fibers get shorter, finer and harder edged. Strength draws them
    // out into thin separate hairs, and has done all it does by about 20.
    static const float widths[][2] = {{1, 14}, {20, 11}, {40, 6}, {60, 3}, {64, 2.8f}};
    static const float lengths[][2] = {{1, 220}, {20, 90}, {40, 30}, {60, 11}, {64, 10}};
    static const float contrasts[][2] = {{1, 0.16f}, {8, 1}, {20, 1.9f}, {40, 2.3f}, {64, 3.2f}};
    static const float shares[][2] = {{1, 0.03f}, {6, 0.3f}, {14, 0.5f}, {64, 0.5f}};
    float hairs = clamp_unit((strength - 1) / 19.0f);
    float wide = along_curve(variance, widths, 5), tall = along_curve(variance, lengths, 5);
    wide += (1.0f - wide) * hairs;
    tall += (fmaxf(16, tall * 0.5f) - tall) * hairs;
    float contrast = along_curve(variance, contrasts, 5) * (1 + hairs * 0.4f), share = along_curve(variance, shares, 4);
    in_rows(height, ^(size_t first, size_t end) {
        for (size_t y = first; y < end; ++y)
            for (size_t x = 0; x < width; ++x) {
                // Nudged sideways by fine noise, which frays the edges of the fibers.
                float fx = x + (value_noise(x / 3.0f, y / 3.0f, seed ^ 0x51U) - 0.5f) * (3.0f - 2.4f * hairs);
                float strands = value_noise(fx / wide, y / tall, seed ^ 0x11U);
                float finer = value_noise(fx / fmaxf(1, wide * 0.4f), y / fmaxf(2, tall * 0.35f), seed ^ 0x22U);
                float clumps = value_noise(fx / (wide * 4 + 6), y / (tall * 2), seed ^ 0x33U);
                float tufts = value_noise(fx / 3.0f, y / 6.0f, seed ^ 0x55U);
                float grain = value_noise(fx / 1.1f, y / 2.0f, seed ^ 0x44U);
                float v = strands * (0.31f + 0.34f * hairs) + finer * 0.18f + clumps * (0.2f - 0.12f * hairs)
                    + tufts * (0.17f - 0.14f * hairs) + grain * (0.14f - 0.02f * hairs);
                float t = clamp_unit(share + (v - 0.5f) * contrast * (share < 0.2f ? 1 : 1.35f));
                store(destination + y * stride + x * 4, ink[3] + (ink[0] - ink[3]) * t, ink[4] + (ink[1] - ink[4]) * t,
                      ink[5] + (ink[2] - ink[5]) * t, 255);
            }
    });
}

typedef struct {
    // Where along the line from the light through the picture's middle: 0 at the light, 2 as far again past the middle.
    float along;
    // As a share of the picture's diagonal.
    float radius;
    float red, green, blue;
    // 0 a soft disc, 1 a ring.
    int ring;
} Flare;

void filter_lens_flare(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                       double x, double y, double brightness, int lens) {
    static const Flare zoom[] = {
        {0.00f, 0.055f, 0.55f, 0.16f, 0.12f, 1}, {0.28f, 0.012f, 0.35f, 0.18f, 0.10f, 0}, {0.48f, 0.043f, 0.22f, 0.16f, 0.03f, 0},
        {0.55f, 0.020f, 0.30f, 0.32f, 0.14f, 0}, {0.70f, 0.066f, 0.06f, 0.15f, 0.04f, 0}, {0.80f, 0.125f, 0.07f, 0.04f, 0.14f, 1},
    };
    static const Flare wide[] = {
        {0.00f, 0.090f, 0.30f, 0.20f, 0.10f, 1}, {0.40f, 0.018f, 0.35f, 0.25f, 0.08f, 0}, {0.75f, 0.030f, 0.10f, 0.25f, 0.20f, 0},
        {1.30f, 0.055f, 0.08f, 0.10f, 0.26f, 0}, {1.60f, 0.024f, 0.30f, 0.12f, 0.24f, 0}, {1.90f, 0.100f, 0.12f, 0.08f, 0.04f, 1},
    };
    static const Flare tele[] = {
        {0.00f, 0.120f, 0.34f, 0.20f, 0.08f, 1}, {0.90f, 0.050f, 0.20f, 0.12f, 0.04f, 0}, {1.45f, 0.085f, 0.08f, 0.14f, 0.16f, 0},
        {2.00f, 0.160f, 0.08f, 0.06f, 0.12f, 1},
    };
    static const Flare movie[] = {
        {0.00f, 0.040f, 0.20f, 0.30f, 0.60f, 1}, {0.50f, 0.014f, 0.10f, 0.25f, 0.55f, 0}, {1.20f, 0.028f, 0.08f, 0.16f, 0.45f, 0},
        {1.70f, 0.052f, 0.06f, 0.12f, 0.36f, 0}, {2.10f, 0.018f, 0.20f, 0.30f, 0.60f, 0},
    };
    const Flare *sets[] = { zoom, wide, tele, movie };
    const int sizes[] = { 6, 6, 4, 5 };
    lens = clamp_int(lens, 0, 3);
    const Flare *flares = sets[lens];
    int count = sizes[lens];
    float power = (float)brightness / 100.0f;
    float diagonal = hypotf((float)width, (float)height);
    float cx = (float)x, cy = (float)y;
    float ax = width / 2.0f - cx, ay = height / 2.0f - cy;
    in_rows(height, ^(size_t first, size_t end) {
        for (size_t row = first; row < end; ++row)
            for (size_t column = 0; column < width; ++column) {
                float px = column + 0.5f, py = row + 0.5f;
                float dx = px - cx, dy = py - cy, away = hypotf(dx, dy) / diagonal;
                // The hot center, its glow, and the wider warm haze about it.
                float core = expf(-(away * away) / (0.018f * 0.018f * power));
                float glow = expf(-away / (0.055f * power)) * 0.55f;
                float haze = expf(-(away * away) / (0.22f * 0.22f)) * 0.10f;
                float light[3] = { core + glow + haze, core * 0.95f + glow * 0.72f + haze * 0.7f, core * 0.9f + glow * 0.68f + haze * 0.5f };
                // Fine rays round the center.
                float angle = atan2f(dy, dx);
                float ray = powf(value_noise(angle * 28.0f, 0.5f, 7U + (uint32_t)lens), 6.0f) * expf(-away / (0.16f * power)) * 0.35f;
                light[0] += ray; light[1] += ray * 0.85f; light[2] += ray * 0.75f;
                // Movie Prime's long blue streak across the frame.
                if (lens == 3) {
                    float streak = expf(-fabsf(dy) / (diagonal * 0.0035f)) * expf(-fabsf(dx) / (diagonal * 0.38f * power));
                    light[0] += streak * 0.25f; light[1] += streak * 0.45f; light[2] += streak;
                }
                // 105mm Prime's six-pointed star.
                if (lens == 2) {
                    float star = powf(fabsf(cosf(angle * 3.0f)), 160.0f) * expf(-away / (0.12f * power)) * 0.4f;
                    light[0] += star; light[1] += star * 0.9f; light[2] += star * 0.7f;
                }
                for (int i = 0; i < count; ++i) {
                    Flare f = flares[i];
                    float fx = cx + ax * f.along, fy = cy + ay * f.along;
                    float reach = f.radius * diagonal;
                    float d = hypotf(px - fx, py - fy) / reach;
                    float share;
                    if (f.ring) share = expf(-(d - 1) * (d - 1) / 0.006f) * 0.8f + (d < 1 ? d * d * d * 0.25f : 0);
                    // A disc brighter toward its rim, with a soft edge.
                    else share = clamp_unit((1 - d) * reach / 3.0f + 0.5f) * (0.45f + 0.55f * d * d);
                    light[0] += share * f.red; light[1] += share * f.green; light[2] += share * f.blue;
                }
                const uint8_t *from = source + row * stride + column * 4;
                uint8_t *to = destination + row * stride + column * 4;
                // Added as light (screen), over black where the layer is clear.
                for (int c = 0; c < 3; ++c) {
                    float add = clamp_unit(light[c] * power);
                    to[c] = (uint8_t)(from[c] + (255 - from[c]) * add + 0.5f);
                }
                to[3] = 255;
            }
    });
}

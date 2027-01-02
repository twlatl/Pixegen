#ifndef FilterPixels_h
#define FilterPixels_h
#include <stdint.h>
#include <stddef.h>

// The Noise, Pixelate and Render filters. Pixels are premultiplied RGBA, 4 bytes each, `stride` bytes per row, top row
// first. `source` and `destination` are separate buffers of the same layout. Random patterns depend only on position
// and `seed`, so the same seed draws the same picture.

// Noise. Median over a disc of `radius` pixels; with a `threshold` above 0, only pixels further from the median than it
// (in levels, on any channel) take it, which is Dust & Scratches. Alpha is kept.
void filter_median(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                   int radius, int threshold);
// A 3×3 median everywhere but on edges.
void filter_despeckle(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride);
// Strength 0–10; the percentages 0–100.
void filter_reduce_noise(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                         float strength, float preserve, float color, float sharpen, int jpeg);

// Pixelate.
// `angles`: the screen angle in degrees for red, green and blue.
void filter_color_halftone(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                           float max_radius, const float *angles);
void filter_crystallize(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                        int cell, uint32_t seed);
void filter_facet(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride);
void filter_fragment(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride);
// `type` 0–9: Fine, Medium, Grainy and Coarse Dots; Short, Medium and Long Lines; Short, Medium and Long Strokes.
void filter_mezzotint(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                      int type, uint32_t seed);
void filter_mosaic(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride, int cell);
// `background` is red, green, blue 0–1: the canvas between the dots.
void filter_pointillize(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                        int cell, const float *background, uint32_t seed);

// Render. `foreground` and `background` are red, green, blue 0–1.
// `difference`: the clouds' difference from what is there, rather than the clouds alone.
void filter_clouds(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                   const float *foreground, const float *background, int difference, uint32_t seed);
// `variance` and `strength` 1–64.
void filter_fibers(uint8_t *destination, size_t width, size_t height, size_t stride, float variance, float strength,
                   const float *foreground, const float *background, uint32_t seed);
// Light added at (`x`, `y`) in pixels. `brightness` 10–300; `lens` 0–3: 50–300mm Zoom, 35mm Prime, 105mm Prime,
// Movie Prime. Clear pixels become black before the light lands on them.
void filter_lens_flare(const uint8_t *source, uint8_t *destination, size_t width, size_t height, size_t stride,
                       double x, double y, double brightness, int lens);
#endif

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The hidden-cover veil, drawn on the GPU. `MosaicVeil` in ProtectedCover.swift feeds it; the
// layers and their numbers follow the Core Graphics version this replaced, so the look stays
// the same while the CPU does almost nothing per frame.

namespace mosaic {

uint mix32(uint x) {
    x ^= x >> 16; x *= 0x7feb352du;
    x ^= x >> 15; x *= 0x846ca68bu;
    x ^= x >> 16;
    return x;
}

/// A value in 0..<1 for a pair of integers.
float noise(int a, int b, uint seed) {
    uint h = mix32(uint(a) * 0x9e3779b1u ^ mix32(uint(b) + seed));
    return float(h >> 8) * (1.0 / 16777216.0);
}

/// Nearest distance from `x` to an inner grid line (lines at 1…lines × step).
float seamDistance(float x, float step, float lines) {
    float k = clamp(round(x / step), 1.0, max(lines, 1.0));
    return abs(x - k * step);
}

}

/// - Parameters:
///   - size: the view's size in points.
///   - t: seconds on the shared clock.
///   - scale: pixels per point, for antialiasing.
///   - seed: the cover's seed, split into two 16-bit halves.
///   - grid: palette columns and rows.
///   - colors: RGB per palette cell, row-major.
///   - centers: blob centres per palette cell, in 0…1 of the view.
///   - drift: the three dust layers' offsets in points, x and y each.
[[ stitchable ]] half4 mosaicVeil(float2 position, half4 input,
                                  float2 size, float t, float scale, float2 seed, float2 grid,
                                  device const float *colors, int colorCount,
                                  device const float *centers, int centerCount,
                                  device const float *drift, int driftCount) {
    uint seed32 = uint(seed.x) | (uint(seed.y) << 16);
    int cellCount = min(int(grid.x * grid.y), min(colorCount / 3, centerCount / 2));
    float aa = max(scale, 1.0);

    // Base: the palette's average, darkened.
    float3 average = float3(0);
    for (int i = 0; i < cellCount; i++) {
        average += float3(colors[i * 3], colors[i * 3 + 1], colors[i * 3 + 2]);
    }
    float3 c = average / max(float(cellCount), 1.0) * 0.7;

    // Soft discs of each cell's colour wandering around their cell, painted in order.
    float radius = max(size.x / grid.x, size.y / grid.y) * 1.05;
    for (int i = 0; i < cellCount; i++) {
        float2 center = float2(centers[i * 2], centers[i * 2 + 1]) * size;
        float u = length(position - center) / radius;
        float a = u < 0.45 ? mix(0.95, 0.55, u / 0.45) : (u < 1.0 ? mix(0.55, 0.0, (u - 0.45) / 0.55) : 0.0);
        c = mix(c, float3(colors[i * 3], colors[i * 3 + 1], colors[i * 3 + 2]), a);
    }

    // Fine square tiles that slowly brighten and darken: about 36 along the long side.
    float tile = min(7.0, max(3.0, max(size.x, size.y) / 36.0));
    int2 cell = int2(floor(position / tile));
    float n = mosaic::noise(cell.x, cell.y + 7919, seed32);
    float wave = sin(t * (0.5 + n * 0.7) + n * 40.0);
    if (wave > 0.55)       c = mix(c, float3(1), 0.10);
    else if (wave > 0.1)   c = mix(c, float3(1), 0.04);
    else if (wave < -0.55) c = mix(c, float3(0), 0.11);
    else                   c = mix(c, float3(0), 0.04);

    // Hairline seams between the tiles, half a point wide.
    float2 lines = ceil(size / tile) - 1.0;
    float seam = min(mosaic::seamDistance(position.x, tile, lines.x),
                     mosaic::seamDistance(position.y, tile, lines.y));
    c = mix(c, float3(0), 0.035 * clamp((0.25 - seam) * aa + 0.5, 0.0, 1.0));

    c = mix(c, float3(0), 0.16);

    // Dust: three layers drifting their own way, one speck per grid cell in each.
    float area = size.x * size.y;
    float count = clamp(area / 110.0, 36.0, 700.0);
    float spacing = sqrt(3.0 * area / count);
    int layers = min(3, driftCount / 2);
    for (int l = 0; l < layers; l++) {
        float2 q = position + float2(drift[l * 2], drift[l * 2 + 1]);
        int2 id = int2(floor(q / spacing));
        int key = (id.x & 255) | ((id.y & 255) << 8);
        float a = mosaic::noise(key, 11 + l * 8, seed32);
        float b = mosaic::noise(key, 12 + l * 8, seed32);
        float s = mosaic::noise(key, 13 + l * 8, seed32);
        float p = mosaic::noise(key, 14 + l * 8, seed32);
        float twinkle = sin(t * (1.2 + s * 2.6) + p * 30.0);
        if (twinkle <= -0.5) continue;
        float level = twinkle > 0.6 ? 0.95 : (twinkle > 0.05 ? 0.6 : 0.28);
        float d = 0.7 + s * 0.9 + (twinkle > 0.6 ? 0.35 : 0.0);
        float2 wobble = float2(sin(t * 0.7 + p * 20.0), cos(t * 0.6 + a * 13.0)) * spacing * 0.1;
        float2 speck = (float2(id) + 0.25 + 0.5 * float2(a, b)) * spacing + wobble;
        float coverage = clamp((d * 0.5 - length(q - speck)) * aa + 0.5, 0.0, 1.0);
        c = mix(c, float3(1), level * coverage);
    }

    return half4(half3(c) * input.a, input.a);
}

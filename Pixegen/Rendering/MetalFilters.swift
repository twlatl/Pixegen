import Foundation
import Metal
import simd

/// The Noise, Pixelate and Render filters' heavy ones on the GPU: the same pictures as `FilterPixels.c` draws, from the
/// same random patterns, fast enough to follow a slider. The C stays for a Mac without Metal, for the filters quick
/// enough on the CPU (Facet, Fragment, Mosaic) and for a Median too wide to count sample by sample.
nonisolated final class MetalFilters: @unchecked Sendable {
    static let shared: MetalFilters? = try? MetalFilters()

    /// The widest Median the GPU counts; past it the CPU's sliding histogram is the quicker.
    static let widestMedian = 2

    struct Parameters {
        var foreground = SIMD4<Float>.zero
        var background = SIMD4<Float>.zero
        var values = SIMD4<Float>.zero
        var angles = SIMD4<Float>.zero
        var width: UInt32 = 0
        var height: UInt32 = 0
        var seed: UInt32 = 0
        var mode: Int32 = 0
        var size: Int32 = 0
        var columns: Int32 = 0
    }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipelines: [String: MTLComputePipelineState]

    private static let names = ["median", "despeckle", "deblock", "split", "boxRows", "boxColumns", "guideStart", "guideSquare",
                                "guideApply", "chromaMix", "sharpen", "merge", "halftone", "crystalOwners",
                                "crystalFill", "mezzotint", "pointillize", "clouds", "fibers", "lensFlare"]

    private init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw ExportError.render }
        let library = try device.makeLibrary(source: Self.source, options: nil)
        var pipelines: [String: MTLComputePipelineState] = [:]
        for name in Self.names {
            guard let function = library.makeFunction(name: name) else { throw ExportError.render }
            pipelines[name] = try device.makeComputePipelineState(function: function)
        }
        self.device = device; self.queue = queue; self.pipelines = pipelines
    }

    /// One picture's buffers and the commands drawing it.
    private struct Pass {
        let filters: MetalFilters
        let encoder: MTLComputeCommandEncoder
        var parameters: Parameters

        /// Runs `name` over `threads`, its buffers in order, the parameters last.
        func run(_ name: String, _ buffers: [MTLBuffer], threads: MTLSize? = nil, _ change: (inout Parameters) -> Void = { _ in }) {
            guard let pipeline = filters.pipelines[name] else { return }
            var values = parameters
            change(&values)
            encoder.setComputePipelineState(pipeline)
            for (index, buffer) in buffers.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index) }
            encoder.setBytes(&values, length: MemoryLayout<Parameters>.stride, index: buffers.count)
            encoder.dispatchThreads(threads ?? MTLSize(width: Int(values.width), height: Int(values.height), depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: pipeline.threadExecutionWidth,
                                                                   height: max(1, pipeline.maxTotalThreadsPerThreadgroup / pipeline.threadExecutionWidth),
                                                                   depth: 1))
        }

        func scratch(_ bytes: Int) -> MTLBuffer? { filters.device.makeBuffer(length: bytes, options: .storageModePrivate) }
    }

    /// Draws `kind` from `source` into `destination`, both `width` × `height` premultiplied RGBA with no padding between
    /// rows. False when this is one for the CPU, or the GPU couldn't, leaving `destination` to be drawn there.
    func draw(_ kind: FilterKind, from source: UnsafePointer<UInt8>, into destination: UnsafeMutablePointer<UInt8>,
              width: Int, height: Int, parameters base: Parameters) -> Bool {
        let count = width * height, bytes = count * 4
        guard count > 0, bytes <= device.maxBufferLength else { return false }
        switch kind {
        case .median, .dustAndScratches: guard base.size <= Int32(Self.widestMedian) else { return false }
        case .despeckle, .reduceNoise, .colorHalftone, .crystallize, .mezzotint, .pointillize, .clouds, .differenceClouds,
             .fibers, .lensFlare: break
        default: return false
        }
        guard let input = device.makeBuffer(bytes: source, length: bytes, options: .storageModeShared),
              let output = device.makeBuffer(length: bytes, options: .storageModeShared),
              let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return false }
        var parameters = base
        parameters.width = UInt32(width)
        parameters.height = UInt32(height)
        let pass = Pass(filters: self, encoder: encoder, parameters: parameters)
        var encoded = true
        switch kind {
        case .median, .dustAndScratches: pass.run("median", [input, output])
        case .despeckle:
            if let median = pass.scratch(bytes) {
                pass.run("median", [input, median]) { $0.size = 1; $0.mode = 0 }
                pass.run("despeckle", [input, median, output])
            } else { encoded = false }
        case .reduceNoise: encoded = reduceNoise(pass, input, output, count: count)
        case .colorHalftone: pass.run("halftone", [input, output])
        case .crystallize:
            let cell = max(3, Int(parameters.size))
            let columns = width / cell + 5, cells = columns * (height / cell + 5)
            if let sums = device.makeBuffer(length: cells * 5 * 4, options: .storageModeShared), let owners = pass.scratch(count * 4) {
                memset(sums.contents(), 0, sums.length)
                pass.run("crystalOwners", [input, owners, sums]) { $0.columns = Int32(columns) }
                pass.run("crystalFill", [output, owners, sums])
            } else { encoded = false }
        case .mezzotint: pass.run("mezzotint", [input, output])
        case .pointillize: pass.run("pointillize", [input, output])
        case .clouds, .differenceClouds: pass.run("clouds", [input, output])
        case .fibers: pass.run("fibers", [output])
        case .lensFlare: pass.run("lensFlare", [input, output])
        default: encoded = false
        }
        encoder.endEncoding()
        guard encoded else { return false }
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else { return false }
        memcpy(destination, output.contents(), bytes)
        return true
    }

    /// `filter_reduce_noise`'s steps: brightness and color apart, a guided filter on the one and a blur on the other.
    private func reduceNoise(_ pass: Pass, _ input: MTLBuffer, _ output: MTLBuffer, count: Int) -> Bool {
        let size = count * 4
        let planes = (0..<10).compactMap { _ in pass.scratch(size) }
        guard planes.count == 10 else { return false }
        var y = planes[0], cb = planes[1], cr = planes[2]
        let a = planes[3], b = planes[4], mean = planes[5], square = planes[6], out = planes[7], scratch = planes[8]
        var spare = planes[9]
        let values = pass.parameters.values
        let strength = values.x, preserve = values.y, color = values.z, sharpen = values.w
        func box(_ from: MTLBuffer, _ to: MTLBuffer, _ radius: Int) {
            pass.run("boxRows", [from, scratch]) { $0.size = Int32(radius) }
            pass.run("boxColumns", [scratch, to]) { $0.size = Int32(radius) }
        }
        pass.run("split", [input, y, cb, cr])
        if pass.parameters.mode != 0 {
            pass.run("deblock", [y, spare]) { $0.mode = 0 }
            pass.run("deblock", [spare, y]) { $0.mode = 1 }
        }
        if strength > 0 {
            let spread = strength * 3 * (1 - preserve / 125)
            let radius = strength > 6 ? 3 : 2
            box(y, mean, radius)
            pass.run("guideSquare", [y, square])
            box(square, out, radius)
            pass.run("guideStart", [out, mean, a, b]) { $0.values.x = spread * spread + 0.01 }
            box(a, mean, radius)
            box(b, out, radius)
            pass.run("guideApply", [y, mean, out, spare])
            swap(&y, &spare)
        }
        if color > 0 {
            let radius = 1 + Int(color / 12), share = min(1, max(0, color / 60))
            for isRed in [false, true] {
                let channel = isRed ? cr : cb
                box(channel, mean, radius)
                box(mean, out, radius)
                pass.run("chromaMix", [channel, out, spare]) { $0.values.x = share }
                if isRed { swap(&cr, &spare) } else { swap(&cb, &spare) }
            }
        }
        if sharpen > 0 {
            box(y, mean, 1)
            pass.run("sharpen", [y, mean, spare]) { $0.values.x = sharpen / 100 * 1.5 }
            swap(&y, &spare)
        }
        pass.run("merge", [input, y, cb, cr, output])
        return true
    }

    // Compiled at first use by the system's Metal compiler, as the brush's is.
    private static let source = """
#include <metal_stdlib>
using namespace metal;

struct Parameters {
    float4 foreground;
    float4 background;
    float4 values;
    float4 angles;
    uint width;
    uint height;
    uint seed;
    int mode;
    int size;
    int columns;
};

static uint mixBits(uint x) {
    x ^= x >> 16; x *= 0x7feb352dU;
    x ^= x >> 15; x *= 0x846ca68bU;
    x ^= x >> 16;
    return x;
}
static uint hash2(int x, int y, uint seed) { return mixBits(seed ^ mixBits(uint(x) * 0x9e3779b9U ^ mixBits(uint(y) * 0x85ebca6bU))); }
static float unit2(int x, int y, uint seed) { return float(hash2(x, y, seed) >> 8) * (1.0f / 16777216.0f); }
static float clampUnit(float v) { return clamp(v, 0.0f, 1.0f); }

static uchar4 pixel(device const uchar4 *image, int x, int y, constant Parameters &p) {
    return image[clamp(y, 0, int(p.height) - 1) * int(p.width) + clamp(x, 0, int(p.width) - 1)];
}
static int3 straight(uchar4 v) {
    if (v.a == 255) return int3(v.rgb);
    if (v.a == 0) return int3(0);
    return min((int3(v.rgb) * 255 + int(v.a) / 2) / int(v.a), int3(255));
}
static uchar4 stored(float3 color, uint alpha) {
    float3 bytes = floor(saturate(color / 255.0f) * 255.0f + 0.5f);
    return uchar4(uchar3(floor(bytes * float(alpha) / 255.0f + 0.5f)), uchar(alpha));
}
static float luma(uchar4 v) { return 0.299f * v.r + 0.587f * v.g + 0.114f * v.b; }

// Each channel's median over the disc, found by halving the levels it could be.
kernel void median(device const uchar4 *source [[buffer(0)]], device uchar4 *destination [[buffer(1)]],
                   constant Parameters &p [[buffer(2)]], uint2 at [[thread_position_in_grid]]) {
    int radius = max(1, p.size), x = int(at.x), y = int(at.y);
    int3 samples[25];
    int count = 0;
    for (int dy = -radius; dy <= radius; ++dy) {
        int reach = int(floor(sqrt((radius + 0.5f) * (radius + 0.5f) - dy * dy)));
        for (int dx = -reach; dx <= reach; ++dx) samples[count++] = straight(pixel(source, x + dx, y + dy, p));
    }
    int3 low = int3(0), high = int3(255);
    for (int step = 0; step < 8; ++step) {
        int3 middle = (low + high) / 2, below = int3(0);
        for (int i = 0; i < count; ++i) below += int3(samples[i] <= middle);
        bool3 enough = below > count / 2;
        high = select(high, middle, enough);
        low = select(middle + 1, low, enough);
    }
    uchar4 from = pixel(source, x, y, p);
    int3 own = straight(from);
    bool differs = p.mode <= 0 || any(abs(low - own) > p.mode);
    destination[y * int(p.width) + x] = differs ? stored(float3(low), from.a) : from;
}

kernel void despeckle(device const uchar4 *source [[buffer(0)]], device const uchar4 *middle [[buffer(1)]],
                      device uchar4 *destination [[buffer(2)]], constant Parameters &p [[buffer(3)]],
                      uint2 at [[thread_position_in_grid]]) {
    int x = int(at.x), y = int(at.y);
    float left = 0, right = 0, above = 0, below = 0;
    for (int d = -1; d <= 1; ++d) {
        left += luma(pixel(source, x - 2, y + d, p));
        right += luma(pixel(source, x + 2, y + d, p));
        above += luma(pixel(source, x + d, y - 2, p));
        below += luma(pixel(source, x + d, y + 2, p));
    }
    int i = y * int(p.width) + x;
    destination[i] = length(float2(right - left, below - above)) / 3.0f > 48.0f ? source[i] : middle[i];
}

kernel void split(device const uchar4 *source [[buffer(0)]], device float *y [[buffer(1)]], device float *cb [[buffer(2)]],
                  device float *cr [[buffer(3)]], constant Parameters &p [[buffer(4)]], uint2 at [[thread_position_in_grid]]) {
    uint i = at.y * p.width + at.x;
    float3 c = float3(straight(source[i]));
    float light = 0.299f * c.r + 0.587f * c.g + 0.114f * c.b;
    y[i] = light; cb[i] = c.b - light; cr[i] = c.r - light;
}

// What the step at the block edge before `at` moves this pixel by, from the values as they were.
kernel void deblock(device const float *in [[buffer(0)]], device float *out [[buffer(1)]], constant Parameters &p [[buffer(2)]],
                    uint2 at [[thread_position_in_grid]]) {
    int along = p.mode == 0 ? int(at.x) : int(at.y), length = p.mode == 0 ? int(p.width) : int(p.height);
    int step = p.mode == 0 ? 1 : int(p.width), i = int(at.y * p.width + at.x);
    float value = in[i];
    // The nearest block edge, and where this pixel sits against it: -2 to 1.
    int edge = ((along + 2) / 8) * 8, place = along - edge;
    if (edge >= 8 && edge + 1 < length && place >= -2 && place <= 1) {
        int first = i - place * step;
        float gap = in[first] - in[first - step];
        if (fabs(gap) <= 24) value += place == -1 ? gap * 0.33f : place == 0 ? -gap * 0.33f : place == -2 ? gap * 0.12f : -gap * 0.12f;
    }
    out[i] = value;
}

kernel void boxRows(device const float *in [[buffer(0)]], device float *out [[buffer(1)]], constant Parameters &p [[buffer(2)]],
                    uint2 at [[thread_position_in_grid]]) {
    float sum = 0;
    for (int d = -p.size; d <= p.size; ++d) sum += in[int(at.y * p.width) + clamp(int(at.x) + d, 0, int(p.width) - 1)];
    out[at.y * p.width + at.x] = sum / (p.size * 2 + 1);
}
kernel void boxColumns(device const float *in [[buffer(0)]], device float *out [[buffer(1)]], constant Parameters &p [[buffer(2)]],
                       uint2 at [[thread_position_in_grid]]) {
    float sum = 0;
    for (int d = -p.size; d <= p.size; ++d) sum += in[clamp(int(at.y) + d, 0, int(p.height) - 1) * int(p.width) + int(at.x)];
    out[at.y * p.width + at.x] = sum / (p.size * 2 + 1);
}
kernel void guideSquare(device const float *y [[buffer(0)]], device float *square [[buffer(1)]], constant Parameters &p [[buffer(2)]],
                        uint2 at [[thread_position_in_grid]]) {
    uint i = at.y * p.width + at.x;
    square[i] = y[i] * y[i];
}
kernel void guideStart(device const float *squares [[buffer(0)]], device const float *mean [[buffer(1)]], device float *a [[buffer(2)]],
                       device float *b [[buffer(3)]], constant Parameters &p [[buffer(4)]], uint2 at [[thread_position_in_grid]]) {
    uint i = at.y * p.width + at.x;
    float variance = max(0.0f, squares[i] - mean[i] * mean[i]);
    a[i] = variance / (variance + p.values.x);
    b[i] = mean[i] * (1 - a[i]);
}
kernel void guideApply(device const float *y [[buffer(0)]], device const float *a [[buffer(1)]], device const float *b [[buffer(2)]],
                       device float *out [[buffer(3)]], constant Parameters &p [[buffer(4)]], uint2 at [[thread_position_in_grid]]) {
    uint i = at.y * p.width + at.x;
    out[i] = a[i] * y[i] + b[i];
}
kernel void chromaMix(device const float *in [[buffer(0)]], device const float *blurred [[buffer(1)]], device float *out [[buffer(2)]],
                      constant Parameters &p [[buffer(3)]], uint2 at [[thread_position_in_grid]]) {
    uint i = at.y * p.width + at.x;
    out[i] = in[i] + (blurred[i] - in[i]) * p.values.x;
}
kernel void sharpen(device const float *y [[buffer(0)]], device const float *mean [[buffer(1)]], device float *out [[buffer(2)]],
                    constant Parameters &p [[buffer(3)]], uint2 at [[thread_position_in_grid]]) {
    uint i = at.y * p.width + at.x;
    out[i] = y[i] + (y[i] - mean[i]) * p.values.x;
}
kernel void merge(device const uchar4 *source [[buffer(0)]], device const float *y [[buffer(1)]], device const float *cb [[buffer(2)]],
                  device const float *cr [[buffer(3)]], device uchar4 *destination [[buffer(4)]], constant Parameters &p [[buffer(5)]],
                  uint2 at [[thread_position_in_grid]]) {
    uint i = at.y * p.width + at.x;
    float r = y[i] + cr[i], b = y[i] + cb[i];
    destination[i] = stored(float3(r, (y[i] - 0.299f * r - 0.114f * b) / 0.587f, b), source[i].a);
}

kernel void halftone(device const uchar4 *source [[buffer(0)]], device uchar4 *destination [[buffer(1)]],
                     constant Parameters &p [[buffer(2)]], uint2 at [[thread_position_in_grid]]) {
    float radius = max(4.0f, p.values.x), spacing = radius * 1.41421356f;
    float3 value;
    for (int c = 0; c < 3; ++c) {
        float turn = p.angles[c] * M_PI_F / 180;
        float cs = cos(turn), sn = sin(turn);
        float u = ((at.x + 0.5f) * cs + (at.y + 0.5f) * sn) / spacing, v = (-(at.x + 0.5f) * sn + (at.y + 0.5f) * cs) / spacing;
        float ink = 0;
        for (int j = -1; j <= 1; ++j)
            for (int i = -1; i <= 1; ++i) {
                float cu = (floor(u) + i + 0.5f) * spacing, cv = (floor(v) + j + 0.5f) * spacing;
                int3 rgb = straight(pixel(source, int(cu * cs - cv * sn), int(cu * sn + cv * cs), p));
                float dotRadius = radius * sqrt(1 - rgb[c] / 255.0f);
                float gap = length(float2(u * spacing - cu, v * spacing - cv));
                if (dotRadius > 0) ink = max(ink, clampUnit(dotRadius - gap + 0.5f));
            }
        value[c] = 255 * (1 - ink);
    }
    uint i = at.y * p.width + at.x;
    destination[i] = stored(value, source[i].a);
}

kernel void crystalOwners(device const uchar4 *source [[buffer(0)]], device int *owners [[buffer(1)]],
                          device atomic_uint *sums [[buffer(2)]], constant Parameters &p [[buffer(3)]],
                          uint2 at [[thread_position_in_grid]]) {
    int cell = max(3, p.size), cx = int(at.x) / cell, cy = int(at.y) / cell, gx = 0, gy = 0;
    float best = 1e30f;
    for (int j = cy - 2; j <= cy + 2; ++j)
        for (int i = cx - 2; i <= cx + 2; ++i) {
            float2 d = float2((i + unit2(i, j, p.seed)) * cell - at.x - 0.5f, (j + unit2(i, j, p.seed ^ 0x5bd1e995U)) * cell - at.y - 0.5f);
            float gap = dot(d, d);
            if (gap < best) { best = gap; gx = i; gy = j; }
        }
    int owner = (gy + 2) * p.columns + gx + 2;
    uint i = at.y * p.width + at.x;
    owners[i] = owner;
    uchar4 v = source[i];
    for (int c = 0; c < 4; ++c) atomic_fetch_add_explicit(&sums[owner * 5 + c], v[c], memory_order_relaxed);
    atomic_fetch_add_explicit(&sums[owner * 5 + 4], 1u, memory_order_relaxed);
}
kernel void crystalFill(device uchar4 *destination [[buffer(0)]], device const int *owners [[buffer(1)]],
                        device const uint *sums [[buffer(2)]], constant Parameters &p [[buffer(3)]],
                        uint2 at [[thread_position_in_grid]]) {
    uint i = at.y * p.width + at.x;
    device const uint *sum = sums + owners[i] * 5;
    uchar4 v;
    for (int c = 0; c < 4; ++c) v[c] = uchar((sum[c] + sum[4] / 2) / sum[4]);
    destination[i] = v;
}

kernel void mezzotint(device const uchar4 *source [[buffer(0)]], device uchar4 *destination [[buffer(1)]],
                      constant Parameters &p [[buffer(2)]], uint2 at [[thread_position_in_grid]]) {
    int type = clamp(p.mode, 0, 9), x = int(at.x), y = int(at.y);
    uint i = at.y * p.width + at.x;
    int3 rgb = straight(source[i]);
    float3 value;
    for (int c = 0; c < 3; ++c) {
        uint key = p.seed + uint(c) * 0x9e3779b9U;
        float threshold;
        if (type == 0) threshold = unit2(x, y, key);
        else if (type == 1) threshold = unit2(x / 2, y / 2, key);
        else if (type == 2) threshold = 0.6f * unit2(x / 2, y / 2, key) + 0.4f * unit2(x, y, key ^ 0x1234U);
        else if (type == 3) threshold = unit2(x / 4, y / 4, key);
        else {
            int len = type % 3 == 1 ? 4 : type % 3 == 2 ? 9 : 18;
            int line = type < 7 ? y : x + y;
            int start = int(hash2(line, c, key) % uint(len));
            threshold = unit2((x + start) / len, line, key);
        }
        value[c] = rgb[c] / 255.0f > threshold ? 255 : 0;
    }
    destination[i] = stored(value, source[i].a);
}

kernel void pointillize(device const uchar4 *source [[buffer(0)]], device uchar4 *destination [[buffer(1)]],
                        constant Parameters &p [[buffer(2)]], uint2 at [[thread_position_in_grid]]) {
    int cell = max(3, p.size), cx = int(at.x) / cell, cy = int(at.y) / cell;
    float3 value = p.background.rgb * 255;
    float radius = cell * 0.62f;
    for (int j = cy - 2; j <= cy + 2; ++j)
        for (int i = cx - 2; i <= cx + 2; ++i) {
            float sx = (i + unit2(i, j, p.seed)) * cell, sy = (j + unit2(i, j, p.seed ^ 0x5bd1e995U)) * cell;
            float cover = clampUnit(radius - length(float2(sx - at.x - 0.5f, sy - at.y - 0.5f)) + 0.5f);
            if (cover <= 0) continue;
            value += (float3(straight(pixel(source, int(sx), int(sy), p))) - value) * cover;
        }
    uint i = at.y * p.width + at.x;
    destination[i] = stored(value, source[i].a);
}

static float valueNoise(float x, float y, uint seed) {
    float fx = floor(x), fy = floor(y);
    int ix = int(fx), iy = int(fy);
    float tx = x - fx, ty = y - fy;
    tx = tx * tx * (3 - 2 * tx); ty = ty * ty * (3 - 2 * ty);
    float top = unit2(ix, iy, seed) + (unit2(ix + 1, iy, seed) - unit2(ix, iy, seed)) * tx;
    float bottom = unit2(ix, iy + 1, seed) + (unit2(ix + 1, iy + 1, seed) - unit2(ix, iy + 1, seed)) * tx;
    return top + (bottom - top) * ty;
}

kernel void clouds(device const uchar4 *source [[buffer(0)]], device uchar4 *destination [[buffer(1)]],
                   constant Parameters &p [[buffer(2)]], uint2 at [[thread_position_in_grid]]) {
    float sum = 0, total = 0, weight = 1, cell = 256;
    for (int octave = 0; octave < 8; ++octave) {
        uint key = p.seed + uint(octave) * 0x632be5abU;
        float a = octave * 0.7f, cs = cos(a), sn = sin(a);
        float u = (at.x * cs - at.y * sn) / cell, v = (at.x * sn + at.y * cs) / cell;
        sum += valueNoise(u, v, key) * weight;
        total += weight; weight *= 0.55f; cell *= 0.5f;
    }
    float t = clampUnit((sum / total - 0.5f) * 2.1f + 0.5f);
    float3 back = p.background.rgb * 255, value = back + (p.foreground.rgb * 255 - back) * t;
    uint i = at.y * p.width + at.x;
    if (p.mode != 0) value = fabs(value - float3(source[i].rgb));
    destination[i] = stored(value, 255);
}

static float alongCurve(float at, constant float2 *points, int count) {
    if (at <= points[0].x) return points[0].y;
    for (int i = 1; i < count; ++i)
        if (at <= points[i].x) return mix(points[i - 1].y, points[i].y, (at - points[i - 1].x) / (points[i].x - points[i - 1].x));
    return points[count - 1].y;
}
constant float2 fiberWidths[] = { {1, 14}, {20, 11}, {40, 6}, {60, 3}, {64, 2.8f} };
constant float2 fiberLengths[] = { {1, 220}, {20, 90}, {40, 30}, {60, 11}, {64, 10} };
constant float2 fiberContrasts[] = { {1, 0.16f}, {8, 1}, {20, 1.9f}, {40, 2.3f}, {64, 3.2f} };
constant float2 fiberShares[] = { {1, 0.03f}, {6, 0.3f}, {14, 0.5f}, {64, 0.5f} };

kernel void fibers(device uchar4 *destination [[buffer(0)]], constant Parameters &p [[buffer(1)]],
                   uint2 at [[thread_position_in_grid]]) {
    float variance = p.values.x, hairs = clampUnit((p.values.y - 1) / 19.0f);
    float wide = alongCurve(variance, fiberWidths, 5), tall = alongCurve(variance, fiberLengths, 5);
    wide += (1.0f - wide) * hairs;
    tall += (max(16.0f, tall * 0.5f) - tall) * hairs;
    float contrast = alongCurve(variance, fiberContrasts, 5) * (1 + hairs * 0.4f), share = alongCurve(variance, fiberShares, 4);
    float x = at.x, y = at.y;
    float fx = x + (valueNoise(x / 3.0f, y / 3.0f, p.seed ^ 0x51U) - 0.5f) * (3.0f - 2.4f * hairs);
    float strands = valueNoise(fx / wide, y / tall, p.seed ^ 0x11U);
    float finer = valueNoise(fx / max(1.0f, wide * 0.4f), y / max(2.0f, tall * 0.35f), p.seed ^ 0x22U);
    float clumps = valueNoise(fx / (wide * 4 + 6), y / (tall * 2), p.seed ^ 0x33U);
    float tufts = valueNoise(fx / 3.0f, y / 6.0f, p.seed ^ 0x55U);
    float grain = valueNoise(fx / 1.1f, y / 2.0f, p.seed ^ 0x44U);
    float v = strands * (0.31f + 0.34f * hairs) + finer * 0.18f + clumps * (0.2f - 0.12f * hairs)
        + tufts * (0.17f - 0.14f * hairs) + grain * (0.14f - 0.02f * hairs);
    float t = clampUnit(share + (v - 0.5f) * contrast * (share < 0.2f ? 1.0f : 1.35f));
    float3 back = p.background.rgb * 255;
    destination[at.y * p.width + at.x] = stored(back + (p.foreground.rgb * 255 - back) * t, 255);
}

struct Flare { float along, radius, red, green, blue; int ring; };
constant Flare flares[] = {
    {0.00f, 0.055f, 0.55f, 0.16f, 0.12f, 1}, {0.28f, 0.012f, 0.35f, 0.18f, 0.10f, 0}, {0.48f, 0.043f, 0.22f, 0.16f, 0.03f, 0},
    {0.55f, 0.020f, 0.30f, 0.32f, 0.14f, 0}, {0.70f, 0.066f, 0.06f, 0.15f, 0.04f, 0}, {0.80f, 0.125f, 0.07f, 0.04f, 0.14f, 1},
    {0.00f, 0.090f, 0.30f, 0.20f, 0.10f, 1}, {0.40f, 0.018f, 0.35f, 0.25f, 0.08f, 0}, {0.75f, 0.030f, 0.10f, 0.25f, 0.20f, 0},
    {1.30f, 0.055f, 0.08f, 0.10f, 0.26f, 0}, {1.60f, 0.024f, 0.30f, 0.12f, 0.24f, 0}, {1.90f, 0.100f, 0.12f, 0.08f, 0.04f, 1},
    {0.00f, 0.120f, 0.34f, 0.20f, 0.08f, 1}, {0.90f, 0.050f, 0.20f, 0.12f, 0.04f, 0}, {1.45f, 0.085f, 0.08f, 0.14f, 0.16f, 0},
    {2.00f, 0.160f, 0.08f, 0.06f, 0.12f, 1},
    {0.00f, 0.040f, 0.20f, 0.30f, 0.60f, 1}, {0.50f, 0.014f, 0.10f, 0.25f, 0.55f, 0}, {1.20f, 0.028f, 0.08f, 0.16f, 0.45f, 0},
    {1.70f, 0.052f, 0.06f, 0.12f, 0.36f, 0}, {2.10f, 0.018f, 0.20f, 0.30f, 0.60f, 0},
};
constant int flareStart[] = { 0, 6, 12, 16 };
constant int flareCount[] = { 6, 6, 4, 5 };

kernel void lensFlare(device const uchar4 *source [[buffer(0)]], device uchar4 *destination [[buffer(1)]],
                      constant Parameters &p [[buffer(2)]], uint2 at [[thread_position_in_grid]]) {
    int lens = clamp(p.mode, 0, 3);
    float2 center = p.values.xy;
    float power = p.values.z / 100.0f;
    float width = p.width, height = p.height, diagonal = length(float2(width, height));
    float2 axis = float2(width / 2.0f, height / 2.0f) - center;
    float2 here = float2(at) + 0.5f, d = here - center;
    float away = length(d) / diagonal;
    float core = exp(-(away * away) / (0.018f * 0.018f * power));
    float glow = exp(-away / (0.055f * power)) * 0.55f;
    float haze = exp(-(away * away) / (0.22f * 0.22f)) * 0.10f;
    float3 light = float3(core + glow + haze, core * 0.95f + glow * 0.72f + haze * 0.7f, core * 0.9f + glow * 0.68f + haze * 0.5f);
    float angle = atan2(d.y, d.x);
    float ray = powr(valueNoise(angle * 28.0f, 0.5f, 7U + uint(lens)), 6.0f) * exp(-away / (0.16f * power)) * 0.35f;
    light += ray * float3(1, 0.85f, 0.75f);
    if (lens == 3) {
        float streak = exp(-fabs(d.y) / (diagonal * 0.0035f)) * exp(-fabs(d.x) / (diagonal * 0.38f * power));
        light += streak * float3(0.25f, 0.45f, 1);
    }
    if (lens == 2) {
        float star = powr(fabs(cos(angle * 3.0f)), 160.0f) * exp(-away / (0.12f * power)) * 0.4f;
        light += star * float3(1, 0.9f, 0.7f);
    }
    for (int i = flareStart[lens]; i < flareStart[lens] + flareCount[lens]; ++i) {
        Flare f = flares[i];
        float reach = f.radius * diagonal;
        float share, gap = length(here - (center + axis * f.along)) / reach;
        if (f.ring) share = exp(-(gap - 1) * (gap - 1) / 0.006f) * 0.8f + (gap < 1 ? gap * gap * gap * 0.25f : 0);
        else share = clampUnit((1 - gap) * reach / 3.0f + 0.5f) * (0.45f + 0.55f * gap * gap);
        light += share * float3(f.red, f.green, f.blue);
    }
    uint i = at.y * p.width + at.x;
    float3 from = float3(source[i].rgb), add = saturate(light * power);
    destination[i] = uchar4(uchar3(floor(from + (255 - from) * add + 0.5f)), 255);
}
"""
}

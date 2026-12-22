//
//  DisplayFilterShaders.swift
//  TiMac
//
//  The display filters' Metal shaders. They are a string, compiled when a filter is first used,
//  because a .metal file needs Xcode's separate Metal toolchain download to build.
//
//  hq4x is ported from FFmpeg's libavfilter/vf_hqx.c (the hqx filters are originally by Maxim Stepin):
//
//    Copyright (c) 2014 Clément Bœsch
//
//    Permission to use, copy, modify, and/or distribute this software for any
//    purpose with or without fee is hereby granted, provided that the above
//    copyright notice and this permission notice appear in all copies.
//
//    THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
//    WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
//    MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
//    ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
//    WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
//    ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
//    OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
//
//  2xSaI (by Derek Liauw Kie Fa) is ported from RetroArch's gfx/video_filters/2xsai.c:
//
//    Copyright (C) 2010-2014 - Hans-Kristian Arntzen
//    Copyright (C) 2011-2017 - Daniel De Matteis
//    GPL-3.0-or-later
//
//  Scale2x follows the rules published at https://www.scale2x.it by Andrea Mazzoleni.
//

enum DisplayFilterShaders {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

typedef texture2d<float, access::read> Source;
typedef texture2d<float, access::write> Target;

// The source pixel, clamped to the edges
static float3 pixelAt(Source source, int2 position) {
    int2 last = int2(source.get_width(), source.get_height()) - 1;
    return source.read(uint2(clamp(position, int2(0), last))).rgb;
}

static bool same(float3 a, float3 b) { return all(a == b); }


// MARK: TV

static float3 toYIQ(float3 c) {
    return float3(dot(c, float3(0.299, 0.587, 0.114)),
                  dot(c, float3(0.5959, -0.2746, -0.3213)),
                  dot(c, float3(0.2115, -0.5227, 0.3112)));
}

static float3 toRGB(float3 c) {
    return saturate(float3(c.x + 0.956 * c.y + 0.619 * c.z,
                           c.x - 0.272 * c.y - 0.647 * c.z,
                           c.x - 1.106 * c.y + 1.703 * c.z));
}

// Four samples per TI pixel, whatever the source's width (80 columns has half-width pixels)
static float3 sampleYIQ(Source source, int x, int y) {
    int perPixel = max(1, 4 * 276 / int(source.get_width()));
    return toYIQ(pixelAt(source, int2(x >= 0 ? x / perPixel : 0, y)));
}

// A TI pixel is 2/3 of a color cycle, so a cycle is 6 samples. A line is 342 pixels, exactly 228
// cycles, so every line and frame has the same phase and the fringes stand still. Both windows are
// whole cycles with half-weight ends, which removes the carrier exactly: a flat color stays flat.
kernel void tvComposite(Source source [[texture(0)]], Target target [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
    float3 sum = 0;
    for (int i = -6; i <= 6; i++) {
        int x = int(at.x) + i;
        float3 c = sampleYIQ(source, x, int(at.y));
        float phase = float((x + 6) % 6) * (M_PI_F / 3);
        float carrierI = cos(phase), carrierQ = sin(phase);
        float signal = c.x + c.y * carrierI + c.z * carrierQ;
        if (abs(i) <= 3) { sum.x += signal * (abs(i) == 3 ? 0.5 : 1.0) / 6; }
        sum.yz += 2 * signal * float2(carrierI, carrierQ) * (abs(i) == 6 ? 0.5 : 1.0) / 12;
    }
    target.write(float4(toRGB(sum), 1), at);
}

// The same color bleed with no carrier, so no false colors, and a luma window of one TI pixel
kernel void tvSoft(Source source [[texture(0)]], Target target [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
    float3 sum = 0;
    for (int i = -6; i <= 6; i++) {
        float3 c = sampleYIQ(source, int(at.x) + i, int(at.y));
        if (abs(i) <= 2) { sum.x += c.x * (abs(i) == 2 ? 0.5 : 1.0) / 4; }
        sum.yz += c.yz * (abs(i) == 6 ? 0.5 : 1.0) / 12;
    }
    target.write(float4(toRGB(sum), 1), at);
}


// MARK: Scale2x

kernel void scale2x(Source source [[texture(0)]], Target target [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
    int2 p = int2(at);
    float3 up = pixelAt(source, p + int2(0, -1)), left = pixelAt(source, p + int2(-1, 0));
    float3 center = pixelAt(source, p), right = pixelAt(source, p + int2(1, 0)), down = pixelAt(source, p + int2(0, 1));
    bool edge = !same(up, down) && !same(left, right);
    target.write(float4(edge && same(left, up) ? left : center, 1), at * 2);
    target.write(float4(edge && same(up, right) ? right : center, 1), at * 2 + uint2(1, 0));
    target.write(float4(edge && same(left, down) ? left : center, 1), at * 2 + uint2(0, 1));
    target.write(float4(edge && same(down, right) ? right : center, 1), at * 2 + uint2(1, 1));
}


// MARK: 2xSaI

static int saiVote(float3 a, float3 b, float3 c, float3 d) {
    return int(!same(a, c) || !same(a, d)) - int(!same(b, c) || !same(b, d));
}

kernel void twoxSaI(Source source [[texture(0)]], Target target [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
    int2 p = int2(at);
    #define PIXEL(x, y) pixelAt(source, p + int2(x, y))
    float3 I = PIXEL(-1, -1), E = PIXEL(0, -1), F = PIXEL(1, -1), J = PIXEL(2, -1);
    float3 G = PIXEL(-1, 0), A = PIXEL(0, 0), B = PIXEL(1, 0), K = PIXEL(2, 0);
    float3 H = PIXEL(-1, 1), C = PIXEL(0, 1), D = PIXEL(1, 1), L = PIXEL(2, 1);
    float3 M = PIXEL(-1, 2), N = PIXEL(0, 2), O = PIXEL(1, 2);
    #undef PIXEL
    float3 right = (A + B) / 2, below = (A + C) / 2, diagonal = (A + B + C + D) / 4;

    // The rules that keep A (or B, or C) instead of blending
    bool rightA = same(A, C) && same(A, F) && !same(B, E) && same(B, J);
    bool belowA = same(A, B) && same(A, H) && !same(G, C) && same(C, M);
    bool rightB = same(B, E) && same(B, D) && !same(A, F) && same(A, I);
    bool belowC = same(C, G) && same(C, D) && !same(A, H) && same(A, I);

    if (same(A, D) && !same(B, C)) {
        if ((same(A, E) && same(B, L)) || rightA) { right = A; }
        if ((same(A, G) && same(C, O)) || belowA) { below = A; }
        diagonal = A;
    } else if (same(B, C) && !same(A, D)) {
        if ((same(B, F) && same(A, H)) || rightB) { right = B; }
        if ((same(C, H) && same(A, F)) || belowC) { below = C; }
        diagonal = B;
    } else if (same(A, D) && same(B, C)) {
        if (!same(A, B)) {
            int votes = saiVote(A, B, G, E) + saiVote(B, A, K, F) + saiVote(B, A, H, N) + saiVote(A, B, L, O);
            if (votes > 0) { diagonal = A; } else if (votes < 0) { diagonal = B; }
        }
    } else {
        if (rightA) { right = A; } else if (rightB) { right = B; }
        if (belowA) { below = A; } else if (belowC) { below = C; }
    }
    target.write(float4(A, 1), at * 2);
    target.write(float4(right, 1), at * 2 + uint2(1, 0));
    target.write(float4(below, 1), at * 2 + uint2(0, 1));
    target.write(float4(diagonal, 1), at * 2 + uint2(1, 1));
}


// MARK: hq4x

static int3 toYUV(float3 color) {
    int3 c = int3(round(color * 255));
    int rg = c.r - c.g, bg = c.b - c.g;
    return int3((299 * c.r + 587 * c.g + 114 * c.b) / 1000, (-169 * rg + 500 * bg) / 1000, (500 * rg - 81 * bg) / 1000);
}

static bool differs(int3 a, int3 b) { return any(abs(a - b) > int3(48, 7, 6)); }

// One 2x2 corner of the 4x4 block. The rules are for the top left corner; the others mirror them.
static void hq4xCorner(Target target, uint2 block, int pattern, thread const float3 *w, thread const int3 *yuv, bool mirrorX, bool mirrorY) {
    int index[9];
    int k = 0;
    for (int n = 0; n < 9; n++) {
        int column = n % 3, row = n / 3;
        index[n] = (mirrorY ? 2 - row : row) * 3 + (mirrorX ? 2 - column : column);
        if (n != 4) {
            int from = index[n] > 4 ? index[n] - 1 : index[n];
            k |= ((pattern >> from) & 1) << (n > 4 ? n - 1 : n);
        }
    }
    float3 w0 = w[index[0]], w1 = w[index[1]], w3 = w[index[3]], w4 = w[4];
    bool diff15 = differs(yuv[index[1]], yuv[index[5]]);
    bool diff73 = differs(yuv[index[7]], yuv[index[3]]);
    bool diff31 = differs(yuv[index[3]], yuv[index[1]]);

    #define P(m, r) ((k & (m)) == (r))
    #define MIX2(a, wa, b, wb) ((a * wa + b * wb) / float(wa + wb))
    #define MIX3(a, wa, b, wb, c, wc) ((a * wa + b * wb + c * wc) / float(wa + wb + wc))
    bool cond00 = (P(0xbf,0x37) || P(0xdb,0x13)) && diff15;
    bool cond01 = (P(0xdb,0x49) || P(0xef,0x6d)) && diff73;
    bool cond02 = (P(0x6f,0x2a) || P(0x5b,0x0a) || P(0xbf,0x3a) || P(0xdf,0x5a) || P(0x9f,0x8a) || P(0xcf,0x8a) ||
                   P(0xef,0x4e) || P(0x3f,0x0e) || P(0xfb,0x5a) || P(0xbb,0x8a) || P(0x7f,0x5a) || P(0xaf,0x8a) ||
                   P(0xeb,0x8a)) && diff31;
    bool cond03 = P(0xdb,0x49) || P(0xef,0x6d);
    bool cond04 = P(0xbf,0x37) || P(0xdb,0x13);
    bool cond05 = P(0x1b,0x03) || P(0x4f,0x43) || P(0x8b,0x83) || P(0x6b,0x43);
    bool cond06 = P(0x4b,0x09) || P(0x8b,0x89) || P(0x1f,0x19) || P(0x3b,0x19);
    bool cond07 = P(0x0b,0x08) || P(0xf9,0x68) || P(0xf3,0x62) || P(0x6d,0x6c) || P(0x67,0x66) || P(0x3d,0x3c) ||
                  P(0x37,0x36) || P(0xf9,0xf8) || P(0xdd,0xdc) || P(0xf3,0xf2) || P(0xd7,0xd6) || P(0xdd,0x1c) ||
                  P(0xd7,0x16) || P(0x0b,0x02);
    bool cond08 = (P(0x0f,0x0b) || P(0x2b,0x0b) || P(0xfe,0x4a) || P(0xfe,0x1a)) && diff31;
    bool cond09 = P(0x2f,0x2f);
    bool cond10 = P(0x0a,0x00);
    bool cond11 = P(0x0b,0x09);
    bool cond12 = P(0x7e,0x2a) || P(0xef,0xab);
    bool cond13 = P(0xbf,0x8f) || P(0x7e,0x0e);
    bool cond14 = P(0x4f,0x4b) || P(0x9f,0x1b) || P(0x2f,0x0b) || P(0xbe,0x0a) || P(0xee,0x0a) || P(0x7e,0x0a) ||
                  P(0xeb,0x4b) || P(0x3b,0x1b);
    bool cond15 = P(0x0b,0x03);

    float3 out00, out01, out10, out11;      // row, column

    if (cond00) { out00 = MIX2(w4, 5, w3, 3); }
    else if (cond01) { out00 = MIX2(w4, 5, w1, 3); }
    else if ((P(0x0b,0x0b) || P(0xfe,0x4a) || P(0xfe,0x1a)) && diff31) { out00 = w4; }
    else if (cond02) { out00 = MIX2(w4, 5, w0, 3); }
    else if (cond03) { out00 = MIX2(w4, 3, w3, 1); }
    else if (cond04) { out00 = MIX2(w4, 3, w1, 1); }
    else if (cond05) { out00 = MIX2(w4, 5, w3, 3); }
    else if (cond06) { out00 = MIX2(w4, 5, w1, 3); }
    else if (P(0x0f,0x0b) || P(0x5e,0x0a) || P(0x2b,0x0b) || P(0xbe,0x0a) || P(0x7a,0x0a) || P(0xee,0x0a)) { out00 = MIX2(w1, 1, w3, 1); }
    else if (cond07) { out00 = MIX2(w4, 5, w0, 3); }
    else { out00 = MIX3(w4, 2, w1, 1, w3, 1); }

    if (cond00) { out01 = MIX2(w4, 7, w3, 1); }
    else if (cond08) { out01 = w4; }
    else if (cond02) { out01 = MIX2(w4, 3, w0, 1); }
    else if (cond09) { out01 = w4; }
    else if (cond10) { out01 = MIX3(w4, 5, w1, 2, w3, 1); }
    else if (P(0x0b,0x08)) { out01 = MIX3(w4, 5, w1, 2, w0, 1); }
    else if (cond11) { out01 = MIX2(w4, 5, w1, 3); }
    else if (cond04) { out01 = MIX2(w1, 3, w4, 1); }
    else if (cond12) { out01 = MIX3(w1, 2, w4, 1, w3, 1); }
    else if (cond13) { out01 = MIX2(w1, 5, w3, 3); }
    else if (cond05) { out01 = MIX2(w4, 7, w3, 1); }
    else if (P(0xf3,0x62) || P(0x67,0x66) || P(0x37,0x36) || P(0xf3,0xf2) || P(0xd7,0xd6) || P(0xd7,0x16) || P(0x0b,0x02)) { out01 = MIX2(w4, 3, w0, 1); }
    else if (cond14) { out01 = MIX2(w1, 1, w4, 1); }
    else { out01 = MIX2(w4, 3, w1, 1); }

    if (cond01) { out10 = MIX2(w4, 7, w1, 1); }
    else if (cond08) { out10 = w4; }
    else if (cond02) { out10 = MIX2(w4, 3, w0, 1); }
    else if (cond09) { out10 = w4; }
    else if (cond10) { out10 = MIX3(w4, 5, w3, 2, w1, 1); }
    else if (P(0x0b,0x02)) { out10 = MIX3(w4, 5, w3, 2, w0, 1); }
    else if (cond15) { out10 = MIX2(w4, 5, w3, 3); }
    else if (cond03) { out10 = MIX2(w3, 3, w4, 1); }
    else if (cond13) { out10 = MIX3(w3, 2, w4, 1, w1, 1); }
    else if (cond12) { out10 = MIX2(w3, 5, w1, 3); }
    else if (cond06) { out10 = MIX2(w4, 7, w1, 1); }
    else if (P(0x0b,0x08) || P(0xf9,0x68) || P(0x6d,0x6c) || P(0x3d,0x3c) || P(0xf9,0xf8) || P(0xdd,0xdc) || P(0xdd,0x1c)) { out10 = MIX2(w4, 3, w0, 1); }
    else if (cond14) { out10 = MIX2(w3, 1, w4, 1); }
    else { out10 = MIX2(w4, 3, w3, 1); }

    if ((P(0x7f,0x2b) || P(0xef,0xab) || P(0xbf,0x8f) || P(0x7f,0x0f)) && diff31) { out11 = w4; }
    else if (cond02) { out11 = MIX2(w4, 7, w0, 1); }
    else if (cond15) { out11 = MIX2(w4, 7, w3, 1); }
    else if (cond11) { out11 = MIX2(w4, 7, w1, 1); }
    else if (P(0x0a,0x00) || P(0x7e,0x2a) || P(0xef,0xab) || P(0xbf,0x8f) || P(0x7e,0x0e)) { out11 = MIX3(w4, 6, w3, 1, w1, 1); }
    else if (cond07) { out11 = MIX2(w4, 7, w0, 1); }
    else { out11 = w4; }
    #undef P
    #undef MIX2
    #undef MIX3

    uint x0 = mirrorX ? 3 : 0, x1 = mirrorX ? 2 : 1;
    uint y0 = mirrorY ? 3 : 0, y1 = mirrorY ? 2 : 1;
    target.write(float4(out00, 1), block + uint2(x0, y0));
    target.write(float4(out01, 1), block + uint2(x1, y0));
    target.write(float4(out10, 1), block + uint2(x0, y1));
    target.write(float4(out11, 1), block + uint2(x1, y1));
}

kernel void hq4x(Source source [[texture(0)]], Target target [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
    float3 w[9];
    int3 yuv[9];
    for (int n = 0; n < 9; n++) {
        w[n] = pixelAt(source, int2(at) + int2(n % 3 - 1, n / 3 - 1));
        yuv[n] = toYUV(w[n]);
    }
    int pattern = 0;
    for (int n = 0; n < 9; n++) {
        if (n != 4 && differs(yuv[4], yuv[n])) { pattern |= 1 << (n > 4 ? n - 1 : n); }
    }
    hq4xCorner(target, at * 4, pattern, w, yuv, false, false);
    hq4xCorner(target, at * 4, pattern, w, yuv, true, false);
    hq4xCorner(target, at * 4, pattern, w, yuv, false, true);
    hq4xCorner(target, at * 4, pattern, w, yuv, true, true);
}


// MARK: Drawing

struct DrawUniforms {
    float2 origin;          // the picture in the target, in pixels
    float2 size;
    int pixelsPerLine;      // target pixels per TI line, or 0 for no scanlines
    float darkness;
    int nearestX;           // take the nearest sample across, or down, instead of blending
    int nearestY;
};

vertex float4 fullTarget(uint id [[vertex_id]]) {
    return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1);
}

// Outside the picture only the scanlines are drawn, over whatever is under the layer.
fragment float4 draw(float4 position [[position]], texture2d<float> picture [[texture(0)]],
                     constant DrawUniforms &u [[buffer(0)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float dim = 0;
    if (u.pixelsPerLine > 0) {
        int row = int(floor(position.y - u.origin.y)) % u.pixelsPerLine;
        if (row < 0) { row += u.pixelsPerLine; }
        if (row >= (u.pixelsPerLine + 1) / 2) { dim = u.darkness; }
    }
    float2 at = (position.xy - u.origin) / u.size;
    if (any(at < 0) || any(at >= 1)) { return float4(0, 0, 0, dim); }

    // Shrunk, each target pixel averages the samples it covers
    float2 dimensions = float2(picture.get_width(), picture.get_height());
    int2 count = clamp(int2(ceil(dimensions / u.size - 0.01)), 1, 8);
    if (u.nearestX) { count.x = 1; }
    if (u.nearestY) { count.y = 1; }
    float3 sum = 0;
    for (int y = 0; y < count.y; y++) {
        for (int x = 0; x < count.x; x++) {
            float2 sample = at + ((float2(x, y) + 0.5) / float2(count) - 0.5) / u.size;
            float2 nearest = (floor(sample * dimensions) + 0.5) / dimensions;
            sum += picture.sample(smooth, float2(u.nearestX ? nearest.x : sample.x, u.nearestY ? nearest.y : sample.y)).rgb;
        }
    }
    return float4(sum / float(count.x * count.y) * (1 - dim), 1);
}
"""#
}

// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Except the parts of others that THIRD_PARTY.md names: those stay under their own licence.
// Turns 16-bit (bf16) weights into 4-bit or 8-bit codes with one half-precision scale per 32 weights.
// Google's QAT weights already sit on a 4-bit grid: requant4 first looks for that exact grid, and only
// searches for the best scale (least squares) when a group is not on it. That search follows ggml's make_qx_quants (MIT, Copyright (c) 2023-2026 The ggml authors).
#include <arm_neon.h>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <algorithm>

struct Stats { uint64_t groups, onGrid, zero, smallScale; double err2, sum2; uint64_t hist[16]; };

static inline float bf(uint16_t v) { uint32_t u = (uint32_t)v << 16; float f; memcpy(&f, &u, 4); return f; }
static inline uint16_t half(float f) { __fp16 h = (__fp16)f; uint16_t u; memcpy(&u, &h, 2); return u; }
static inline float unhalf(uint16_t u) { __fp16 h; memcpy(&h, &u, 2); return (float)h; }

// Codes for scale d; returns the squared error and fills q (-8..7).
static float codes(const float* x, float d, int8_t* q, float& xq, float& qq) {
    float inv = 1.0f / d, e = 0; xq = qq = 0;
    for (int i = 0; i < 32; i++) {
        float r = std::min(7.0f, std::max(-8.0f, nearbyintf(x[i] * inv)));
        q[i] = (int8_t)r; float t = x[i] - r * d; e += t * t; xq += x[i] * r; qq += r * r;
    }
    return e;
}

extern "C" void requant4(const uint16_t* in, int64_t rows, int64_t cols, uint8_t* out, uint16_t* scales, Stats* st) {
    for (int64_t r = 0; r < rows; r++) for (int64_t g = 0; g < cols / 32; g++) {
        const uint16_t* p = in + r * cols + g * 32;
        float x[32], m = 0; int8_t q[32], best[32]; float d = 0, s2 = 0;
        for (int i = 0; i < 32; i++) { x[i] = bf(p[i]); s2 += x[i] * x[i]; if (fabsf(x[i]) > fabsf(m)) m = x[i]; }
        st->groups++; st->sum2 += s2;
        if (m == 0) { memset(best, 0, 32); st->zero++; st->onGrid++; }
        else {
            bool found = false;
            // The largest value has code +-k. Small k first: that is the coarsest grid that explains every value.
            for (int k = 1; k <= 8 && !found; k++) for (int sgn = 1; sgn >= -1 && !found; sgn -= 2) {
                float c = m / (float)(k * sgn); if (k < 8 && c < 0) continue; if (k == 8 && m / c > 0) continue;
                float xq, qq; codes(x, c, q, xq, qq); if (qq == 0) continue;
                float c2 = xq / qq; codes(x, c2, q, xq, qq);
                bool ok = true;
                for (int i = 0; i < 32 && ok; i++) ok = fabsf(x[i] - c2 * q[i]) <= fabsf(x[i]) * (1.0f / 200) + 1e-12f;
                if (ok) { found = true; d = c2; memcpy(best, q, 32); }
            }
            if (found) st->onGrid++;
            else {
                float be = INFINITY;
                for (int s = 0; s < 40; s++) for (int sgn = 1; sgn >= -1; sgn -= 2) {
                    float c = sgn * m / (-8.0f + s * 0.1f), xq, qq;
                    codes(x, c, q, xq, qq); if (qq == 0) continue;
                    float c2 = xq / qq, e = codes(x, c2, q, xq, qq);
                    if (e < be) { be = e; d = c2; memcpy(best, q, 32); }
                }
            }
        }
        uint16_t h = half(d); float hd = unhalf(h); if (d != 0 && fabsf(d) < 6.104e-5f) st->smallScale++;
        scales[r * (cols / 32) + g] = h;
        uint8_t* o = out + (r * cols + g * 32) / 2;
        for (int i = 0; i < 16; i++) o[i] = (uint8_t)((best[2 * i] + 8) | ((best[2 * i + 1] + 8) << 4));
        for (int i = 0; i < 32; i++) { float t = x[i] - hd * best[i]; st->err2 += t * t; st->hist[best[i] + 8]++; }
    }
}

extern "C" void requant8(const uint16_t* in, int64_t rows, int64_t cols, int8_t* out, uint16_t* scales, Stats* st) {
    for (int64_t r = 0; r < rows; r++) for (int64_t g = 0; g < cols / 32; g++) {
        const uint16_t* p = in + r * cols + g * 32; float m = 0;
        for (int i = 0; i < 32; i++) m = std::max(m, fabsf(bf(p[i])));
        uint16_t h = half(m / 127.0f); float d = unhalf(h); scales[r * (cols / 32) + g] = h; st->groups++;
        for (int i = 0; i < 32; i++) {
            float x = bf(p[i]), q = d > 0 ? std::min(127.0f, std::max(-127.0f, nearbyintf(x / d))) : 0;
            out[r * cols + g * 32 + i] = (int8_t)q; float t = x - q * d; st->err2 += t * t; st->sum2 += x * x;
        }
    }
}

// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Except the parts of others that THIRD_PARTY.md names: those stay under their own licence.
// Kernels for Gemma 4 26B-A4B on Apple GPUs. Compiled at run time.
// Weights: 4-bit codes (value = scale * (code - 8)), one half scale per 32 weights, rows contiguous, low nibble first.
// Ideas taken from others: masked nibble unpacking with pre-scaled inputs (llama.cpp, MIT); experts in two passes
// with one read per expert, and the two-pass attention (TUFF, Apache-2.0; MLX, MIT); one SIMD group for all query heads that share
// a key head (mlx-dspark, MIT); the number format is that of ggml's Q4_0. The code is our own unless a kernel says otherwise. All sources and licences: THIRD_PARTY.md.
#include <metal_stdlib>
using namespace metal;

constant int NV [[function_constant(0)]];       // vectors handled in one pass
constant int BITS [[function_constant(1)]];     // 4 or 8

struct MatP { uint rows, cols, pad0, pad1; };


// Products are summed four at a time in 16 bits, then in 32 bits: four vectors then cost about as much as one
// (4.2 instead of 7.3 ms for the output matrix). Inputs are divided by 16 so that these sums stay in range up to |x| = 17,000.
constant float PRES = 1.0f / 16, POST = 16.0f;
inline half4 lo4(ushort w) { return half4((ushort4(w) >> ushort4(0, 4, 8, 12)) & 15) - 8.0h; }     // signed first: subtracting 8 afterwards magnifies the rounding
inline float dot8(half4 xa, half4 xb, half4 wa, half4 wb) { return float(dot(xa, wa)) + float(dot(xb, wb)); }

// y[v][row] = W * x[v]. One SIMD group owns 4 rows; the 32 lanes together read 128 neighbouring bytes of a row.
// x must be zero-padded to a multiple of 256; xs = stride between vectors, in floats.
template<int N, int B>
inline void gemv_rows(device const uchar* W, device const half* S, device const float* x, uint xs, uint cols, uint r0,
                      uint lane, thread float4* acc) {
    const uint rowB = cols * B / 8, groups = cols / 32, blocks = (cols + 255) / 256;
    for (uint b = 0; b < blocks; b++) {
        const uint i = b * 256 + lane * 8, g = b * 8 + (lane >> 2);
        half4 xa[N], xb[N];
        for (int v = 0; v < N; v++) {
            xa[v] = half4(*(device const float4*)(x + v * xs + i) * PRES); xb[v] = half4(*(device const float4*)(x + v * xs + i + 4) * PRES);
        }
        for (uint r = 0; r < 4; r++) {
            const float s = g < groups ? float(S[(r0 + r) * groups + g]) * POST : 0.0f; half4 wa, wb;   // the padded end of the last block has no scales
            if (B == 4) { const ushort2 w = as_type<ushort2>(*(device const uint*)(W + (r0 + r) * rowB + b * 128 + lane * 4)); wa = lo4(w.x); wb = lo4(w.y); }
            else { device const char4* c = (device const char4*)(W + (r0 + r) * rowB + b * 256 + lane * 8); wa = half4(c[0]) * 0.0625h; wb = half4(c[1]) * 0.0625h; }
            for (int v = 0; v < N; v++) acc[v][r] = fma(B == 4 ? s : s * 16.0f, dot8(xa[v], xb[v], wa, wb), acc[v][r]);
        }
    }
}

template<int N, int B>
kernel void gemv(device const uchar* W [[buffer(0)]], device const half* S [[buffer(1)]], device const float* x [[buffer(2)]],
                 device float* y [[buffer(3)]], constant MatP& p [[buffer(4)]], constant uint2& strides [[buffer(5)]],
                 uint tg [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]],
                 uint lane [[thread_index_in_simdgroup]]) {
    const uint r0 = (tg * nsg + sg) * 4; if (r0 >= p.rows) return;
    float4 acc[N]; for (int v = 0; v < N; v++) acc[v] = 0;
    gemv_rows<N, B>(W, S, x, strides.x, p.cols, r0, lane, acc);
    for (int v = 0; v < N; v++) {
        const float4 o = simd_sum(acc[v]);
        if (lane < 4 && r0 + lane < p.rows) y[v * strides.y + r0 + lane] = o[lane];
    }
}
#define G(N, B) template [[host_name("gemv_v" #N "_b" #B)]] kernel void gemv<N, B>(device const uchar*, device const half*, device const float*, device float*, constant MatP&, constant uint2&, uint, uint, uint, uint);
G(1, 4) G(2, 4) G(3, 4) G(4, 4) G(5, 4) G(6, 4) G(7, 4) G(8, 4) G(1, 8) G(2, 8) G(3, 8) G(4, 8) G(5, 8) G(6, 8) G(7, 8) G(8, 8)
#undef G


// ---------------------------------------------------------------- the decode path, N rows (tokens) at once
// Every kernel gives a row the same bits whatever N is: a checked guess and a normal step agree exactly.
// Sizes of the model; the engine puts them in front of this file (src/arch.h). Without them: Gemma 4 26B-A4B.
#ifndef ARCH_HEADS
#define ARCH_HEADS 16
#define ARCH_TOP 8
#endif
#ifndef ARCH_DIM
#define ARCH_DIM 2816
#define ARCH_ROW 8192
#define ARCH_EXPERTS 128
#define ARCH_WIDE 704
#define ARCH_ROOT 53.06599664568481f
#define ARCH_UNROOT 0.018844459036110227f
#endif
constant uint D = ARCH_DIM, HEADS = ARCH_HEADS, ROW = ARCH_ROW, NE = ARCH_EXPERTS, EW = ARCH_WIDE, EA = (EW + 255) / 256 * 256;     // EA: an expert's width with padding
constant uint XU = EW * D / 2, XD = 2 * XU, XS = 3 * XU, XT = EW * (D / 32) * 2;      // inside an expert: up, down, scales, bytes of scales per matrix
struct PassP { uint n, pos, ring, blocks; uint window, hd, nkv, nrot; float scale; uint pad[3]; };

inline float tgsum(float v, threadgroup float* t, uint sg, uint nsg) {
    const float s = simd_sum(v); if (simd_is_first()) t[sg] = s;
    threadgroup_barrier(mem_flags::mem_threadgroup); float a = 0; for (uint i = 0; i < nsg; i++) a += t[i];
    threadgroup_barrier(mem_flags::mem_threadgroup); return a;
}
inline float gelu(float x) { return 0.5f * x * (1.0f + tanh(clamp(0.7978845608028654f * (x + 0.044715f * x * x * x), -15.0f, 15.0f))); }
#ifdef ARCH_SILU
inline float activation(float x) { return x / (1.0f + exp(-x)); }
#else
inline float activation(float x) { return gelu(x); }
#endif
inline float invrms(float sum, float n) { return rsqrt(sum / n + 1e-6f); }
constant uint PER = D / 256;     // numbers per thread, 256 threads

kernel void embed(device const uint* tok [[buffer(0)]], device const uchar* W [[buffer(1)]], device const half* S [[buffer(2)]], device float* h [[buffer(3)]], uint2 id [[thread_position_in_grid]]) {
    const ulong k = (ulong)tok[id.y] * D + id.x; const uint c = (W[k / 2] >> (4 * (k & 1))) & 15;
    h[id.y * D + id.x] = (float(c) - 8.0f) * float(S[k / 32]) * ARCH_ROOT;
}
kernel void norm1(device const float* x [[buffer(0)]], device const float* w [[buffer(1)]], device float* y [[buffer(2)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]],
                  uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    float s = 0; for (uint j = 0; j < PER; j++) { const float a = x[row * D + t + 256 * j]; s += a * a; }
    const float k = invrms(tgsum(s, tm, sg, nsg), D); for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; y[row * D + i] = x[row * D + i] * k * w[i]; }
}

// q, k, v: normalise per head, rotate, and store keys and values in the cache.
struct EpiP { uint n, pos, ring, hd, nkv, nrot, veqk, pad; };
kernel void qkv_epilogue(device const float* q [[buffer(0)]], device const float* k [[buffer(1)]], device const float* v [[buffer(2)]], device const float* qn [[buffer(3)]], device const float* kn [[buffer(4)]],
                         device const float2* rope [[buffer(5)]], device float* Q [[buffer(6)]], device half* K [[buffer(7)]], device half* V [[buffer(8)]], constant EpiP& p [[buffer(9)]],
                         uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint head = id.x, row = id.y, h2 = p.hd / 2, per = h2 / 32, pos = p.pos + row, slot = pos % p.ring; const bool isq = head < HEADS;
    const uint kh = head - HEADS; device const float* src = isq ? q + row * ROW + head * p.hd : k + row * ROW + kh * p.hd; device const float* w = isq ? qn : kn;
    float a[8], b[8], s = 0;
    for (uint j = 0; j < per; j++) { const uint i = l * per + j; a[j] = src[i]; b[j] = src[i + h2]; s += a[j] * a[j] + b[j] * b[j]; }
    const float r = invrms(simd_sum(s), p.hd);
    if (!isq) {
        device half* vo = V + ((ulong)kh * p.ring + slot) * p.hd;
        if (p.veqk) { for (uint j = 0; j < per; j++) { const uint i = l * per + j; vo[i] = half(a[j] * r); vo[i + h2] = half(b[j] * r); } }
        else { device const float* vs = v + row * ROW + kh * p.hd; float c[8], d[8], t = 0;
            for (uint j = 0; j < per; j++) { const uint i = l * per + j; c[j] = vs[i]; d[j] = vs[i + h2]; t += c[j] * c[j] + d[j] * d[j]; }
            const float e = invrms(simd_sum(t), p.hd); for (uint j = 0; j < per; j++) { const uint i = l * per + j; vo[i] = half(c[j] * e); vo[i + h2] = half(d[j] * e); } }
    }
    for (uint j = 0; j < per; j++) { const uint i = l * per + j; float x = a[j] * r * w[i], y = b[j] * r * w[i + h2];
        if (i < p.nrot) { const float2 cs = rope[pos * p.nrot + i]; const float x2 = x * cs.x - y * cs.y; y = x * cs.y + y * cs.x; x = x2; }
        if (isq) { Q[row * ROW + head * p.hd + i] = x; Q[row * ROW + head * p.hd + i + h2] = y; }
        else { device half* ko = K + ((ulong)kh * p.ring + slot) * p.hd; ko[i] = half(x); ko[i + h2] = half(y); } }
}

// Attention, pass 1. A key at position p always belongs to block p % blocks, so rounding does not depend on N.
// One SIMD group scores G query heads that share a key head. DL = numbers per lane.
struct AttP { uint n, pos, ring, blocks, window, nkv; uint pad[2]; };
template<int HD, int G>
kernel void sdpa1(device const float* Q [[buffer(0)]], device const half* K [[buffer(1)]], device const half* V [[buffer(2)]], device float* O [[buffer(3)]], device float2* M [[buffer(4)]],
                  constant AttP& p [[buffer(5)]], uint3 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    constexpr int V4 = HD / 128; const uint b = id.x, q0 = id.y * G, row = id.z, kh = q0 / (HEADS / p.nkv), last = p.pos + row, first = last + 1 > p.window ? last + 1 - p.window : 0;
    float4 q[G][V4], o[G][V4]; float m[G], s[G];
    for (int g = 0; g < G; g++) { m[g] = -INFINITY; s[g] = 0; for (int j = 0; j < V4; j++) { q[g][j] = *(device const float4*)(Q + row * ROW + (q0 + g) * HD + l * V4 * 4 + j * 4); o[g][j] = 0; } }
    for (uint k = first + (b + p.blocks - first % p.blocks) % p.blocks; k <= last; k += p.blocks) {
        const ulong at = ((ulong)kh * p.ring + k % p.ring) * HD + l * V4 * 4; float4 kv[V4], vv[V4];
        for (int j = 0; j < V4; j++) { kv[j] = float4(*(device const half4*)(K + at + j * 4)); vv[j] = float4(*(device const half4*)(V + at + j * 4)); }
        for (int g = 0; g < G; g++) { float d = 0; for (int j = 0; j < V4; j++) d += dot(q[g][j], kv[j]); d = simd_sum(d);
            const float nm = max(m[g], d), f = exp(m[g] - nm), e = exp(d - nm); m[g] = nm; s[g] = s[g] * f + e; for (int j = 0; j < V4; j++) o[g][j] = o[g][j] * f + vv[j] * e; }
    }
    for (int g = 0; g < G; g++) { const uint at = (row * HEADS + q0 + g) * p.blocks + b; if (l == 0) M[at] = float2(m[g], s[g]); for (int j = 0; j < V4; j++) *(device float4*)(O + at * HD + l * V4 * 4 + j * 4) = o[g][j]; }
}
template [[host_name("sdpa1_256")]] kernel void sdpa1<256, 2>(device const float*, device const half*, device const half*, device float*, device float2*, constant AttP&, uint3, uint);
template [[host_name("sdpa1_512")]] kernel void sdpa1<512, 4>(device const float*, device const half*, device const half*, device float*, device float2*, constant AttP&, uint3, uint);
template<int HD>
kernel void sdpa2(device const float* O [[buffer(0)]], device const float2* M [[buffer(1)]], device float* y [[buffer(2)]], constant AttP& p [[buffer(3)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    constexpr int V4 = HD / 128; const uint at = (id.y * HEADS + id.x) * p.blocks; float m = -INFINITY; for (uint b = 0; b < p.blocks; b++) m = max(m, M[at + b].x);
    float4 o[V4]; for (int j = 0; j < V4; j++) o[j] = 0; float s = 0;
    for (uint b = 0; b < p.blocks; b++) { const float2 t = M[at + b]; if (t.y == 0) continue; const float f = exp(t.x - m); s += f * t.y; for (int j = 0; j < V4; j++) o[j] += f * *(device const float4*)(O + (at + b) * HD + l * V4 * 4 + j * 4); }
    for (int j = 0; j < V4; j++) *(device float4*)(y + id.y * ROW + id.x * HD + l * V4 * 4 + j * 4) = o[j] / s;
}
template [[host_name("sdpa2_256")]] kernel void sdpa2<256>(device const float*, device const float2*, device float*, constant AttP&, uint2, uint);
template [[host_name("sdpa2_512")]] kernel void sdpa2<512>(device const float*, device const float2*, device float*, constant AttP&, uint2, uint);

// After attention: residual, and the three differently normalised inputs for the dense branch, the experts and the router.
kernel void after_attention(device const float* h [[buffer(0)]], device const float* o [[buffer(1)]], device const float* wpost [[buffer(2)]], device const float* wff [[buffer(3)]], device const float* wff2 [[buffer(4)]], device const float* wrt [[buffer(5)]],
                            device float* r [[buffer(6)]], device float* din [[buffer(7)]], device float* xin [[buffer(8)]], device float* rin [[buffer(9)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]],
                            uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    float s = 0, v[PER]; for (uint j = 0; j < PER; j++) { const float a = o[row * ROW + t + 256 * j]; s += a * a; }
    const float k = invrms(tgsum(s, tm, sg, nsg), D); s = 0;
    for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; v[j] = h[row * D + i] + o[row * ROW + i] * k * wpost[i]; s += v[j] * v[j]; }
    const float e = invrms(tgsum(s, tm, sg, nsg), D);
    for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j, at = row * D + i; const float a = v[j] * e; r[at] = v[j]; din[at] = a * wff[i]; xin[at] = a * wff2[i]; rin[at] = a * wrt[i] * ARCH_UNROOT; }
}

// Scores for all experts, the best 8 (ties: lowest number first), softmax over those 8, times each expert's own scale.
// tag: the same choice with a running number in every word; the CPU reads it while the GPU is still busy and can tell new words from old ones.
// Memory that the CPU sees (and changes) while a command buffer still runs. The compiler only takes it behind this switch, the same one MLX uses for its fences (MIT). SYS is set by the engine and left out if this macOS does not know it.
#if SYS
#pragma METAL internals : enable
#define SYSMEM volatile coherent(system)
#define SYSFENCE atomic_thread_fence(mem_flags::mem_device, memory_order_seq_cst, static_cast<thread_scope>(3))
#else
#define SYSMEM
#define SYSFENCE
#endif
// Qwen4's passes do not stop at an event: the GPU looks at the CPU's word inside one encoder (kernel `await`), a bounded number of times. When that is not enough, bad[0] becomes the layer + 1 and
// every kernel that changes something for good (streams, states of the delta net, tags) does nothing until the CPU has run the rest of the pass again.
#ifdef ARCH_HYPER
#define BAD(I) , device const uint* bad [[buffer(I)]]
#define ISBAD (bad[0] != 0)
#else
#define BAD(I)
#define ISBAD false
#endif
// Scores of four experts, this lane's part. Four steps are read at once: one after the other, every step would wait for memory. The sums keep their order.
inline float4 scores4(device const float* x, device const bfloat* W, uint l) {
    float4 a = 0; for (uint j = 0; j < D / 128; j += 4) { float4 v[4]; bfloat4 w[4][4]; for (uint q = 0; q < 4; q++) { const uint i = (j + q) * 128 + l * 4; v[q] = *(device const float4*)(x + i); for (uint c = 0; c < 4; c++) w[q][c] = *(device const bfloat4*)(W + c * D + i); }
        for (uint q = 0; q < 4; q++) for (uint c = 0; c < 4; c++) a[c] += dot(v[q], float4(w[q][c])); }
    return a;
}
// The best 8 by counting ranks, ties to the lowest number: the method of TUFF's router_topk_select_k8_ranked (Apache-2.0).
kernel void router(device const float* x [[buffer(0)]], device const bfloat* W [[buffer(1)]], device const float* pes [[buffer(2)]], device uint* ids [[buffer(3)]], device float* wt [[buffer(4)]],
                   SYSMEM device uint* tag [[buffer(5)]], constant uint& seq [[buffer(6)]] BAD(7),
#ifdef ARCH_HYPER
                   SYSMEM device const uint* here [[buffer(8)]], constant float& lean [[buffer(9)]],      // a bit per expert in memory, and what that is worth
#endif
                   uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]],
                   threadgroup float* sc [[threadgroup(0)]], threadgroup float* top [[threadgroup(1)]]) {
    if (ISBAD) return;
    for (uint r = 0; r < NE / 8; r += 4) { float4 a = 0; const uint r0 = sg * (NE / 8) + r;       // 8 SIMD groups, an eighth of the experts each
#ifdef ARCH_HYPER
        a = scores4(x + row * D, W + r0 * D, l);
#else
        for (uint j = 0; j < D / 128; j++) { const uint i = j * 128 + l * 4; const float4 v = *(device const float4*)(x + row * D + i); for (uint c = 0; c < 4; c++) a[c] += dot(v, float4(*(device const bfloat4*)(W + (r0 + c) * D + i))); }
#endif
        a = simd_sum(a); if (l < 4) sc[r0 + l] = a[l]; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
#ifdef ARCH_HYPER
    if (lean != 0) { const float own = sc[t]; uint was = 0; for (uint j = 0; j < NE; j++) was += (sc[j] > own) || (sc[j] == own && j < t); threadgroup_barrier(mem_flags::mem_threadgroup); sc[t] = own + (lean > 0 && was < 4u ? 1e6f - was * 1e3f : here[t >> 5] >> (t & 31) & 1 ? abs(lean) : 0.0f); threadgroup_barrier(mem_flags::mem_threadgroup); uint rank = 0; const float s = sc[t]; for (uint j = 0; j < NE; j++) rank += (sc[j] > s) || (sc[j] == s && j < t); if (rank < 8) { ids[row * 8 + rank] = t; tag[row * 8 + rank] = seq << 8 | t; top[rank] = own; } }      // the best 4 are always taken, unless lean is below zero; the weights come from the scores without the bonus
    else
#endif
    if (t < NE) { uint rank = 0; const float s = sc[t]; for (uint j = 0; j < NE; j++) rank += (sc[j] > s) || (sc[j] == s && j < t); if (rank < 8) { ids[row * 8 + rank] = t; tag[row * 8 + rank] = seq << 8 | t; top[rank] = s; } }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (t < 8) { float z = 0; for (uint j = 0; j < 8; j++) z += exp(top[j] - top[0]); wt[row * 8 + t] = exp(top[t] - top[0]) / z; }
    SYSFENCE;
}
// Guess of a router's choice by a learned matrix: the 16 best experts, each with how far its score lies above the edge of the best 8 (steps of 1/20 from -1.2). Word: number of the pass (16 bits), step, expert.
kernel void foresee(device const float* x [[buffer(0)]], device const bfloat* W [[buffer(1)]], SYSMEM device uint* out [[buffer(2)]], constant uint& seq [[buffer(3)]],
                    uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]], threadgroup float* sc [[threadgroup(0)]], threadgroup float* edge [[threadgroup(1)]]) {
    for (uint r = 0; r < NE / 8; r += 4) { float4 a = 0; const uint r0 = sg * (NE / 8) + r;
        for (uint j = 0; j < D / 128; j++) { const uint i = j * 128 + l * 4; const float4 v = *(device const float4*)(x + row * D + i); for (uint c = 0; c < 4; c++) a[c] += dot(v, float4(*(device const bfloat4*)(W + (r0 + c) * D + i))); }
        a = simd_sum(a); if (l < 4) sc[r0 + l] = a[l]; }
    threadgroup_barrier(mem_flags::mem_threadgroup); uint rank = 0; const float s = sc[t]; for (uint j = 0; j < NE; j++) rank += (sc[j] > s) || (sc[j] == s && j < t); if (rank == 7 || rank == 8) edge[rank - 7] = s;
    threadgroup_barrier(mem_flags::mem_threadgroup); if (rank < 16) out[row * 16 + rank] = seq << 16 | uint(clamp((s - (edge[0] + edge[1]) * 0.5f + 1.2f) * 20.0f, 0.0f, 47.0f)) << 8 | t;
    SYSFENCE;
}
#if SYS
// Keeps the GPU at work while the CPU reads experts from the SSD: idle for a moment, it lowers its clock and the layers after it take twice as long. Stops at the CPU's word or after p.y looks, so it can never hang. Results do not depend on it: the event behind it still guards the order.
kernel void hold(SYSMEM device uint* f [[buffer(0)]], constant uint2& p [[buffer(1)]], device uint* o [[buffer(2)]], uint t [[thread_position_in_grid]]) {
    uint i = 0; float x = float(t); while (i < p.y) { SYSFENCE; if (int(f[0] - p.x) >= 0) break; for (uint k = 0; k < 16; k++) x = fma(x, 0.999f, 0.5f); i++; } if (t == 0) { o[0] = i; o[1] = uint(x); }
}
// p: the word to wait for, how often to look, the layer + 1.
kernel void await(SYSMEM device uint* f [[buffer(0)]], constant uint3& p [[buffer(1)]], SYSMEM device uint* bad [[buffer(2)]], uint t [[thread_position_in_grid]]) {
    uint i = 0; float x = float(t); SYSFENCE; if (bad[0]) return; for (; i < p.y; i++) { SYSFENCE; if (int(f[0] - p.x) >= 0) break; for (uint k = 0; k < 16; k++) x = fma(x, 0.999f, 0.5f); }
    if (t == 0) { bad[1] = uint(x); if (i >= p.y) bad[0] = p.z; } SYSFENCE;
}
#pragma METAL internals : disable
#endif

// Read-ahead: the next layer's choice, guessed from this layer's state (the state changes little per layer). Only the CPU looks at it, to fetch missing experts early.
// Reading experts ahead with the next layer's router is TUFF's idea (ExpertLookahead, Apache-2.0).
kernel void predict(device const float* x [[buffer(0)]], device const bfloat* W [[buffer(1)]], device const float* s0 [[buffer(2)]], device const float* s1 [[buffer(3)]], device uint* tag [[buffer(5)]], constant uint& seq [[buffer(6)]],
                    uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]], threadgroup float* sc [[threadgroup(0)]]) {
    for (uint r = 0; r < NE / 8; r += 4) { float4 a = 0; const uint r0 = sg * (NE / 8) + r;
#ifdef ARCH_HYPER
        a = scores4(x + row * D, W + r0 * D, l);      // both scales are one
#else
        for (uint j = 0; j < D / 128; j++) { const uint i = j * 128 + l * 4; const float4 v = *(device const float4*)(x + row * D + i) * *(device const float4*)(s1 + i) / *(device const float4*)(s0 + i); for (uint c = 0; c < 4; c++) a[c] += dot(v, float4(*(device const bfloat4*)(W + (r0 + c) * D + i))); }
#endif
        a = simd_sum(a); if (l < 4) sc[r0 + l] = a[l]; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (t < NE) { uint rank = 0; const float s = sc[t]; for (uint j = 0; j < NE; j++) rank += (sc[j] > s) || (sc[j] == s && j < t); if (rank < 8) tag[row * 8 + rank] = seq << 8 | t; }
}

template<int N, int B>
kernel void gated(device const uchar* Wg [[buffer(0)]], device const half* Sg [[buffer(1)]], device const uchar* Wu [[buffer(2)]], device const half* Su [[buffer(3)]], device const float* x [[buffer(4)]], device float* y [[buffer(5)]],
                  constant MatP& p [[buffer(6)]], constant uint2& st [[buffer(7)]], uint tg [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    const uint r0 = (tg * nsg + sg) * 4; if (r0 >= p.rows) return; float4 g[N], u[N]; for (int v = 0; v < N; v++) g[v] = u[v] = 0;
    gemv_rows<N, B>(Wg, Sg, x, st.x, p.cols, r0, l, g); gemv_rows<N, B>(Wu, Su, x, st.x, p.cols, r0, l, u);
    for (int v = 0; v < N; v++) { const float4 a = simd_sum(g[v]), b = simd_sum(u[v]); if (l < 4 && r0 + l < p.rows) y[v * st.y + r0 + l] = activation(a[l]) * b[l]; }
}
#define G(N, B) template [[host_name("gated_v" #N "_b" #B)]] kernel void gated<N, B>(device const uchar*, device const half*, device const uchar*, device const half*, device const float*, device float*, constant MatP&, constant uint2&, uint, uint, uint, uint);
G(1, 4) G(2, 4) G(3, 4) G(4, 4) G(5, 4) G(6, 4) G(7, 4) G(8, 4) G(1, 8) G(2, 8) G(3, 8) G(4, 8)
#undef G

// Experts. One group = one expert with the 1-4 (token, rank) pairs that use it; the CPU fills the list after routing.
struct Grp { ulong addr; uint pair[4]; uint pad[2]; };
template<int N>
inline void expert_rows(device const uchar* W, device const half* S, thread device const float** x, uint cols, uint r0, uint lane, thread float4* acc) {
    const uint rowB = cols / 2, groups = cols / 32, blocks = (cols + 255) / 256;
    for (uint b = 0; b < blocks; b++) { const uint i = b * 256 + lane * 8, g = b * 8 + (lane >> 2); half4 xa[N], xb[N];
        for (int v = 0; v < N; v++) { xa[v] = half4(*(device const float4*)(x[v] + i) * PRES); xb[v] = half4(*(device const float4*)(x[v] + i + 4) * PRES); }
        for (uint r = 0; r < 4; r++) { const float s = g < groups ? float(S[(r0 + r) * groups + g]) * POST : 0.0f; const ushort2 w = as_type<ushort2>(*(device const uint*)(W + (r0 + r) * rowB + b * 128 + lane * 4)); const half4 wa = lo4(w.x), wb = lo4(w.y);
            for (int v = 0; v < N; v++) acc[v][r] = fma(s, dot8(xa[v], xb[v], wa, wb), acc[v][r]); } }
}
template<int N>
kernel void expert_up(device const Grp* grp [[buffer(0)]], device const float* xin [[buffer(1)]], device float* act [[buffer(2)]], uint tg [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    const Grp g = grp[tg / (EW / 32)]; const uint r0 = ((tg % (EW / 32)) * 8 + sg) * 4; device const uchar* E = (device const uchar*)g.addr; device const float* x[N]; float4 a[N], u[N];
    for (int v = 0; v < N; v++) { x[v] = xin + (g.pair[v] / ARCH_TOP) * D; a[v] = u[v] = 0; }
    expert_rows<N>(E, (device const half*)(E + XS), x, D, r0, l, a); expert_rows<N>(E + XU, (device const half*)(E + XS + XT), x, D, r0, l, u);
    for (int v = 0; v < N; v++) { const float4 p = simd_sum(a[v]), q = simd_sum(u[v]); if (l < 4) act[g.pair[v] * EA + r0 + l] = activation(p[l]) * q[l]; }
}
template<int N>
kernel void expert_down(device const Grp* grp [[buffer(0)]], device const float* act [[buffer(1)]], device float* part [[buffer(2)]], uint tg [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    const Grp g = grp[tg / (D / 32)]; const uint r0 = ((tg % (D / 32)) * 8 + sg) * 4; device const uchar* E = (device const uchar*)g.addr; device const float* x[N]; float4 a[N];
    for (int v = 0; v < N; v++) { x[v] = act + g.pair[v] * EA; a[v] = 0; }
    expert_rows<N>(E + XD, (device const half*)(E + XS + 2 * XT), x, EW, r0, l, a);
    for (int v = 0; v < N; v++) { const float4 p = simd_sum(a[v]); if (l < 4) part[g.pair[v] * D + r0 + l] = p[l]; }
}
#define G(N) template [[host_name("expert_up_v" #N)]] kernel void expert_up<N>(device const Grp*, device const float*, device float*, uint, uint, uint); \
             template [[host_name("expert_down_v" #N)]] kernel void expert_down<N>(device const Grp*, device const float*, device float*, uint, uint, uint);
G(1) G(2) G(3) G(4)
#undef G

// Add the eight expert outputs in rank order, combine with the dense branch, close the layer; also normalise for the next layer.
kernel void layer_tail(device const float* part [[buffer(0)]], device const float* wt [[buffer(1)]], device const uint* ids [[buffer(2)]], device const float* pes [[buffer(3)]], device const float* d [[buffer(4)]], device const float* r [[buffer(5)]],
                       device const float* w1 [[buffer(6)]], device const float* w2 [[buffer(7)]], device const float* wf [[buffer(8)]], device const float* wnext [[buffer(9)]], device float* h [[buffer(10)]], device float* a [[buffer(11)]], constant float& ls [[buffer(12)]],
                       uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    float m[PER], v[PER], s = 0, z = 0; float k8[8]; for (uint e = 0; e < 8; e++) k8[e] = wt[row * 8 + e] * pes[ids[row * 8 + e]];
    for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; float q = 0; for (uint e = 0; e < 8; e++) q += k8[e] * part[(row * 8 + e) * D + i]; m[j] = q; s += q * q; v[j] = d[row * ROW + i]; z += v[j] * v[j]; }
    const float km = invrms(tgsum(s, tm, sg, nsg), D), kd = invrms(tgsum(z, tm, sg, nsg), D); s = 0;
    for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; v[j] = v[j] * kd * w1[i] + m[j] * km * w2[i]; s += v[j] * v[j]; }
    const float kf = invrms(tgsum(s, tm, sg, nsg), D); s = 0;
    for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; v[j] = (r[row * D + i] + v[j] * kf * wf[i]) * ls; s += v[j] * v[j]; }
    const float kn = invrms(tgsum(s, tm, sg, nsg), D); for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; h[row * D + i] = v[j]; a[row * D + i] = v[j] * kn * wnext[i]; }
}


// ---------------------------------------------------------------- prompt reading: many tokens at once
// Tiles of 64 weight rows x 32 tokens with SIMD-group matrices; weights are unpacked to half once per tile (as in llama.cpp's mul_mm, MIT).
#define LD(m, p, w) simdgroup_load(m, p, w)
template<int B>
inline void unpack_tile(device const uchar* W, device const half* S, uint cols, uint r0, uint k0, uint t, threadgroup half* sa) {
    const uint row = r0 + (t >> 1), c = (t & 1) * 16; threadgroup half4* o = (threadgroup half4*)(sa + (t >> 1) * 32 + c);
    if (B == 4) { const half s = S[row * (cols / 32) + k0 / 32]; const ushort4 w = *(device const ushort4*)(W + (row * cols + k0 + c) / 2);
        for (uint j = 0; j < 4; j++) o[j] = (half4((ushort4(w[j]) >> ushort4(0, 4, 8, 12)) & 15) - 8.0h) * s; }
    else if (B == 8) { const half s = S[row * (cols / 32) + k0 / 32]; for (uint j = 0; j < 4; j++) o[j] = half4(*(device const char4*)(W + row * cols + k0 + c + j * 4)) * s; }
    else { for (uint j = 0; j < 4; j++) o[j] = half4(*((device const bfloat4*)((device const bfloat*)W + row * cols + k0 + c) + j)); }
}
// One SIMD group's share of a tile: 32 rows x 16 tokens, 8 blocks of 8x8.
inline void tile_mac(threadgroup const half* sa, threadgroup const half* sb, uint sg, thread simdgroup_float8x8* mc) {
    sa += (sg & 1) * 32 * 32; sb += (sg >> 1) * 16 * 32;
    for (uint k = 0; k < 4; k++) { simdgroup_half8x8 a[4], b[2]; for (uint j = 0; j < 4; j++) LD(a[j], sa + j * 256 + k * 8, 32); for (uint j = 0; j < 2; j++) simdgroup_load(b[j], sb + j * 256 + k * 8, 32, ulong2(0, 0), true);
        for (uint j = 0; j < 4; j++) for (uint x = 0; x < 2; x++) simdgroup_multiply_accumulate(mc[j * 2 + x], a[j], b[x], mc[j * 2 + x]); }
}
inline void tile_store(thread simdgroup_float8x8* mc, threadgroup float* o, uint sg) {     // o[token][row], 64 wide
    for (uint j = 0; j < 4; j++) for (uint x = 0; x < 2; x++) simdgroup_store(mc[j * 2 + x], o + ((sg >> 1) * 16 + x * 8) * 64 + (sg & 1) * 32 + j * 8, 64, ulong2(0, 0), true);
}
#define ZERO(m) for (uint z = 0; z < 8; z++) m[z] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f)
struct MmP { uint rows, cols, n, xs, ys, pad[3]; };
template<int B>
kernel void mm(device const uchar* W [[buffer(0)]], device const half* S [[buffer(1)]], device const float* x [[buffer(2)]], device float* y [[buffer(3)]], constant MmP& p [[buffer(4)]], uint2 id [[threadgroup_position_in_grid]],
               uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], threadgroup half* sa [[threadgroup(0)]], threadgroup half* sb [[threadgroup(1)]], threadgroup float* so [[threadgroup(2)]]) {
    const uint r0 = id.x * 64, v0 = id.y * 32, nv = min(32u, p.n - v0); simdgroup_float8x8 mc[8]; ZERO(mc);
    for (uint k = 0; k < p.cols; k += 32) {
        unpack_tile<B>(W, S, p.cols, r0, k, t, sa);
        for (uint j = 0; j < 2; j++) { const uint c = t * 2 + j, v = c >> 3; *((threadgroup half4*)sb + c) = v < nv ? half4(*(device const float4*)(x + (v0 + v) * p.xs + k + (c & 7) * 4)) : half4(0); }
        threadgroup_barrier(mem_flags::mem_threadgroup); tile_mac(sa, sb, sg, mc); threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    tile_store(mc, so, sg); threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint j = 0; j < 4; j++) { const uint c = t * 4 + j, v = c >> 4; if (v < nv) *(device float4*)(y + (v0 + v) * p.ys + r0 + (c & 15) * 4) = *((threadgroup float4*)so + c); }
}
#define G(B) template [[host_name("mm_b" #B)]] kernel void mm<B>(device const uchar*, device const half*, device const float*, device float*, constant MmP&, uint2, uint, uint, threadgroup half*, threadgroup half*, threadgroup float*);
G(4) G(8) G(16)
#undef G
// Few tokens (up to 8) against all weights: the same tiles, 64 rows x 8 tokens, each SIMD group 16 rows.
inline void few_mac(threadgroup const half* sa, threadgroup const half* sb, uint sg, thread simdgroup_float8x8* mc) {
    for (uint k = 0; k < 4; k++) { simdgroup_half8x8 b; simdgroup_load(b, sb + k * 8, 32, ulong2(0, 0), true); for (uint j = 0; j < 2; j++) { simdgroup_half8x8 a; simdgroup_load(a, sa + (sg * 2 + j) * 256 + k * 8, 32); simdgroup_multiply_accumulate(mc[j], a, b, mc[j]); } }
}
template<int B>
kernel void few(device const uchar* W [[buffer(0)]], device const half* S [[buffer(1)]], device const float* x [[buffer(2)]], device float* y [[buffer(3)]], constant MmP& p [[buffer(4)]], uint id [[threadgroup_position_in_grid]],
                uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], threadgroup half* sa [[threadgroup(0)]], threadgroup half* sb [[threadgroup(1)]], threadgroup float* so [[threadgroup(2)]]) {
    const uint r0 = id * 64; simdgroup_float8x8 mc[2]; for (uint z = 0; z < 2; z++) mc[z] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    for (uint k = 0; k < p.cols; k += 32) {
        unpack_tile<B>(W, S, p.cols, r0, k, t, sa); if (t < 64) { const uint v = t >> 3; *((threadgroup half4*)sb + t) = v < p.n ? half4(*(device const float4*)(x + v * p.xs + k + (t & 7) * 4)) : half4(0); }
        threadgroup_barrier(mem_flags::mem_threadgroup); few_mac(sa, sb, sg, mc); threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    for (uint j = 0; j < 2; j++) simdgroup_store(mc[j], so + (sg * 2 + j) * 8, 64, ulong2(0, 0), true); threadgroup_barrier(mem_flags::mem_threadgroup);
    const uint v = t >> 4; if (v < p.n) *(device float4*)(y + v * p.ys + r0 + (t & 15) * 4) = *((threadgroup float4*)so + t);
}
#define G(B) template [[host_name("few_b" #B)]] kernel void few<B>(device const uchar*, device const half*, device const float*, device float*, constant MmP&, uint, uint, uint, threadgroup half*, threadgroup half*, threadgroup float*);
G(4) G(8)
#undef G
kernel void mul_gelu(device const float* g [[buffer(0)]], device const float* u [[buffer(1)]], device float* y [[buffer(2)]], uint2 id [[thread_position_in_grid]]) { const uint i = id.y * ROW + id.x; y[i] = activation(g[i]) * u[i]; }
kernel void copy_row(device const float4* a [[buffer(0)]], device float4* b [[buffer(1)]], uint i [[thread_position_in_grid]]) { b[i] = a[i]; }
kernel void top8(device const float* s [[buffer(0)]], device uint* ids [[buffer(1)]], device float* wt [[buffer(2)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], threadgroup float* sc [[threadgroup(0)]], threadgroup float* top [[threadgroup(1)]]) {
    sc[t] = s[row * NE + t]; threadgroup_barrier(mem_flags::mem_threadgroup); uint rank = 0; const float a = sc[t]; for (uint j = 0; j < NE; j++) rank += (sc[j] > a) || (sc[j] == a && j < t);
    if (rank < 8) { ids[row * 8 + rank] = t; top[rank] = a; } threadgroup_barrier(mem_flags::mem_threadgroup);
    if (t < 8) { float z = 0; for (uint j = 0; j < 8; j++) z += exp(top[j] - top[0]); wt[row * 8 + t] = exp(top[t] - top[0]) / z; }
}

// Experts over many tokens. A tile = one expert and up to 32 of the (token, rank) pairs that chose it, sorted by expert.
struct Tile { ulong addr; uint start, count; };
kernel void tile_up(device const Tile* tl [[buffer(0)]], device const uint* pair [[buffer(1)]], device const float* xin [[buffer(2)]], device float* act [[buffer(3)]], uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]],
                    threadgroup half* sa [[threadgroup(0)]], threadgroup half* sb [[threadgroup(1)]], threadgroup float* so [[threadgroup(2)]], threadgroup float* su [[threadgroup(3)]]) {
    const Tile g = tl[id.y]; device const uchar* E = (device const uchar*)g.addr; const uint r0 = id.x * 64; simdgroup_float8x8 mg[8], mu[8]; ZERO(mg); ZERO(mu);
    for (uint k = 0; k < D; k += 32) {
        for (uint j = 0; j < 2; j++) { const uint c = t * 2 + j, v = c >> 3; *((threadgroup half4*)sb + c) = v < g.count ? half4(*(device const float4*)(xin + (pair[g.start + v] / ARCH_TOP) * D + k + (c & 7) * 4)) : half4(0); }
        unpack_tile<4>(E, (device const half*)(E + XS), D, r0, k, t, sa); unpack_tile<4>(E + XU, (device const half*)(E + XS + XT), D, r0, k, t, sa + 2048);
        threadgroup_barrier(mem_flags::mem_threadgroup); tile_mac(sa, sb, sg, mg); tile_mac(sa + 2048, sb, sg, mu); threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    tile_store(mg, so, sg); tile_store(mu, su, sg); threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint j = 0; j < 16; j++) { const uint c = t * 16 + j, v = c >> 6; if (v < g.count) act[(g.start + v) * EW + r0 + (c & 63)] = activation(so[c]) * su[c]; }
}
kernel void tile_down(device const Tile* tl [[buffer(0)]], device const float* act [[buffer(1)]], device float* part [[buffer(2)]], constant uint& base [[buffer(3)]], uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]],
                      threadgroup half* sa [[threadgroup(0)]], threadgroup half* sb [[threadgroup(1)]], threadgroup float* so [[threadgroup(2)]]) {
    const Tile g = tl[id.y]; device const uchar* E = (device const uchar*)g.addr; const uint r0 = id.x * 64; simdgroup_float8x8 mc[8]; ZERO(mc);
    for (uint k = 0; k < EW; k += 32) {
        for (uint j = 0; j < 2; j++) { const uint c = t * 2 + j, v = c >> 3; *((threadgroup half4*)sb + c) = v < g.count ? half4(*(device const float4*)(act + (g.start + v) * EW + k + (c & 7) * 4)) : half4(0); }
        unpack_tile<4>(E + XD, (device const half*)(E + XS + 2 * XT), EW, r0, k, t, sa);
        threadgroup_barrier(mem_flags::mem_threadgroup); tile_mac(sa, sb, sg, mc); threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    tile_store(mc, so, sg); threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint j = 0; j < 4; j++) { const uint c = t * 4 + j, v = c >> 4; if (v < g.count) *(device float4*)(part + (g.start + v) * D + r0 + (c & 15) * 4) = *((threadgroup float4*)so + c); }
}
// The same for tiles of at most 8 pairs, as short prompts mostly have: 64 rows x 8 tokens, each SIMD group 16 rows. Sums in the same order, so the same bits.
inline void few_store(thread simdgroup_float8x8* mc, threadgroup float* o, uint sg) { for (uint j = 0; j < 2; j++) simdgroup_store(mc[j], o + (sg * 2 + j) * 8, 64, ulong2(0, 0), true); }
#define ZERO2(m) for (uint z = 0; z < 2; z++) m[z] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f)
kernel void tile_up8(device const Tile* tl [[buffer(0)]], device const uint* pair [[buffer(1)]], device const float* xin [[buffer(2)]], device float* act [[buffer(3)]], uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]],
                     threadgroup half* sa [[threadgroup(0)]], threadgroup half* sb [[threadgroup(1)]], threadgroup float* so [[threadgroup(2)]], threadgroup float* su [[threadgroup(3)]]) {
    const Tile g = tl[id.y]; device const uchar* E = (device const uchar*)g.addr; const uint r0 = id.x * 64; simdgroup_float8x8 mg[2], mu[2]; ZERO2(mg); ZERO2(mu);
    for (uint k = 0; k < D; k += 32) {
        if (t < 64) { const uint v = t >> 3; *((threadgroup half4*)sb + t) = v < g.count ? half4(*(device const float4*)(xin + (pair[g.start + v] / ARCH_TOP) * D + k + (t & 7) * 4)) : half4(0); }
        unpack_tile<4>(E, (device const half*)(E + XS), D, r0, k, t, sa); unpack_tile<4>(E + XU, (device const half*)(E + XS + XT), D, r0, k, t, sa + 2048);
        threadgroup_barrier(mem_flags::mem_threadgroup); few_mac(sa, sb, sg, mg); few_mac(sa + 2048, sb, sg, mu); threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    few_store(mg, so, sg); few_store(mu, su, sg); threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint j = 0; j < 4; j++) { const uint c = t * 4 + j, v = c >> 6; if (v < g.count) act[(g.start + v) * EW + r0 + (c & 63)] = activation(so[c]) * su[c]; }
}
kernel void tile_down8(device const Tile* tl [[buffer(0)]], device const float* act [[buffer(1)]], device float* part [[buffer(2)]], uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]],
                       threadgroup half* sa [[threadgroup(0)]], threadgroup half* sb [[threadgroup(1)]], threadgroup float* so [[threadgroup(2)]]) {
    const Tile g = tl[id.y]; device const uchar* E = (device const uchar*)g.addr; const uint r0 = id.x * 64; simdgroup_float8x8 mc[2]; ZERO2(mc);
    for (uint k = 0; k < EW; k += 32) {
        if (t < 64) { const uint v = t >> 3; *((threadgroup half4*)sb + t) = v < g.count ? half4(*(device const float4*)(act + (g.start + v) * EW + k + (t & 7) * 4)) : half4(0); }
        unpack_tile<4>(E + XD, (device const half*)(E + XS + 2 * XT), EW, r0, k, t, sa);
        threadgroup_barrier(mem_flags::mem_threadgroup); few_mac(sa, sb, sg, mc); threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    few_store(mc, so, sg); threadgroup_barrier(mem_flags::mem_threadgroup);
    const uint v = t >> 4; if (v < g.count) *(device float4*)(part + (g.start + v) * D + r0 + (t & 15) * 4) = *((threadgroup float4*)so + t);
}
// m[token] += weight * expert output, for the pairs of this batch (sorted positions lo..hi).
kernel void gather(device const float* part [[buffer(0)]], device const uint* at [[buffer(1)]], device const float* wt [[buffer(2)]], device const uint* ids [[buffer(3)]], device const float* pes [[buffer(4)]], device float* m [[buffer(5)]], constant uint4& p [[buffer(6)]],
                   uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]]) {
    const uint row = id.y; float a[PER]; for (uint j = 0; j < PER; j++) a[j] = p.z ? 0.0f : m[row * D + t + 256 * j];
    uint i = 0;      // always in the order of the expert numbers, so the sum does not depend on how the work was cut up
    for (uint q = 0; q < ARCH_TOP; q++) { uint e = ARCH_TOP, best = 0xffffffffu; for (uint x = 0; x < ARCH_TOP; x++) { const uint y = at[row * ARCH_TOP + x]; if (y >= i && y < best) { best = y; e = x; } } i = best; if (e == ARCH_TOP || i >= p.y) break; if (i < p.x) { i++; continue; } const float k = wt[row * ARCH_TOP + e] * pes[ids[row * ARCH_TOP + e]]; for (uint j = 0; j < PER; j++) a[j] += k * part[(i - p.x) * D + t + 256 * j]; i++; }
    for (uint j = 0; j < PER; j++) m[row * D + t + 256 * j] = a[j];
}
kernel void batch_tail(device const float* m [[buffer(0)]], device const float* d [[buffer(4)]], device const float* r [[buffer(5)]], device const float* w1 [[buffer(6)]], device const float* w2 [[buffer(7)]], device const float* wf [[buffer(8)]], device float* h [[buffer(10)]], constant float& ls [[buffer(12)]],
                       uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    float v[PER], s = 0, z = 0; for (uint j = 0; j < PER; j++) { const uint i = row * D + t + 256 * j; s += m[i] * m[i]; v[j] = d[i]; z += v[j] * v[j]; }
    const float km = invrms(tgsum(s, tm, sg, nsg), D), kd = invrms(tgsum(z, tm, sg, nsg), D); s = 0;
    for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; v[j] = v[j] * kd * w1[i] + m[row * D + i] * km * w2[i]; s += v[j] * v[j]; }
    const float kf = invrms(tgsum(s, tm, sg, nsg), D); for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; h[row * D + i] = (r[row * D + i] + v[j] * kf * wf[i]) * ls; }
}

// Attention over many tokens in three steps: scores = Q K^T, softmax, result = P V. The two products use plain 8x8 matrix tiles.
// Key tiles start at absolute positions that are multiples of 64, and masked keys add exact zeros, so a row gets the same bits however the prompt is cut up.
struct SdP { uint n, pos, ring, window, nkv, base, nk, head0; };
template<int HD>
kernel void sd_score(device const float* Q [[buffer(0)]], device const half* K [[buffer(1)]], device float* S [[buffer(2)]], constant SdP& p [[buffer(3)]], uint3 id [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]]) {
    const uint head = p.head0 + id.z, kh = head / (HEADS / p.nkv), k0 = id.x * 64, r0 = id.y * 32 + (sg >> 1) * 16, rows = (p.n + 31) / 32 * 32; simdgroup_float8x8 mc[8]; ZERO(mc);
    device const half* a0 = K + ((ulong)kh * p.ring + (p.base + k0) % p.ring + (sg & 1) * 32) * HD; device const float* b0 = Q + r0 * ROW + head * HD;
    for (uint x = 0; x < HD; x += 8) { simdgroup_half8x8 a[4]; simdgroup_float8x8 b[2]; for (uint j = 0; j < 4; j++) simdgroup_load(a[j], a0 + j * 8 * HD + x, HD); for (uint j = 0; j < 2; j++) simdgroup_load(b[j], b0 + j * 8 * ROW + x, ROW, ulong2(0, 0), true);
        for (uint j = 0; j < 4; j++) for (uint y = 0; y < 2; y++) simdgroup_multiply_accumulate(mc[j * 2 + y], a[j], b[y], mc[j * 2 + y]); }
    device float* o = S + ((ulong)id.z * rows + r0) * p.nk + k0 + (sg & 1) * 32; for (uint j = 0; j < 4; j++) for (uint y = 0; y < 2; y++) simdgroup_store(mc[j * 2 + y], o + y * 8 * p.nk + j * 8, p.nk, ulong2(0, 0), true);
}
kernel void sd_soft(device const float* S [[buffer(0)]], device half* P [[buffer(1)]], device float* sum [[buffer(2)]], constant SdP& p [[buffer(3)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint rows = (p.n + 31) / 32 * 32, row = id.x, me = p.pos + row; const ulong at = ((ulong)id.y * rows + row) * p.nk; float m = -INFINITY, s = 0;
    for (uint k = 0; k < p.nk; k += 64) { const uint2 kp = p.base + k + l * 2 + uint2(0, 1); const float2 a = select(float2(-INFINITY), *(device const float2*)(S + at + k + l * 2), kp <= me && kp + p.window > me); m = max(m, max(a.x, a.y)); } m = simd_max(m);
    for (uint k = 0; k < p.nk; k += 64) { const uint2 kp = p.base + k + l * 2 + uint2(0, 1); const half2 e = select(half2(0), half2(exp(*(device const float2*)(S + at + k + l * 2) - m)), kp <= me && kp + p.window > me); *(device half2*)(P + at + k + l * 2) = e; s += float(e.x) + float(e.y); } s = simd_sum(s); if (l == 0) sum[id.y * rows + row] = s;
}
template<int HD>
kernel void sd_value(device const half* P [[buffer(0)]], device const half* V [[buffer(1)]], device const float* sum [[buffer(2)]], constant SdP& p [[buffer(3)]], device float* y [[buffer(4)]], uint3 id [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint t [[thread_index_in_threadgroup]], threadgroup float* so [[threadgroup(0)]]) {
    const uint head = p.head0 + id.z, kh = head / (HEADS / p.nkv), d0 = id.x * 64 + (sg & 1) * 32, v0 = id.y * 32, r0 = v0 + (sg >> 1) * 16, rows = (p.n + 31) / 32 * 32; simdgroup_float8x8 mc[8]; ZERO(mc); device const half* b0 = P + ((ulong)id.z * rows + r0) * p.nk;
    for (uint k = 0; k < p.nk; k += 8) { simdgroup_half8x8 a[4], b[2]; device const half* v = V + ((ulong)kh * p.ring + (p.base + k) % p.ring) * HD + d0; for (uint j = 0; j < 4; j++) simdgroup_load(a[j], v + j * 8, HD, ulong2(0, 0), true); for (uint j = 0; j < 2; j++) simdgroup_load(b[j], b0 + j * 8 * p.nk + k, p.nk, ulong2(0, 0), true);
        for (uint j = 0; j < 4; j++) for (uint x = 0; x < 2; x++) simdgroup_multiply_accumulate(mc[j * 2 + x], a[j], b[x], mc[j * 2 + x]); }
    tile_store(mc, so, sg); threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint j = 0; j < 4; j++) { const uint c = t * 4 + j, r = v0 + (c >> 4); if (r < p.n) *(device float4*)(y + r * ROW + head * HD + id.x * 64 + (c & 15) * 4) = *((threadgroup float4*)so + c) / sum[id.z * rows + r]; }
}
#define G(HD) template [[host_name("sd_score_" #HD)]] kernel void sd_score<HD>(device const float*, device const half*, device float*, constant SdP&, uint3, uint); \
              template [[host_name("sd_value_" #HD)]] kernel void sd_value<HD>(device const half*, device const half*, device const float*, constant SdP&, device float*, uint3, uint, uint, threadgroup float*);
G(256) G(512)
#undef G

// ---------------------------------------------------------------- the small draft model
// r = (h + norm(a) * wpost) * ls;  y = norm(r) * wnext.  With a == nullptr semantics (n.y = 1): r = h.
kernel void d_mid(device const float* h [[buffer(0)]], device const float* a [[buffer(1)]], device const float* wpost [[buffer(2)]], device const float* wnext [[buffer(3)]], device float* r [[buffer(4)]], device float* y [[buffer(5)]], constant uint2& n [[buffer(6)]], constant float& ls [[buffer(7)]],
                  uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    float v[4], s = 0; const uint per = n.x / 256; if (!n.y) for (uint j = 0; j < per; j++) { v[j] = a[t + 256 * j]; s += v[j] * v[j]; } const float k = invrms(tgsum(s, tm, sg, nsg), n.x); s = 0;
    for (uint j = 0; j < per; j++) { const uint i = t + 256 * j; v[j] = n.y ? h[i] : (h[i] + v[j] * k * wpost[i]) * ls; s += v[j] * v[j]; } const float q = invrms(tgsum(s, tm, sg, nsg), n.x);
    for (uint j = 0; j < per; j++) { const uint i = t + 256 * j; r[i] = v[j]; y[i] = v[j] * q * wnext[i]; }
}
// (token numbers travel as ordinary floats: exact below 2^24; reinterpreted bits would be flushed to zero as denormals)
// Best token of 262,144 and how sure the model is of it: 64 groups first, then one.
kernel void best1(device const float* z [[buffer(0)]], device float2* o [[buffer(1)]], uint g [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    float m = -INFINITY; uint at = 0; for (uint j = 0; j < 16; j++) { const uint i = g * 4096 + j * 256 + t; if (z[i] > m) { m = z[i]; at = i; } }
    const float b = simd_max(m); const uint i = simd_min(m == b ? at : 0xffffffffu); float s = 0; for (uint j = 0; j < 16; j++) s += exp(z[g * 4096 + j * 256 + t] - b); s = simd_sum(s); if (l == 0) { o[(g * 8 + sg) * 2] = float2(b, float(i)); o[(g * 8 + sg) * 2 + 1] = float2(s, 0); }
}
kernel void best2(device const float2* o [[buffer(0)]], device uint* tok [[buffer(1)]], device float* p [[buffer(2)]], uint t [[thread_position_in_grid]]) {
    float m = -INFINITY; uint at = 0; for (uint i = 0; i < 512; i++) m = max(m, o[i * 2].x);       // in two loops: keeping value and number in one loop gave the wrong number (compiler, macOS 26.3)
    for (uint i = 512; i-- > 0;) if (o[i * 2].x == m) at = uint(o[i * 2].y); float s = 0; for (uint i = 0; i < 512; i++) s += o[i * 2 + 1].x * exp(o[i * 2].x - m); tok[0] = at; p[0] = 1.0f / s;
}

// Close to other people's code: this kernel follows mlx-dspark's skinny_qmm.py (MIT, Copyright (c) 2026 erahim3: 8 words, code s per step, columns split over SIMD groups) and takes the 0x6400 / 1032 conversion of a code to a half from llama.cpp's mul_mv_mma.metal (MIT, Copyright (c) 2023-2026 The ggml authors).
// Up to 8 tokens against all weights, for whole passes: the unpacked weights go straight into matrix registers, nothing is staged in threadgroup memory. NT x 8 rows per threadgroup; its NS SIMD groups share the columns.
// In an 8x8 matrix lane l holds two neighbouring numbers: row lr(l), columns lc(l) and lc(l) + 1 (as MLX and llama.cpp use it, both MIT). A 64-column block is 8 words of 8 codes: step s multiplies code s of every word.
inline uint lr(uint l) { return ((l >> 2) & 4) + ((l >> 1) & 3); }
inline uint lc(uint l) { return ((l >> 2) & 2) * 2 + (l & 1) * 2; }
template<int NT, int NS, int B>
kernel void wide(device const uchar* W [[buffer(0)]], device const half* S [[buffer(1)]], device const float* x [[buffer(2)]], device float* y [[buffer(3)]], constant MmP& p [[buffer(4)]], uint id [[threadgroup_position_in_grid]],
                 uint l [[thread_index_in_simdgroup]], uint sg [[simdgroup_index_in_threadgroup]], threadgroup float2* so [[threadgroup(0)]]) {
    const uint fr = lr(l), fc = lc(l), r0 = id * 8 * NT + fr, blocks = p.cols / 64, b1 = blocks * (sg + 1) / NS; simdgroup_float8x8 P[NT]; for (int t = 0; t < NT; t++) P[t] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    device const float* xa = x + min(fc, p.n - 1) * p.xs + fr * 8, *xb = x + min(fc + 1, p.n - 1) * p.xs + fr * 8; const half ma = fc < p.n, mb = fc + 1 < p.n;
    for (uint b = blocks * sg / NS; b < b1; b++) {
        const half4 a0 = half4(*(device const float4*)(xa + b * 64)) * ma, a1 = half4(*(device const float4*)(xa + b * 64 + 4)) * ma, b0 = half4(*(device const float4*)(xb + b * 64)) * mb, b1_ = half4(*(device const float4*)(xb + b * 64 + 4)) * mb;
        uint2 w[NT]; uint4 c[NT]; half sc[NT]; for (int t = 0; t < NT; t++) { const uint r = r0 + t * 8; if (B == 4) w[t] = *(device const uint2*)(W + r * (p.cols / 2) + b * 32 + fc * 4); else c[t] = *(device const uint4*)(W + r * p.cols + b * 64 + fc * 8); sc[t] = S[r * (p.cols / 32) + b * 2 + (fc >> 2)]; }
        for (int s = 0; s < 8; s++) { simdgroup_half8x8 X, A; reinterpret_cast<thread half2&>(X) = s < 4 ? half2(a0[s], b0[s]) : half2(a1[s - 4], b1_[s - 4]);
            for (int t = 0; t < NT; t++) { if (B == 4) reinterpret_cast<thread half2&>(A) = (as_type<half2>(ushort2((w[t] >> (4 * s)) & 15) | ushort2(0x6400)) - 1032.0h) * sc[t]; else { const uint q = s >> 2; reinterpret_cast<thread half2&>(A) = half2(as_type<char4>(c[t][q])[s & 3], as_type<char4>(c[t][q + 2])[s & 3]) * sc[t]; } simdgroup_multiply_accumulate(P[t], A, X, P[t]); } }
    }
    for (int t = 0; t < NT; t++) so[(sg * NT + t) * 32 + l] = reinterpret_cast<thread float2&>(P[t]); threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint i = sg * 32 + l; i < NT * 32; i += NS * 32) { float2 a = 0; for (int g = 0; g < NS; g++) a += so[g * NT * 32 + i]; const uint q = i & 31, r = id * 8 * NT + (i >> 5) * 8 + lr(q), v = lc(q); if (v < p.n) y[v * p.ys + r] = a.x; if (v + 1 < p.n) y[(v + 1) * p.ys + r] = a.y; }
}
#define G(NT, NS) template [[host_name("wide_" #NT "_" #NS)]] kernel void wide<NT, NS, 4>(device const uchar*, device const half*, device const float*, device float*, constant MmP&, uint, uint, uint, threadgroup float2*);
G(4, 4) G(4, 8) G(4, 2) G(2, 4) G(2, 8) G(8, 4) G(8, 2)
#undef G
template [[host_name("wide8_1_8")]] kernel void wide<1, 8, 8>(device const uchar*, device const half*, device const float*, device float*, constant MmP&, uint, uint, uint, threadgroup float2*);      // same bits, 20% faster on the small 8-bit matrices of Qwen4 (more, smaller groups)
template [[host_name("wide8_2_8")]] kernel void wide<2, 8, 8>(device const uchar*, device const half*, device const float*, device float*, constant MmP&, uint, uint, uint, threadgroup float2*);
// One token, with exactly the bits of wide_2_8: on this GPU a matrix multiply-accumulate equals a chain of fused steps in the order of the inner index (tests/matrix_exact.mm), and here that chain is written out. One lane = one row; the 8 SIMD groups share the columns the same way.
kernel void wide_one(device const uchar* W [[buffer(0)]], device const half* S [[buffer(1)]], device const float* x [[buffer(2)]], device float* y [[buffer(3)]], constant MmP& p [[buffer(4)]], uint id [[threadgroup_position_in_grid]],
                     uint l [[thread_index_in_simdgroup]], uint sg [[simdgroup_index_in_threadgroup]], threadgroup float* so [[threadgroup(0)]]) {
    const uint r = id * 32 + l, blocks = p.cols / 64, b1 = blocks * (sg + 1) / 8; device const uchar* w = W + r * (p.cols / 2); device const half* sc = S + r * (p.cols / 32); float P = 0;
    for (uint b = blocks * sg / 8; b < b1; b++) { const uint4 lo = *(device const uint4*)(w + b * 32), hi = *(device const uint4*)(w + b * 32 + 16); const half s0 = sc[b * 2], s1 = sc[b * 2 + 1]; device const float* v = x + b * 64;
        for (uint s = 0; s < 8; s++) { const half4 a = (half4(ushort4((lo >> (4 * s)) & 15)) - 8.0h) * s0, c = (half4(ushort4((hi >> (4 * s)) & 15)) - 8.0h) * s1;
            for (uint j = 0; j < 4; j++) P = fma(float(a[j]), float(half(v[j * 8 + s])), P); for (uint j = 0; j < 4; j++) P = fma(float(c[j]), float(half(v[32 + j * 8 + s])), P); } }
    so[sg * 32 + l] = P; threadgroup_barrier(mem_flags::mem_threadgroup); if (sg == 0) { float a = 0; for (uint g = 0; g < 8; g++) a += so[g * 32 + l]; y[r] = a; }
}
// The same for 8 bits per weight.
kernel void wide8_one(device const uchar* W [[buffer(0)]], device const half* S [[buffer(1)]], device const float* x [[buffer(2)]], device float* y [[buffer(3)]], constant MmP& p [[buffer(4)]], uint id [[threadgroup_position_in_grid]],
                     uint l [[thread_index_in_simdgroup]], uint sg [[simdgroup_index_in_threadgroup]], threadgroup float* so [[threadgroup(0)]]) {
    const uint r = id * 32 + l, blocks = p.cols / 64, b1 = blocks * (sg + 1) / 8; device const uchar* w = W + r * p.cols; device const half* sc = S + r * (p.cols / 32); float P = 0;
    for (uint b = blocks * sg / 8; b < b1; b++) { device const char* c8 = (device const char*)w + b * 64; const half s0 = sc[b * 2], s1 = sc[b * 2 + 1]; device const float* v = x + b * 64;
        for (uint s = 0; s < 8; s++) { const half4 a = half4(c8[s], c8[8 + s], c8[16 + s], c8[24 + s]) * s0, c = half4(c8[32 + s], c8[40 + s], c8[48 + s], c8[56 + s]) * s1;
            for (uint j = 0; j < 4; j++) P = fma(float(a[j]), float(half(v[j * 8 + s])), P); for (uint j = 0; j < 4; j++) P = fma(float(c[j]), float(half(v[32 + j * 8 + s])), P); } }
    so[sg * 32 + l] = P; threadgroup_barrier(mem_flags::mem_threadgroup); if (sg == 0) { float a = 0; for (uint g = 0; g < 8; g++) a += so[g * 32 + l]; y[r] = a; }
}
kernel void flag_kernel(device uint* f [[buffer(0)]], constant uint& v [[buffer(1)]]) { f[0] = v; }

// ---------------------------------------------------------------- Qwen's layer: h += mixer(norm(h)); h += block(norm(h)). Used for one to four tokens and for prompt batches alike.
// h += o, then y = norm(h) * w.
kernel void add_norm(device float* h [[buffer(0)]], device const float* o [[buffer(1)]], device const float* w [[buffer(2)]], device float* y [[buffer(3)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]],
                     uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    float s = 0, v[PER]; for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; v[j] = h[row * D + i] + o[row * ROW + i]; s += v[j] * v[j]; }
    const float k = invrms(tgsum(s, tm, sg, nsg), D); for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; h[row * D + i] = v[j]; y[row * D + i] = v[j] * k * w[i]; }
}
// Queries (with a gate behind each head) and keys: norm, rotation of the first 64 of 256 numbers in pairs (i, i + 32); values go into the cache as they are. The score's 1/16 is put into the queries.
// Qwen4's context: the first WHOLE rows of a head in 16 bits, the later ones in SMALL = 8 or 4, so that more experts fit in memory. Beside them a few bytes per group of numbers (`top`: first those of the keys, then of the values):
// 8 bits: groups of 64 with their largest number as a half; number = code / 127 * largest.  4 bits: groups of 32 with a byte for the step and one for the zero point (in 16ths of a step); number = step * (code - zero / 16).
#ifndef ARCH_WHOLE
#define ARCH_WHOLE 4294967295u
#define ARCH_SMALL 8
#endif
constant uint WHOLE = ARCH_WHOLE, SMALL = ARCH_SMALL, ROWB = 32 * SMALL, SIDE = SMALL == 8 ? 4 : 8, GRP = 256 / SIDE;      // bytes of a row of a head; its groups; numbers per group
#ifdef ARCH_HYPER
#define TURN(pos) ((pos) & 8191)      // Qwen4's rotation table is a ring (Model::turns)
#else
#define TURN(pos) (pos)
#endif
inline uint kv_stride(uint ring) { return ring <= WHOLE ? ring : WHOLE + (ring - WHOLE) / 16 * SMALL; }      // room of one head, counted in rows of 16 bits
inline ulong kv_top(uint ring, uint kind, uint t) { return ((ulong)kind * (ring - WHOLE) + (t - WHOLE)) * SIDE; }      // kind: key head, or nkv + value head
inline ulong kv_small(uint ring, uint kh, uint t) { return ((ulong)kh * kv_stride(ring) + WHOLE) * 512 + (ulong)(t - WHOLE) * ROWB; }      // in bytes
inline half kv_step(uchar a) { return as_type<half>(ushort(((ushort)a << 6) + 0x0c00)); }      // 2^-12 .. 2^4 in steps of at most 6%
inline half2 kv_side(half c) { if (SMALL == 8) return half2(half(float(c) / 127), 0); const uchar2 b = as_type<uchar2>(c); return half2(kv_step(b.x), half(b.y) * 0.0625h); }      // step and zero point of a group
inline half4 kv_four(device const char* row, uint i, half2 s) { if (SMALL == 8) return half4(*(device const char4*)(row + i)) * s.x; const ushort w = *(device const ushort*)(row + i / 2); return (half4((ushort4(w) >> ushort4(0, 4, 8, 12)) & 15) - s.y) * s.x; }      // numbers i .. i + 3
#ifdef ARCH_HYPER
#define TOPS(n) , device half* C [[buffer(n)]]
#else
#define TOPS(n)
#endif
kernel void qkv_plain(device const float* q [[buffer(0)]], device const float* k [[buffer(1)]], device const float* v [[buffer(2)]], device const float* qn [[buffer(3)]], device const float* kn [[buffer(4)]], device const float2* rope [[buffer(5)]], device float* Q [[buffer(6)]],
                      device half* K [[buffer(7)]], device half* V [[buffer(8)]], constant EpiP& p [[buffer(9)]] TOPS(10), uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint head = id.x, row = id.y, pos = p.pos + row, slot = pos % p.ring; const bool isq = head < HEADS, small = !isq && slot >= WHOLE; const uint kh = head - HEADS; const ulong at = isq ? row * ROW + head * 256 : ((ulong)kh * kv_stride(p.ring) + slot) * 256; float both[2][8];
    device const float* x = isq ? q + row * ROW + head * 512 : k + row * ROW + kh * 256; device const float* w = isq ? qn : kn; float s = 0; for (uint j = 0; j < 8; j++) { const float a = x[l * 8 + j]; s += a * a; }
    const float r = invrms(simd_sum(s), 256) * (isq ? 0.0625f : 1.0f);
    for (uint j = 0; j < 8; j++) { const uint i = l * 8 + j; float a = x[i] * r * w[i]; if (i < 2 * p.nrot) { const uint o = i ^ p.nrot; const float b = x[o] * r * w[o]; const float2 cs = rope[TURN(pos) * p.nrot + (i & (p.nrot - 1))]; a = i < p.nrot ? a * cs.x - b * cs.y : a * cs.x + b * cs.y; }
        if (isq) Q[at + i] = a; else if (small) { both[0][j] = a; both[1][j] = v[row * ROW + kh * 256 + i]; } else { K[at + i] = half(a); V[at + i] = half(v[row * ROW + kh * 256 + i]); } }
#ifdef ARCH_HYPER
    if (small) for (uint z = 0; z < 2; z++) { thread const float* y = both[z]; device half* c = C + kv_top(p.ring, z * p.nkv + kh, slot); device char* o = (device char*)(z ? V : K) + kv_small(p.ring, kh, slot);
        if (SMALL == 8) { float m = 0, top = 0; for (uint j = 0; j < 8; j++) m = max(m, fabs(y[j])); for (uint g = 0; g < 4; g++) { const bool mine = l >> 3 == g; const half t = half(simd_max(mine ? m : 0.0f)); if (l == 0) c[g] = t; if (mine) top = float(t); }
            for (uint j = 0; j < 8; j++) o[l * 8 + j] = top > 0 ? char(clamp(rint(y[j] / top * 127), -127.0f, 127.0f)) : char(0); continue; }
        // 4 bits: of six ranges, from all the numbers to three quarters of that, the one with the smallest error
        float lo = 0, hi = 0; for (uint j = 0; j < 8; j++) { lo = min(lo, y[j]); hi = max(hi, y[j]); } lo = quad_min(lo); hi = quad_max(hi); float least = INFINITY; uchar2 best = 0;
        for (uint n = 0; n < 6; n++) { const float want = (hi - lo) * (1 - 0.05f * n) / 15; const uchar a = uchar(clamp((int(as_type<ushort>(half(want))) - 0x0c00 + 32) >> 6, 0, 255)); const float s = float(kv_step(a)), q0 = clamp(rint(16 * (7.5f - (lo + hi) / 2 / s)), 0.0f, 255.0f), q1 = q0 / 16; float e = 0; for (uint j = 0; j < 8; j++) { const float d = y[j] - s * (clamp(rint(y[j] / s + q1), 0.0f, 15.0f) - q1); e += d * d; } e = quad_sum(e); if (e < least) { least = e; best = uchar2(a, uchar(q0)); } }
        const float s = float(kv_step(best.x)), q1 = float(best.y) / 16; if ((l & 3) == 0) c[l >> 2] = as_type<half>(best); for (uint j = 0; j < 8; j += 2) { const uint u = uint(clamp(rint(y[j] / s + q1), 0.0f, 15.0f)), v = uint(clamp(rint(y[j + 1] / s + q1), 0.0f, 15.0f)); o[l * 4 + j / 2] = char(u | v << 4); } }
#endif
}
// The attention's result times its gate, in place.
kernel void gate_out(device float* y [[buffer(0)]], device const float* q [[buffer(1)]], uint2 id [[thread_position_in_grid]]) { const uint i = id.x; y[id.y * ROW + i] *= 1.0f / (1.0f + exp(-q[id.y * ROW + (i >> 8) * 512 + 256 + (i & 255)])); }

// Gated delta net: per value head a state of 128 columns of 128 numbers. A token does: s = s * g; d = (v - s.k) * b; s = s + k d; out = s.q.
// The columns do not depend on each other, so one SIMD group walks one column through all tokens.
// Guessed tokens: the state in memory stays before them; k, d and g of each are kept, and the next pass first applies those of the tokens that were accepted. Nothing has to be copied or undone.
struct DelP { uint n, pos, commit, all; };
kernel void delta_ab(device const float* x [[buffer(0)]], device const bfloat* A [[buffer(1)]], device const bfloat* Bm [[buffer(2)]], device const float* alog [[buffer(3)]], device const float* dt [[buffer(4)]], device float* gb [[buffer(5)]],
                     uint row [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    device const bfloat* W = sg < 4 ? A : Bm; const uint first = (sg & 3) * 8;       // 8 SIMD groups: 32 decays, then 32 write strengths
    for (uint r = first; r < first + 8; r += 4) { float4 a = 0; for (uint j = 0; j < D / 128; j++) { const uint i = j * 128 + l * 4; const float4 v = *(device const float4*)(x + row * D + i); for (uint c = 0; c < 4; c++) a[c] += dot(v, float4(*(device const bfloat4*)(W + (r + c) * D + i))); }
        a = simd_sum(a); if (l < 4) { const uint h = r + l; const float z = a[l]; if (sg < 4) { const float u = z + dt[h]; gb[row * 64 + h] = exp(-exp(alog[h]) * (max(u, 0.0f) + log(1.0f + exp(-abs(u))))); } else gb[row * 64 + 32 + h] = 1.0f / (1.0f + exp(-z)); } }
}
// Convolution over this and the three earlier tokens, SiLU; queries and keys to length one (queries also / sqrt(128)). Heads: 16 queries, 16 keys, 32 values.
kernel void delta_in(device const float* x [[buffer(0)]], device const float* past [[buffer(1)]], device const bfloat* W [[buffer(2)]], device float* y [[buffer(3)]], constant DelP& p [[buffer(4)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint c = id.x * 128 + l * 4; float4 a = 0;
    for (uint j = 0; j < 4; j++) { const uint pos = p.pos + id.y + j; if (pos < 3) continue; const float4 w = float4(W[c * 4 + j], W[(c + 1) * 4 + j], W[(c + 2) * 4 + j], W[(c + 3) * 4 + j]);
        a += w * (id.y + j >= 3 ? *(device const float4*)(x + (id.y + j - 3) * ROW + c) : *(device const float4*)(past + ((pos - 3) & 15) * 8192 + c)); }
    a = a / (1.0f + exp(-a)); if (id.x < 32) a *= rsqrt(simd_sum(dot(a, a)) + 1e-6f) * (id.x < 16 ? 0.08838834764831845f : 1.0f); *(device float4*)(y + id.y * ROW + c) = a;
}
kernel void delta_run(device float* S [[buffer(0)]], device const float* u [[buffer(1)]], device const float* gb [[buffer(2)]], device const float* pk [[buffer(3)]], device const float* pd [[buffer(4)]], device const float* pg [[buffer(5)]], device float* nd [[buffer(6)]], device float* y [[buffer(7)]],
                      constant DelP& p [[buffer(8)]] BAD(9), uint2 id [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    const uint h = id.y, col = id.x * 8 + sg, c = h * 128 + col, kh = (h >> 1) * 128 + l * 4; device float4* s = (device float4*)(S + c * 128 + l * 4); float4 a = *s;
    for (uint r = 0; r < p.commit; r++) a = fma(*(device const float4*)(pk + r * 2048 + kh), pd[r * 4096 + c], a * pg[r * 32 + h]); if (p.commit && !ISBAD) *s = a;
    for (uint r = 0; r < p.n; r++) { const float4 k = *(device const float4*)(u + r * ROW + 2048 + kh), q = *(device const float4*)(u + r * ROW + kh); a *= gb[r * 64 + h];
        const float d = (u[r * ROW + 4096 + c] - simd_sum(dot(a, k))) * gb[r * 64 + 32 + h]; a = fma(k, d, a); const float o = simd_sum(dot(a, q)); if (l == 0) { y[r * ROW + c] = o; if (!p.all) nd[r * 4096 + c] = d; } }
    if (p.all) *s = a;
}
#ifdef ARCH_HYPER
// The same with 8 columns per SIMD group, as in delta_run8 below. Same bits.
kernel void delta_pass8(device float* S [[buffer(0)]], device const float* u [[buffer(1)]], device const float* gb [[buffer(2)]], device const float* pk [[buffer(3)]], device const float* pd [[buffer(4)]], device const float* pg [[buffer(5)]], device float* nd [[buffer(6)]], device float* y [[buffer(7)]],
                        constant DelP& p [[buffer(8)]] BAD(9), uint2 id [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    const uint h = id.y, c = h * 128 + id.x * 32 + sg * 8, kh = (h >> 1) * 128 + l * 4; device float4* s = (device float4*)(S + c * 128 + l * 4); float4 a[8]; for (uint j = 0; j < 8; j++) a[j] = s[j * 32];
    for (uint r = 0; r < p.commit; r++) { const float4 k = *(device const float4*)(pk + r * 2048 + kh); const float g = pg[r * 32 + h]; device const float* d = pd + r * 4096 + c; for (uint j = 0; j < 8; j++) a[j] = fma(k, d[j], a[j] * g); }
    if (p.commit && !ISBAD) for (uint j = 0; j < 8; j++) s[j * 32] = a[j];
    for (uint r = 0; r < p.n; r++) { device const float* w = u + r * ROW; const float4 k = *(device const float4*)(w + 2048 + kh), q = *(device const float4*)(w + kh); const float g = gb[r * 64 + h], b = gb[r * 64 + 32 + h]; float t[8], o[8], d[8];
        for (uint j = 0; j < 8; j++) { a[j] *= g; t[j] = dot(a[j], k); } for (uint j = 0; j < 8; j++) t[j] = simd_sum(t[j]);
        for (uint j = 0; j < 8; j++) { d[j] = (w[4096 + c + j] - t[j]) * b; a[j] = fma(k, d[j], a[j]); o[j] = dot(a[j], q); } for (uint j = 0; j < 8; j++) o[j] = simd_sum(o[j]);
        if (l < 8) { y[r * ROW + c + l] = o[l]; nd[r * 4096 + c + l] = d[l]; } }
}
#endif
// The same for a prompt, with 8 columns per SIMD group: they share the reads of the keys and queries, and their sums do not wait for each other (the idea is TUFF's, gdn.metal, Apache-2.0). Same order of operations, so the same bits.
kernel void delta_run8(device float* S [[buffer(0)]], device const float* u [[buffer(1)]], device const float* gb [[buffer(2)]], device float* y [[buffer(7)]], constant DelP& p [[buffer(8)]],
                       uint2 id [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    const uint h = id.y, c = h * 128 + id.x * 32 + sg * 8, kh = (h >> 1) * 128 + l * 4; device float4* s = (device float4*)(S + c * 128 + l * 4); float4 a[8]; for (uint j = 0; j < 8; j++) a[j] = s[j * 32];
    for (uint r = 0; r < p.n; r++) { device const float* w = u + r * ROW; const float4 k = *(device const float4*)(w + 2048 + kh), q = *(device const float4*)(w + kh); const float g = gb[r * 64 + h], b = gb[r * 64 + 32 + h]; float t[8], o[8];
        for (uint j = 0; j < 8; j++) { a[j] *= g; t[j] = dot(a[j], k); } for (uint j = 0; j < 8; j++) t[j] = simd_sum(t[j]);
        const float4 v0 = *(device const float4*)(w + 4096 + c), v1 = *(device const float4*)(w + 4096 + c + 4);
        for (uint j = 0; j < 8; j++) { const float d = ((j < 4 ? v0[j & 3] : v1[j & 3]) - t[j]) * b; a[j] = fma(k, d, a[j]); o[j] = dot(a[j], q); } for (uint j = 0; j < 8; j++) o[j] = simd_sum(o[j]);
        if (l < 8) y[r * ROW + c + l] = o[l]; }
    for (uint j = 0; j < 8; j++) s[j * 32] = a[j];
}
// Keeps what later tokens need: raw inputs of the convolution (rows by position modulo 16: 8 guesses and what was before them) and, for guesses, keys and decays.
kernel void delta_keep(device const float* x [[buffer(0)]], device const float* u [[buffer(1)]], device const float* gb [[buffer(2)]], device float* past [[buffer(3)]], device float* nk [[buffer(4)]], device float* ng [[buffer(5)]], constant DelP& p [[buffer(6)]], uint2 id [[thread_position_in_grid]]) {
    const uint r = p.n - 1 - id.y; past[((p.pos + r) & 15) * 8192 + id.x] = x[r * ROW + id.x]; if (!p.all) { if (id.x < 2048) nk[r * 2048 + id.x] = u[r * ROW + 2048 + id.x]; if (id.x < 32) ng[r * 32 + id.x] = gb[r * 64 + id.x]; }
}
kernel void delta_out(device float* y [[buffer(0)]], device const float* z [[buffer(1)]], device const float* w [[buffer(2)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint i = id.y * ROW + id.x * 128 + l * 4; const float4 a = *(device const float4*)(y + i), g = *(device const float4*)(z + i); const float k = rsqrt(simd_sum(dot(a, a)) / 128 + 1e-6f);
    *(device float4*)(y + i) = a * k * *(device const float4*)(w + l * 4) *
#ifdef ARCH_HYPER
        (1.0f / (1.0f + exp(-g)));      // Qwen4 closes this gate with a sigmoid
#else
        (g / (1.0f + exp(-g)));
#endif
}

// ---------------------------------------------------------------- Qwen4 (checked against mlx-lm's qwen4_exp, MIT; code our own). A token has four states of D numbers (streams). Every mixer reads one mixture of them and adds its result to each with its own strength.
constant uint HC = 4, HD4 = HC * D;
inline float sigm(float x) { return 1.0f / (1.0f + exp(-x)); }
kernel void hc_start(device const float* a [[buffer(0)]], device float* h [[buffer(1)]], uint2 id [[thread_position_in_grid]]) { for (uint s = 0; s < HC; s++) h[id.y * HD4 + s * D + id.x] = a[id.y * D + id.x]; }
kernel void hc_norm(device const float* h [[buffer(0)]], device const float* w [[buffer(1)]], device float* y [[buffer(2)]], uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]],
                    uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    const uint o = id.y * HD4 + id.x * D + t; float s = 0; for (uint j = 0; j < PER; j++) { const float a = h[o + 256 * j]; s += a * a; }
    const float k = invrms(tgsum(s, tm, sg, nsg), D); for (uint j = 0; j < PER; j++) y[o + 256 * j] = h[o + 256 * j] * k * w[id.x * D + t + 256 * j];
}
kernel void hc_norm2(device const float* h [[buffer(0)]], device const float* w [[buffer(1)]], device float* y [[buffer(2)]], device half* z [[buffer(3)]], uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]],
                     uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {      // also leaves the result in 16 bits, for the matrix after it
    const uint o = id.y * HD4 + id.x * D + t; float s = 0; for (uint j = 0; j < PER; j++) { const float a = h[o + 256 * j]; s += a * a; }
    const float k = invrms(tgsum(s, tm, sg, nsg), D); for (uint j = 0; j < PER; j++) { const float v = h[o + 256 * j] * k * w[id.x * D + t + 256 * j]; y[o + 256 * j] = v; z[o + 256 * j] = half(v); }
}
// The narrow layer between the two mixing matrices, and how strongly the result will be added to each stream (not for the last mixture, which has no matrix for it).
kernel void hc_mid(device const float* x [[buffer(0)]], device const bfloat* W [[buffer(1)]], device float* d [[buffer(2)]], device float* c [[buffer(3)]], constant uint& last [[buffer(4)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]],
                   uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    const float v = d[row * ROW + t] / HC; d[row * ROW + t] = v * sigm(v); if (last) return;
    for (uint k = 0; k < HC; k++) { float s = 0; for (uint i = t; i < HD4; i += 256) s += x[row * HD4 + i] * float(W[k * HD4 + i]); s = tgsum(s, tm, sg, nsg); if (t == 0) c[row * HC + k] = 2 * sigm(s / HC); }
}
// The two halves of hc_mid apart: the strengths need only x, so they can run next to the first matrix.
kernel void hc_strength(device const float* x [[buffer(0)]], device const bfloat* W [[buffer(1)]], device float* c [[buffer(2)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]],
                        uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    float s[HC]; for (uint k = 0; k < HC; k++) s[k] = 0;
    for (uint i = t; i < HD4; i += 1024) { float v[4]; bfloat w[4][HC]; for (uint q = 0; q < 4; q++) { v[q] = x[row * HD4 + i + q * 256]; for (uint k = 0; k < HC; k++) w[q][k] = W[k * HD4 + i + q * 256]; }      // read together, added in the old order
        for (uint q = 0; q < 4; q++) for (uint k = 0; k < HC; k++) s[k] += v[q] * float(w[q][k]); }
    for (uint k = 0; k < HC; k++) { const float a = tgsum(s[k], tm, sg, nsg); if (t == 0) c[row * HC + k] = 2 * sigm(a / HC); }
}
kernel void hc_act(device float* d [[buffer(0)]], uint2 id [[thread_position_in_grid]]) { const float v = d[id.y * ROW + id.x] / HC; d[id.y * ROW + id.x] = v * sigm(v); }
kernel void hc_mix(device const float* u [[buffer(0)]], device const float* x [[buffer(1)]], device float* a [[buffer(2)]], uint2 id [[thread_position_in_grid]]) {
    float s = 0; for (uint k = 0; k < HC; k++) s += sigm(u[id.y * ROW + k * D + id.x]) * x[id.y * HD4 + k * D + id.x]; a[id.y * D + id.x] = s / HC;
}
kernel void hc_add(device float* h [[buffer(0)]], device const float* o [[buffer(1)]], device const float* c [[buffer(2)]] BAD(9), uint2 id [[thread_position_in_grid]]) { if (ISBAD) return; h[id.y * HD4 + id.x] += c[id.y * HC + id.x / D] * o[id.y * ROW + id.x % D]; }
// Experts (all = 0: eight parts in rank order; 1: already added up) plus the shared expert times its gate, added to every stream.
kernel void hc_tail(device const float* part [[buffer(0)]], device const float* wt [[buffer(1)]], device const float* x [[buffer(2)]], device const bfloat* W [[buffer(3)]], device const float* d [[buffer(4)]], device const float* c [[buffer(5)]], device float* h [[buffer(6)]], constant uint2& p [[buffer(7)]] BAD(9),
                    uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    if (ISBAD) return; float s = 0; for (uint i = t; i < D; i += 256) s += x[row * D + i] * float(W[i]); const float g = sigm(tgsum(s, tm, sg, nsg));
    for (uint i = t; i < D; i += 256) { float v = 0; if (p.x) v = part[row * D + i]; else for (uint e = 0; e < 8; e++) v += wt[row * 8 + e] * part[(row * 8 + e) * D + i]; v += g * d[row * p.y + i]; for (uint k = 0; k < HC; k++) h[row * HD4 + k * D + i] += c[row * HC + k] * v; }
}
// The n-gram layer: one looked-up vector per token gives a key and a value; every stream takes the value as far as its own state agrees with the key. A convolution over tokens t, t-3, t-6 and t-9 follows; its inputs stay in a ring of 32 rows.
kernel void ng_gate(device const float* key [[buffer(0)]], device const float* val [[buffer(1)]], device const float* h [[buffer(2)]], device const float* wk [[buffer(3)]], device const float* wq [[buffer(4)]], device const float* wc [[buffer(5)]], device float* y [[buffer(6)]], device float* x [[buffer(7)]],
                    uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    const uint o = id.x * D, r = id.y * ROW, q = id.y * HD4 + o; float sk = 0, sq = 0, dt = 0, sv = 0;
    for (uint i = t; i < D; i += 256) { const float a = key[r + o + i], b = h[q + i], v = val[r + i]; sk += a * a; sq += b * b; dt += a * wk[o + i] * b * wq[o + i]; sv += v * v; }
    const float nk = invrms(tgsum(sk, tm, sg, nsg), D), nq = invrms(tgsum(sq, tm, sg, nsg), D); float g = tgsum(dt, tm, sg, nsg) * nk * nq * ARCH_UNROOT; g = sigm(sqrt(max(abs(g), 1e-6f)) * sign(g));
    const float nv = invrms(tgsum(sv, tm, sg, nsg) * g * g, D); for (uint i = t; i < D; i += 256) { const float v = g * val[r + i]; y[r + o + i] = v; x[r + o + i] = v * nv * wc[o + i]; }
}
kernel void ng_conv(device const float* x [[buffer(0)]], device const float* past [[buffer(1)]], device const bfloat* W [[buffer(2)]], device const float* y [[buffer(3)]], device float* h [[buffer(4)]], constant uint2& p [[buffer(5)]] BAD(9), uint2 id [[thread_position_in_grid]]) {
    if (ISBAD) return; float a = 0; for (uint j = 0; j < 4; j++) { const uint back = 3 * (3 - j); if (p.y + id.y < back) continue; a += float(W[id.x * 4 + j]) * (id.y >= back ? x[(id.y - back) * ROW + id.x] : past[((p.y + id.y - back) & 31) * HD4 + id.x]); }
    h[id.y * HD4 + id.x] += y[id.y * ROW + id.x] + a * sigm(a);
}
kernel void ng_keep(device const float* x [[buffer(0)]], device float* past [[buffer(1)]], constant uint2& p [[buffer(2)]], uint2 id [[thread_position_in_grid]]) { const uint r = p.x - 1 - id.y; past[((p.y + r) & 31) * HD4 + id.x] = x[r * ROW + id.x]; }

// ---------------------------------------------------------------- DFlash draft model (structure: z-lab; code our own): guesses 7 tokens in one go. 32 query heads of 128 on 8 key heads.
// Seen from one key head, its 4 query heads times 8 rows are 32 queries: exactly one tile.
struct FlP { uint n, pos, ring, base, nk, window, full, twin; };       // twin 1: every key head serves two groups of 4 query heads (version 2: 16 query heads on 2 key heads)
kernel void fl_tap(device const float* h [[buffer(0)]], device float* f [[buffer(1)]], constant uint2& p [[buffer(2)]], uint2 id [[thread_position_in_grid]]) { f[(id.y * p.x + p.y) * D + id.x] = h[id.y * D + id.x]; }
inline float fl_turn(device const float* x, device const float* w, device const float2* rope, uint i, float r) { const uint o = i ^ 64; const float a = x[i] * w[i] * r, b = x[o] * w[o] * r; const float2 c = rope[i & 63]; return i < 64 ? a * c.x - b * c.y : a * c.x + b * c.y; }
kernel void fl_keys(device const float* k [[buffer(0)]], device const float* v [[buffer(1)]], device const float* kn [[buffer(2)]], device const float2* rope [[buffer(3)]], device half* K [[buffer(4)]], device half* V [[buffer(5)]], constant FlP& p [[buffer(6)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    device const float* x = k + id.y * ROW + id.x * 128; float s = 0; for (uint j = 0; j < 4; j++) s += x[l * 4 + j] * x[l * 4 + j]; const float r = invrms(simd_sum(s), 128); const uint pos = p.pos + id.y; const ulong at = ((ulong)id.x * p.ring + pos) * 128;
    for (uint j = 0; j < 4; j++) { const uint i = l * 4 + j; K[at + i] = half(fl_turn(x, kn, rope + pos * 64, i, r)); V[at + i] = half(v[id.y * ROW + id.x * 128 + i]); }
}
// Queries, times 1/sqrt(128), in the order key head, query head of that key head, row.
kernel void fl_query(device const float* q [[buffer(0)]], device const float* qn [[buffer(1)]], device const float2* rope [[buffer(2)]], device float* Q [[buffer(3)]], constant FlP& p [[buffer(4)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    device const float* x = q + id.y * ROW + id.x * 128; float s = 0; for (uint j = 0; j < 4; j++) s += x[l * 4 + j] * x[l * 4 + j]; const float r = invrms(simd_sum(s), 128) * 0.08838834764831845f;
    for (uint j = 0; j < 4; j++) { const uint i = l * 4 + j; Q[(id.x * 8 + id.y) * 128 + i] = fl_turn(x, qn, rope + (p.pos + id.y) * 64, i, r); }
}
kernel void fl_score(device const float* Q [[buffer(0)]], device const half* K [[buffer(1)]], device float* S [[buffer(2)]], constant FlP& p [[buffer(3)]], uint2 id [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]]) {
    const uint r0 = id.y * 32 + (sg >> 1) * 16, k0 = id.x * 64 + (sg & 1) * 32; simdgroup_float8x8 mc[8]; ZERO(mc); device const half* a0 = K + ((ulong)(id.y >> p.twin) * p.ring + p.base + k0) * 128; device const float* b0 = Q + r0 * 128;
    for (uint x = 0; x < 128; x += 8) { simdgroup_half8x8 a[4]; simdgroup_float8x8 b[2]; for (uint j = 0; j < 4; j++) simdgroup_load(a[j], a0 + j * 1024 + x, 128); for (uint j = 0; j < 2; j++) simdgroup_load(b[j], b0 + j * 1024 + x, 128, ulong2(0, 0), true);
        for (uint j = 0; j < 4; j++) for (uint y = 0; y < 2; y++) simdgroup_multiply_accumulate(mc[j * 2 + y], a[j], b[y], mc[j * 2 + y]); }
    device float* o = S + (ulong)r0 * p.nk + k0; for (uint j = 0; j < 4; j++) for (uint y = 0; y < 2; y++) simdgroup_store(mc[j * 2 + y], o + y * 8 * p.nk + j * 8, p.nk, ulong2(0, 0), true);
}
// A full layer looks at everything, also at the later places of the block; the others look back only, one window far.
kernel void fl_soft(device const float* S [[buffer(0)]], device half* P [[buffer(1)]], device float* sum [[buffer(2)]], constant FlP& p [[buffer(3)]], uint q [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint me = p.full ? p.pos + p.n - 1 : p.pos + (q & 7); const ulong at = (ulong)q * p.nk; float m = -INFINITY, s = 0;
    for (uint k = 0; k < p.nk; k += 64) { const uint2 kp = p.base + k + l * 2 + uint2(0, 1); const float2 a = select(float2(-INFINITY), *(device const float2*)(S + at + k + l * 2), kp <= me && (p.full || kp + p.window > me)); m = max(m, max(a.x, a.y)); } m = simd_max(m);
    for (uint k = 0; k < p.nk; k += 64) { const uint2 kp = p.base + k + l * 2 + uint2(0, 1); const half2 e = select(half2(0), half2(exp(*(device const float2*)(S + at + k + l * 2) - m)), kp <= me && (p.full || kp + p.window > me)); *(device half2*)(P + at + k + l * 2) = e; s += float(e.x) + float(e.y); } s = simd_sum(s); if (l == 0) sum[q] = s;
}
kernel void fl_value(device const half* P [[buffer(0)]], device const half* V [[buffer(1)]], device const float* sum [[buffer(2)]], constant FlP& p [[buffer(3)]], device float* y [[buffer(4)]], uint2 id [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint t [[thread_index_in_threadgroup]], threadgroup float* so [[threadgroup(0)]]) {
    const uint d0 = id.x * 64 + (sg & 1) * 32, r0 = id.y * 32 + (sg >> 1) * 16; simdgroup_float8x8 mc[8]; ZERO(mc); device const half* b0 = P + (ulong)r0 * p.nk;
    for (uint k = 0; k < p.nk; k += 8) { simdgroup_half8x8 a[4], b[2]; device const half* v = V + ((ulong)(id.y >> p.twin) * p.ring + p.base + k) * 128 + d0; for (uint j = 0; j < 4; j++) simdgroup_load(a[j], v + j * 8, 128, ulong2(0, 0), true); for (uint j = 0; j < 2; j++) simdgroup_load(b[j], b0 + j * 8 * p.nk + k, p.nk, ulong2(0, 0), true);
        for (uint j = 0; j < 4; j++) for (uint x = 0; x < 2; x++) simdgroup_multiply_accumulate(mc[j * 2 + x], a[j], b[x], mc[j * 2 + x]); }
    tile_store(mc, so, sg); threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint j = 0; j < 4; j++) { const uint c = t * 4 + j, q = c >> 4; *(device float4*)(y + (q & 7) * ROW + (id.y * 4 + (q >> 3)) * 128 + id.x * 64 + (c & 15) * 4) = *((threadgroup float4*)so + c) / sum[id.y * 32 + q]; }
}
// Best token per row and how sure the model is of it.
kernel void fl_best1(device const float* z [[buffer(0)]], device float2* o [[buffer(1)]], constant uint2& p [[buffer(2)]], uint2 g [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    device const float* y = z + (ulong)g.y * p.x; float m = -INFINITY; uint at = 0; for (uint j = 0; j < 16; j++) { const uint i = g.x * 4096 + j * 256 + t; if (i < p.x && y[i] > m) { m = y[i]; at = i; } }
    const float b = simd_max(m); const uint i0 = simd_min(m == b ? at : 0xffffffffu); float s = 0; for (uint j = 0; j < 16; j++) { const uint i = g.x * 4096 + j * 256 + t; if (i < p.x) s += exp(y[i] - b); } s = simd_sum(s); if (l == 0) { device float2* r = o + ((g.y * p.y + g.x) * 8 + sg) * 2; r[0] = float2(b, float(i0)); r[1] = float2(b == -INFINITY ? 0.0f : s, 0); }
}
kernel void fl_best2(device const float2* o [[buffer(0)]], device uint* tok [[buffer(1)]], device float* pr [[buffer(2)]], constant uint2& p [[buffer(3)]], uint row [[thread_position_in_grid]]) {
    device const float2* r = o + (ulong)row * p.y * 16; const uint n = p.y * 8; float m = -INFINITY; for (uint i = 0; i < n; i++) m = max(m, r[i * 2].x); uint at = 0; for (uint i = n; i-- > 0;) if (r[i * 2].x == m) at = uint(r[i * 2].y);
    float s = 0; for (uint i = 0; i < n; i++) if (r[i * 2 + 1].x > 0) s += r[i * 2 + 1].x * exp(r[i * 2].x - m); tok[row] = at; pr[row] = 1 / s;
}
// Version 2: every token is mixed with the one before it in the block. Weights: a fixed one per channel plus one per 16 channels that the draft model computes from the token itself. p: side (0 before, 1 after), strides of x and y.
kernel void fl_conv(device const float* x [[buffer(0)]], device const float* c [[buffer(1)]], device const float* base [[buffer(2)]], device float* y [[buffer(3)]], constant uint4& p [[buffer(4)]], uint2 id [[thread_position_in_grid]]) {
    device const float* b = base + p.x * 2 * D + id.x, *k = c + id.y * ROW + p.x * (D / 8) + id.x / 16; float v = (b[0] + k[0]) * x[id.y * p.y + id.x]; if (id.y) v += (b[D] + k[D / 16]) * x[(id.y - 1) * p.y + id.x]; y[id.y * p.z + id.x] = v;
}

// ---------------------------------------------------------------- Qwen4's sparse attention (beyond 2,048 tokens a query sees its best 512 blocks of 4 keys, plus the block it is still in)
// The rule comes from Apple's mlx-lm (models/qwen4_exp/layers.py, MIT, Copyright (c) 2023 Apple Inc.); the kernels are our own.
// Everything here keeps one rule: the result of a row depends on that row alone, never on the other rows of the pass or on how the prompt was cut.
constant uint QS_LIVE = 2048;      // words of 32 blocks that qs_pick can list
constant uint QS_TOP = 512, QS_W = 640, QS_L = 516;      // blocks per query; width of a projected row (4 queries of 128, then the key of 128); room for one list of blocks
struct QsP { uint n, pos, ring, nb, nkv, kept, pad[2]; };
inline uint qs_room(uint nb) { return min(nb / 2, 8 * (QS_TOP + 1)); }      // most chunks that eight rows can need together
      // nb: blocks per row of scores, a multiple of 64

// The key of a block: mean of its four raw keys (this pass, or the ring of the last 16), norm, rotation to the block's first token.
inline float qs_mean(device const float* x, device const float* past, uint pos, uint b, uint i) {
    float s = 0; for (uint j = 0; j < 4; j++) { const uint t = b * 4 + j; s += t >= pos ? x[(t - pos) * QS_W + 512 + i] : past[(t & 15) * 128 + i]; } return s * 0.25f;
}
kernel void qs_keys(device const float* x [[buffer(0)]], device const float* past [[buffer(1)]], device const float* w [[buffer(2)]], device const float2* rope [[buffer(3)]], device half* B [[buffer(4)]], constant QsP& p [[buffer(5)]],
                    uint g [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint b = p.pos / 4 + g; float v[4], s = 0; for (uint j = 0; j < 4; j++) { v[j] = qs_mean(x, past, p.pos, b, l * 4 + j); s += v[j] * v[j]; } const float r = invrms(simd_sum(s), 128);
    for (uint j = 0; j < 4; j++) { const uint i = l * 4 + j; float a = v[j] * r * w[i]; if (i < 64) { const uint o = i ^ 32; const float c = qs_mean(x, past, p.pos, b, o) * r * w[o]; const float2 cs = rope[TURN(b * 4) * 32 + (i & 31)]; a = i < 32 ? a * cs.x - c * cs.y : a * cs.x + c * cs.y; }
        B[b * 128 + i] = half(a); }
}
kernel void qs_keep(device const float* x [[buffer(0)]], device float* past [[buffer(1)]], constant QsP& p [[buffer(2)]], uint2 id [[thread_position_in_grid]]) { const uint r = p.n - 1 - id.y; past[((p.pos + r) & 15) * 128 + id.x] = x[r * QS_W + 512 + id.x]; }
kernel void qs_query(device const float* x [[buffer(0)]], device const float* w [[buffer(1)]], device const float2* rope [[buffer(2)]], device float* q [[buffer(3)]], constant QsP& p [[buffer(4)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    device const float* v = x + id.y * QS_W + id.x * 128; float s = 0; for (uint j = 0; j < 4; j++) s += v[l * 4 + j] * v[l * 4 + j]; const float r = invrms(simd_sum(s), 128);
    for (uint j = 0; j < 4; j++) { const uint i = l * 4 + j; float a = v[i] * r * w[i]; if (i < 64) { const uint o = i ^ 32; const float c = v[o] * r * w[o]; const float2 cs = rope[TURN(p.pos + id.y) * 32 + (i & 31)]; a = i < 32 ? a * cs.x - c * cs.y : a * cs.x + c * cs.y; }
        q[id.y * 512 + id.x * 128 + i] = a; }
}
// Score of a block = sum over the 4 heads of max(0, q.k). The reference also divides by sqrt(128); that changes no order, so it is left out.
// Tiles of 64 blocks x RT rows (32 for a prompt, 8 for a small pass), always at the same absolute blocks.
template<int RT>
kernel void qs_score(device const float* q [[buffer(0)]], device const half* B [[buffer(1)]], device float* S [[buffer(2)]], constant QsP& p [[buffer(3)]], uint2 id [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]], threadgroup float* so [[threadgroup(0)]]) {
    constexpr uint NA = RT == 32 ? 4 : 2, NB = RT == 32 ? 2 : 1, M = RT / 8; const uint b0 = id.x * 64, r0 = id.y * RT, bs = RT == 32 ? (sg & 1) * 32 : sg * 16, rs = RT == 32 ? (sg >> 1) * 16 : 0, t = sg * 32 + l; float4 acc[M]; for (uint j = 0; j < M; j++) acc[j] = 0;
    for (uint h = 0; h < 4; h++) { simdgroup_float8x8 mc[NA * NB]; for (uint z = 0; z < NA * NB; z++) mc[z] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        for (uint x = 0; x < 128; x += 8) { simdgroup_half8x8 a[NA]; simdgroup_float8x8 b[NB]; for (uint j = 0; j < NA; j++) simdgroup_load(a[j], B + (b0 + bs + j * 8) * 128 + x, 128); for (uint y = 0; y < NB; y++) simdgroup_load(b[y], q + (r0 + rs + y * 8) * 512 + h * 128 + x, 512, ulong2(0, 0), true);
            for (uint j = 0; j < NA; j++) for (uint y = 0; y < NB; y++) simdgroup_multiply_accumulate(mc[j * NB + y], a[j], b[y], mc[j * NB + y]); }
        for (uint j = 0; j < NA; j++) for (uint y = 0; y < NB; y++) simdgroup_store(mc[j * NB + y], so + (rs + y * 8) * 64 + bs + j * 8, 64, ulong2(0, 0), true);
        threadgroup_barrier(mem_flags::mem_threadgroup); for (uint j = 0; j < M; j++) acc[j] += max(*((threadgroup const float4*)so + t * M + j), 0.0f); threadgroup_barrier(mem_flags::mem_threadgroup); }
    for (uint j = 0; j < M; j++) { const uint c = t * M + j; *(device float4*)(S + (r0 + (c >> 4)) * p.nb + b0 + (c & 15) * 4) = acc[j]; }
    if (RT == 32) { float z = 0; for (uint j = 0; j < M; j++) z = max(z, max(max(acc[j].x, acc[j].y), max(acc[j].z, acc[j].w))); z = max(z, quad_shuffle_xor(z, 1)); if (!(t & 1)) S[(ulong)256 * p.nb + (r0 + (t >> 2)) * (p.nb / 32) + id.x * 2 + (t >> 1 & 1)] = z; }      // the largest of every 32 blocks, for qs_pick
}
#define G(RT) template [[host_name("qs_score_" #RT)]] kernel void qs_score<RT>(device const float*, device const half*, device float*, constant QsP&, uint2, uint, uint, threadgroup float*);
G(8) G(32)
#undef G

// The best 512 complete blocks of one row: highest score first, equal scores: lowest block first. The 512th score is found exactly, four bits at a time (scores are >= 0, so their bits sort like whole numbers).
// Out, small pass: the blocks in rising order, then the row's own partial block. Out, prompt: a bit per complete block.
inline uint qs_rank(float s, bool seen) { return seen ? as_type<uint>(s) + 1 : 0; }
inline uint qs_before(uint x, threadgroup uint* tc, uint sg, thread uint& all) {      // sum of x over the threads before this one
    const uint s = simd_sum(x), e = simd_prefix_exclusive_sum(x); if (simd_is_first()) tc[sg] = s; threadgroup_barrier(mem_flags::mem_threadgroup); uint a = 0; all = 0; for (uint k = 0; k < 8; k++) { if (k < sg) a += tc[k]; all += tc[k]; } threadgroup_barrier(mem_flags::mem_threadgroup); return a + e;
}
template<bool LIST>
kernel void qs_pick(device const float* S [[buffer(0)]], device uint* L [[buffer(1)]], device uint* R [[buffer(2)]], constant QsP& p [[buffer(3)]], uint row [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]],
                    threadgroup uint* tc [[threadgroup(0)]], threadgroup uint* tot [[threadgroup(1)]], threadgroup ushort* live [[threadgroup(2)]]) {
    const uint me = sg * 32 + l, len = p.pos + row + 1, seen = len / 4; device const float* s = S + (ulong)row * p.nb;
    // A prompt far in a text: when 512 words of 32 blocks have a score of at least L, the 512th score is at least L too. Words that stay below it are left out from here on; the rest is shared out again, in rising order.
    if (!LIST) { const uint nw = p.nb / 32, pw = (nw + 255) / 256, w0 = min(me * pw, nw), w1 = min(w0 + pw, nw); device uint* o = R + row * nw; if (seen > 32 * QS_TOP) { device const float* z = S + (ulong)256 * p.nb + row * nw; const uint sure = seen / 32;      // only whole words count for L
        uint h[16], m = 0; for (uint d = 0; d < 16; d++) h[d] = 0; for (uint w = w0; w < w1; w++) if (w < sure) m = max(m, as_type<uint>(z[w]) + 1); m = simd_max(m); if (l == 0) tc[sg] = m; threadgroup_barrier(mem_flags::mem_threadgroup); for (uint k = 0; k < 8; k++) m = max(m, tc[k]); threadgroup_barrier(mem_flags::mem_threadgroup); m >>= 20;
        for (uint w = w0; w < w1; w++) if (w < sure) { const uint x = m - ((as_type<uint>(z[w]) + 1) >> 20); if (x < 15) h[x]++; } for (uint d = 0; d < 16; d++) { const uint x = simd_sum(h[d]); if (l == d) tc[sg * 16 + d] = x; } threadgroup_barrier(mem_flags::mem_threadgroup); uint d = 0, got = 0; for (; d < 15; d++) { for (uint k = 0; k < 8; k++) got += tc[k * 16 + d]; if (got >= QS_TOP) break; } threadgroup_barrier(mem_flags::mem_threadgroup);
        if (d < 15) { const uint L = (m - d) << 20; uint n = 0, all; for (uint w = w0; w < w1; w++) n += as_type<uint>(z[w]) + 1 >= L; uint at = qs_before(n, tc, sg, all); if (all <= QS_LIVE) { for (uint w = w0; w < w1; w++) { o[w] = 0; if (as_type<uint>(z[w]) + 1 >= L) live[at++] = w; } threadgroup_barrier(mem_flags::mem_threadgroup | mem_flags::mem_device);      // device: other threads write the same words of o below
            // as below, over the words in `live`
            const uint per = (all + 255) / 256, a = min(me * per, all), b = min(a + per, all); uint h[16], c[48], n = 0, T = 0, need = QS_TOP, top = 0; for (uint d = 0; d < 16; d++) h[d] = 0;
            #define EACH(X) for (uint i = a; i < b; i++) { const uint w = live[i]; for (uint j = 0; j < 32; j++) { const uint u = qs_rank(s[w * 32 + j], w * 32 + j < seen); X } }
            auto sum = [&] { for (uint d = 0; d < 16; d++) { const uint x = simd_sum(h[d]); if (l == d) tc[sg * 16 + d] = x; } threadgroup_barrier(mem_flags::mem_threadgroup); if (me < 16) { uint x = 0; for (uint k = 0; k < 8; k++) x += tc[k * 16 + me]; tot[me] = x; } threadgroup_barrier(mem_flags::mem_threadgroup); };
            EACH(top = max(top, u);) top = simd_max(top); if (l == 0) tc[sg] = top; threadgroup_barrier(mem_flags::mem_threadgroup); for (uint k = 0; k < 8; k++) top = max(top, tc[k]); threadgroup_barrier(mem_flags::mem_threadgroup); top >>= 20;
            EACH(const uint z = top - (u >> 20); if (z < 15) h[z]++;) sum(); uint d = 0; while (d < 15 && tot[d] < need) { need -= tot[d]; d++; }
            if (d < 15) { T = (top - d) << 20; EACH(if (u >> 20 == top - d) { if (n < 48) c[n] = u; n++; }) uint most = simd_max(n); if (l == 0) tc[sg] = most; threadgroup_barrier(mem_flags::mem_threadgroup); for (uint k = 0; k < 8; k++) most = max(most, tc[k]); threadgroup_barrier(mem_flags::mem_threadgroup);
                if (most <= 48) { for (int sh = 16; sh >= 0; sh -= 4) { for (uint d = 0; d < 16; d++) h[d] = 0; for (uint i = 0; i < n; i++) if (((c[i] ^ T) >> sh) < 16) h[(c[i] >> sh) & 15]++; sum(); uint d = 15; while (d > 0 && tot[d] < need) { need -= tot[d]; d--; } T |= d << sh; }
                    uint eq = 0, r; for (uint i = 0; i < n; i++) eq += c[i] == T; r = qs_before(eq, tc, sg, all); for (uint i = a; i < b; i++) { const uint w = live[i]; uint v = 0; for (uint j = 0; j < 32; j++) { const uint u = qs_rank(s[w * 32 + j], w * 32 + j < seen); v |= uint(u > T || (u == T && r < need)) << j; r += u == T; } o[w] = v; } return; } } }
            #undef EACH
        } } }
    const uint per = LIST ? (p.nb + 511) / 512 * 2 : ((p.nb + 255) / 256 + 31) / 32 * 32, lo = min(me * per, p.nb), hi = min(lo + per, p.nb); uint T = 0, need = 0, all, rank = 0; const bool cut = seen > QS_TOP;
    if (cut) { uint h[16], c[48], n = 0, m = 0; bool few = false;
        // adds h over all threads: into tot
        auto sum = [&] { for (uint d = 0; d < 16; d++) { const uint x = simd_sum(h[d]); if (l == d) tc[sg * 16 + d] = x; } threadgroup_barrier(mem_flags::mem_threadgroup); if (me < 16) { uint x = 0; for (uint k = 0; k < 8; k++) x += tc[k * 16 + me]; tot[me] = x; } threadgroup_barrier(mem_flags::mem_threadgroup); };
        auto most = [&](uint x) { x = simd_max(x); if (l == 0) tc[sg] = x; threadgroup_barrier(mem_flags::mem_threadgroup); for (uint k = 0; k < 8; k++) x = max(x, tc[k]); threadgroup_barrier(mem_flags::mem_threadgroup); return x; };
        // The quick way: the 512th score almost always lies within 15 steps (of 2^20 in the bits, an eighth of a doubling) below the highest one, and few scores share its step.
        for (uint b = lo; b < hi; b++) m = max(m, qs_rank(s[b], b < seen)); m = most(m) >> 20; for (uint d = 0; d < 16; d++) h[d] = 0; for (uint b = lo; b < hi; b++) { const uint z = m - (qs_rank(s[b], b < seen) >> 20); if (z < 15) h[z]++; } sum();
        uint d = 0; need = QS_TOP; while (d < 15 && tot[d] < need) { need -= tot[d]; d++; }
        if (d < 15) { T = (m - d) << 20; for (uint b = lo; b < hi; b++) { const uint u = qs_rank(s[b], b < seen); if (u >> 20 == m - d) { if (n < 48) c[n] = u; n++; } } few = most(n) <= 48; }
        if (few) for (int sh = 16; sh >= 0; sh -= 4) { for (uint d = 0; d < 16; d++) h[d] = 0; for (uint i = 0; i < n; i++) if (((c[i] ^ T) >> sh) < 16) h[(c[i] >> sh) & 15]++; sum(); uint d = 15; while (d > 0 && tot[d] < need) { need -= tot[d]; d--; } T |= d << sh; }
        else { need = QS_TOP; T = 0; for (int sh = 28; sh >= 0; sh -= 4) { for (uint d = 0; d < 16; d++) h[d] = 0; for (uint b = lo; b < hi; b++) { const uint u = qs_rank(s[b], b < seen); if (((u ^ T) >> sh) < 16) h[(u >> sh) & 15]++; } sum(); uint d = 15; while (d > 0 && tot[d] < need) { need -= tot[d]; d--; } T |= d << sh; } }
        uint eq = 0; if (few) for (uint i = 0; i < n; i++) eq += c[i] == T; else for (uint b = lo; b < hi; b++) eq += qs_rank(s[b], b < seen) == T; rank = qs_before(eq, tc, sg, all); }
    // without a cut T = 0: every complete block has a rank above 0
    if (LIST) { uint k = 0, r = rank; for (uint b = lo; b < hi; b++) { const uint u = qs_rank(s[b], b < seen); k += u > T || (cut && u == T && r < need); r += u == T; } uint at = qs_before(k, tc, sg, all); r = rank;
        for (uint b = lo; b < hi; b++) { const uint u = qs_rank(s[b], b < seen); if (u > T || (cut && u == T && r < need)) L[row * QS_L + at++] = b; r += u == T; } if (me == 0) L[row * QS_L + min(seen, QS_TOP)] = seen; }
    else { uint r = rank; for (uint b = lo; b < hi; b += 32) { uint v = 0; for (uint j = 0; j < 32; j++) { const uint u = qs_rank(s[b + j], b + j < seen); v |= uint(u > T || (cut && u == T && r < need)) << j; r += u == T; } R[row * (p.nb / 32) + b / 32] = v; } }
}
template [[host_name("qs_pick_list")]] kernel void qs_pick<true>(device const float*, device uint*, device uint*, constant QsP&, uint, uint, uint, threadgroup uint*, threadgroup uint*, threadgroup ushort*);
template [[host_name("qs_pick_bits")]] kernel void qs_pick<false>(device const float*, device uint*, device uint*, constant QsP&, uint, uint, uint, threadgroup uint*, threadgroup uint*, threadgroup ushort*);

// (a) One to eight rows. As sdpa1_256, but over the row's own list. sdpa2_256 follows, unchanged.
kernel void qs_one(device const float* Q [[buffer(0)]], device const half* K [[buffer(1)]], device const half* V [[buffer(2)]], device float* O [[buffer(3)]], device float2* M [[buffer(4)]], constant AttP& p [[buffer(5)]], device const uint* L [[buffer(6)]], device const half* C [[buffer(7)]],
                   uint3 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint b = id.x, q0 = id.y * 2, row = id.z, kh = q0 / (HEADS / p.nkv), len = p.pos + row + 1, keys = 4 * min(len / 4, QS_TOP) + (len & 3); L += row * QS_L;
    float4 q[2][2], o[2][2]; float m[2], s[2]; for (int g = 0; g < 2; g++) { m[g] = -INFINITY; s[g] = 0; for (int j = 0; j < 2; j++) { q[g][j] = *(device const float4*)(Q + row * ROW + (q0 + g) * 256 + l * 8 + j * 4); o[g][j] = 0; } }
    const uint stride = kv_stride(p.ring); for (uint i = b; i < keys; i += p.blocks) { const uint t = L[i / 4] * 4 + (i & 3); float4 kv[2], vv[2];
        if (t < WHOLE) { const ulong at = ((ulong)kh * stride + t) * 256 + l * 8; for (int j = 0; j < 2; j++) { kv[j] = float4(*(device const half4*)(K + at + j * 4)); vv[j] = float4(*(device const half4*)(V + at + j * 4)); } }
        else { const ulong at = kv_small(p.ring, kh, t); const uint g = l * 8 / GRP; const half2 ks = kv_side(C[kv_top(p.ring, kh, t) + g]), vs = kv_side(C[kv_top(p.ring, p.nkv + kh, t) + g]); for (int j = 0; j < 2; j++) { kv[j] = float4(kv_four((device const char*)K + at, l * 8 + j * 4, ks)); vv[j] = float4(kv_four((device const char*)V + at, l * 8 + j * 4, vs)); } }
        for (int g = 0; g < 2; g++) { const float d = simd_sum(dot(q[g][0], kv[0]) + dot(q[g][1], kv[1])), nm = max(m[g], d), f = exp(m[g] - nm), e = exp(d - nm); m[g] = nm; s[g] = s[g] * f + e; for (int j = 0; j < 2; j++) o[g][j] = o[g][j] * f + vv[j] * e; } }
    for (int g = 0; g < 2; g++) { const uint at = (row * HEADS + q0 + g) * p.blocks + b; if (l == 0) M[at] = float2(m[g], s[g]); for (int j = 0; j < 2; j++) *(device float4*)(O + at * 256 + l * 8 + j * 4) = o[g][j]; }
}

// (b) A prompt: eight rows share one list of chunks (8 keys at a multiple of 8) that any of them needs, in rising order, each with a bit per row and key.
struct QsE { uint c, pad; uint2 bits; };
kernel void qs_union(device const uint* R [[buffer(0)]], device QsE* E [[buffer(1)]], device uint* cnt [[buffer(2)]], constant QsP& p [[buffer(3)]], uint g [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]], threadgroup uint* tc [[threadgroup(0)]]) {
    const uint nw = p.nb / 32, me = sg * 32 + l, per = (nw + 255) / 256, lo = min(me * per, nw), hi = min(lo + per, nw), rows = min(8u, p.n - g * 8), first = p.pos + g * 8 + 1, w0 = first / 128, w1 = (first + 7) / 128; R += g * 8 * nw; uint k = 0, all;
    // the blocks of word w that any row needs, also the unfinished one of the row itself (len & 3 keys of block len / 4)
    auto any_ = [&](uint w) { uint v = 0; for (uint r = 0; r < rows; r++) v |= R[r * nw + w]; if (w >= w0 && w <= w1) for (uint r = 0; r < rows; r++) { const uint len = first + r; if (len / 128 == w && (len & 3)) v |= 1u << (len / 4 & 31); } return (v | v >> 1) & 0x55555555u; };
    for (uint w = lo; w < hi; w++) k += popcount(any_(w)); uint at = qs_before(k, tc, sg, all); if (me == 0) cnt[g] = all; device QsE* e = E + g * qs_room(p.nb) + at;
    for (uint w = lo; w < hi; w++) for (uint v = any_(w); v; v &= v - 1) { const uint c = ctz(v); uint2 b = 0; for (uint r = 0; r < rows; r++) { const uint two = R[r * nw + w] >> c & 3, len = first + r; uint x = (two & 1) * 15 + (two >> 1) * 240; if ((len & 3) && len / 4 / 2 == w * 16 + c / 2) x |= ((1u << (len & 3)) - 1) << (len / 4 % 2 * 4); b[r >> 2] |= x << (8 * (r & 3)); } *e++ = {w * 16 + c / 2, 0, b}; }
}
// Eight rows x four heads over the shared list, 16 chunks at a time: first the largest score of every row and head, then weights and values.
// A chunk that a row did not choose adds exact zeros to it. Largest score and sum of weights (whole numbers, no rounding) do not depend on any order; the values are added in rising order of chunks. So a row's bits do not depend on its neighbours.
// tz: 256 numbers per SIMD group, for unpacking rows of 8 bits. K, V: start of the head; C: start of its largest numbers, as if they began at row 0.
// PACK (every row of the batch at or past WHOLE): a chunk is any two blocks of 4 keys, in rising order, so nothing is read that no row chose.
struct QsD { uint b[2], bits[2]; };      // two blocks; for each a bit per row and key
inline uint qs_bits(device const QsE* e, uint row, bool pack) { if (!pack) return e->bits[row >> 2] >> (8 * (row & 3)); device const QsD* d = (device const QsD*)e; return (d->bits[0] >> (4 * row) & 15) | (d->bits[1] >> (4 * row) & 15) << 4; }
kernel void qs_union_pack(device const uint* R [[buffer(0)]], device QsD* E [[buffer(1)]], device uint* cnt [[buffer(2)]], constant QsP& p [[buffer(3)]], uint g [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]], threadgroup uint* tc [[threadgroup(0)]]) {
    const uint nw = p.nb / 32, me = sg * 32 + l, per = (nw + 255) / 256, lo = min(me * per, nw), hi = min(lo + per, nw), rows = min(8u, p.n - g * 8), first = p.pos + g * 8 + 1, w0 = first / 128, w1 = (first + 7) / 128; R += g * 8 * nw; uint k = 0, all;
    auto any_ = [&](uint w) { uint v = 0; for (uint r = 0; r < rows; r++) v |= R[r * nw + w]; if (w >= w0 && w <= w1) for (uint r = 0; r < rows; r++) { const uint len = first + r; if (len / 128 == w && (len & 3)) v |= 1u << (len / 4 & 31); } return v; };
    for (uint w = lo; w < hi; w++) k += popcount(any_(w)); uint at = qs_before(k, tc, sg, all); if (me == 0) cnt[g] = (all + 1) / 2; device QsD* e = E + g * qs_room(p.nb);
    for (uint w = lo; w < hi; w++) for (uint v = any_(w); v; v &= v - 1, at++) { const uint c = ctz(v), b = w * 32 + c; uint x = 0; for (uint r = 0; r < rows; r++) { const uint len = first + r; x |= (R[r * nw + w] >> c & 1 ? 15u : len / 4 == b ? (1u << (len & 3)) - 1 : 0u) << (4 * r); } e[at / 2].b[at & 1] = b; e[at / 2].bits[at & 1] = x; if (at + 1 == all && !(at & 1)) { e[at / 2].b[1] = b; e[at / 2].bits[1] = 0; } }
}
// One number of row `r` (4 bits or 16) of a chunk
inline half4 qs_four(device const half* K, device const half* C, uint r, uint x) { return r < WHOLE ? *(device const half4*)(K + (ulong)r * 256 + x) : kv_four((device const char*)K + (ulong)WHOLE * 512 + (ulong)(r - WHOLE) * ROWB, x, kv_side(C[(ulong)r * SIDE + x / GRP])); }
template<bool PACK>
inline void qs_scores(device const float* Q, device const half* K, device const half* C, device const QsE* e, uint U, uint w, uint sg, uint l, threadgroup float* ts, threadgroup half* tz) {      // ts[head * 8 + row][128 keys]; each SIMD group two chunks
    const uint s0 = w + sg * 2; if (s0 >= U) return; const uint c[2] = {e[s0].c, e[min(s0 + 1, U - 1)].c}; simdgroup_float8x8 mc[8]; ZERO(mc);
    const bool small[2] = {PACK || c[0] >= WHOLE / 8, PACK || c[1] >= WHOLE / 8}; tz += sg * 256; uint own[2]; if (PACK) for (uint j = 0; j < 2; j++) own[j] = ((device const QsD*)e)[min(s0 + j, U - 1)].b[l >> 4] * 4 + (l >> 2 & 3);      // the row that this thread unpacks
    for (uint x = 0; x < 256; x += 8) {
        if (!(x & 8) && (small[0] || small[1])) { simdgroup_barrier(mem_flags::mem_threadgroup); for (uint j = 0; j < 2; j++) if (PACK) *(threadgroup half4*)(tz + j * 128 + l * 4) = qs_four(K, C, own[j], x + (l & 3) * 4); else if (small[j]) { const ulong r = (ulong)c[j] * 8 + (l >> 2); *(threadgroup half4*)(tz + j * 128 + l * 4) = kv_four((device const char*)K + (ulong)WHOLE * 512 + (r - WHOLE) * ROWB, x + (l & 3) * 4, kv_side(C[r * SIDE + x / GRP])); } simdgroup_barrier(mem_flags::mem_threadgroup); }
        simdgroup_float8x8 a[4]; simdgroup_half8x8 b[2]; for (uint h = 0; h < 4; h++) simdgroup_load(a[h], Q + h * 256 + x, ROW); for (uint j = 0; j < 2; j++) if (small[j]) simdgroup_load(b[j], tz + j * 128 + (x & 8), 16, ulong2(0, 0), true); else simdgroup_load(b[j], K + (ulong)c[j] * 2048 + x, 256, ulong2(0, 0), true);
        for (uint h = 0; h < 4; h++) for (uint j = 0; j < 2; j++) simdgroup_multiply_accumulate(mc[h * 2 + j], a[h], b[j], mc[h * 2 + j]); }
    for (uint h = 0; h < 4; h++) for (uint j = 0; j < 2; j++) simdgroup_store(mc[h * 2 + j], ts + h * 1024 + (sg * 2 + j) * 8, 128);
}
template<bool PACK>
kernel void qs_attend(device const float* Q [[buffer(0)]], device const half* K [[buffer(1)]], device const half* V [[buffer(2)]], device const QsE* E [[buffer(3)]], device const uint* cnt [[buffer(4)]], device float* sum [[buffer(5)]], device float* y [[buffer(6)]], constant QsP& p [[buffer(7)]], device float* D [[buffer(8)]], device const half* C [[buffer(9)]],
                      uint2 id [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]], threadgroup float* ts [[threadgroup(0)]], threadgroup half* tp [[threadgroup(1)]], threadgroup uint2* tu [[threadgroup(2)]], threadgroup half* tz [[threadgroup(3)]]) {
    const uint h0 = id.x * 4, g = id.y, t = sg * 32 + l, rh = t >> 3, row = rh & 7, part = (t & 7) * 2, U = cnt[g]; const uint kh = h0 / (HEADS / p.nkv), less = p.ring > WHOLE ? p.ring - WHOLE : 0; const ulong kb = (ulong)kh * kv_stride(p.ring) * 256; K += kb; V += kb; device const half* CK = C + ((long)kh * less - (long)(less ? WHOLE : 0)) * SIDE; device const half* CV = CK + (ulong)p.nkv * less * SIDE; Q += g * 8 * ROW + h0 * 256; y += g * 8 * ROW + h0 * 256; device const QsE* e = E + g * qs_room(p.nb);
    // The scores are needed twice. Those of the first p.kept chunks are kept in between, in memory that the choice of blocks no longer needs.
    D += (ulong)(g * 4 + id.x) * p.kept * 256 + t * 16; float m = -INFINITY; for (uint w = 0; w < U; w += 16) { qs_scores<PACK>(Q, K, CK, e, U, w, sg, l, ts, tz); threadgroup_barrier(mem_flags::mem_threadgroup); if (w < p.kept) for (uint j = 0; j < 16; j += 4) *(device float4*)(D + w * 256 + j) = *(threadgroup const float4*)(ts + t * 16 + j);
        for (uint j = 0; j < 2; j++) if (w + part + j < U) { const uint b = qs_bits(e + w + part + j, row, PACK); for (uint k = 0; k < 8; k++) if (b >> k & 1) m = max(m, ts[rh * 128 + (part + j) * 8 + k]); } threadgroup_barrier(mem_flags::mem_threadgroup); }
    tu[t] = uint2(as_type<uint>(m), 0); threadgroup_barrier(mem_flags::mem_threadgroup); for (uint k = 0; k < 8; k++) m = max(m, as_type<float>(tu[rh * 8 + k].x)); threadgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 mo[16]; for (uint z = 0; z < 16; z++) mo[z] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f); uint2 n = 0;
    for (uint w = 0; w < U; w += 16) { if (w < p.kept) for (uint j = 0; j < 16; j += 4) *(threadgroup float4*)(ts + t * 16 + j) = *(device const float4*)(D + w * 256 + j); else qs_scores<PACK>(Q, K, CK, e, U, w, sg, l, ts, tz); threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint j = 0; j < 2; j++) { const uint b = w + part + j < U ? qs_bits(e + w + part + j, row, PACK) & 255 : 0; for (uint k = 0; k < 8; k++) { const uint at = rh * 128 + (part + j) * 8 + k; const half v = b >> k & 1 ? half(exp(ts[at] - m)) : 0.0h; tp[at] = v; const uint i = uint(float(v) * 16777216.0f); n += uint2(i >> 12, i & 4095); } }      // a half is a whole number of 2^-24
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint j = 0; j < 16 && w + j < U; j++) { simdgroup_half8x8 v[4], a[4]; const uint c = e[w + j].c;
            if (PACK) { threadgroup half* z = tz + sg * 256; simdgroup_barrier(mem_flags::mem_threadgroup); for (uint i = 0; i < 2; i++) { const uint o = l * 2 + i, k = o >> 3; *(threadgroup half4*)(z + o * 4) = qs_four(V, CV, ((device const QsD*)e)[w + j].b[k >> 2] * 4 + (k & 3), sg * 32 + (o & 7) * 4); } simdgroup_barrier(mem_flags::mem_threadgroup); for (uint i = 0; i < 4; i++) simdgroup_load(v[i], z + i * 8, 32); }
            else if (c < WHOLE / 8) { device const half* vc = V + (ulong)c * 2048 + sg * 32; for (uint i = 0; i < 4; i++) simdgroup_load(v[i], vc + i * 8, 256); }
            else { threadgroup half* z = tz + sg * 256; simdgroup_barrier(mem_flags::mem_threadgroup); for (uint i = 0; i < 2; i++) { const uint o = l * 2 + i; const ulong r = (ulong)c * 8 + (o >> 3); *(threadgroup half4*)(z + o * 4) = kv_four((device const char*)V + (ulong)WHOLE * 512 + (r - WHOLE) * ROWB, sg * 32 + (o & 7) * 4, kv_side(CV[r * SIDE + sg * 32 / GRP])); } simdgroup_barrier(mem_flags::mem_threadgroup); for (uint i = 0; i < 4; i++) simdgroup_load(v[i], z + i * 8, 32); }
            for (uint h = 0; h < 4; h++) simdgroup_load(a[h], tp + h * 1024 + j * 8, 128);
            for (uint h = 0; h < 4; h++) for (uint i = 0; i < 4; i++) simdgroup_multiply_accumulate(mo[h * 4 + i], a[h], v[i], mo[h * 4 + i]); }
        threadgroup_barrier(mem_flags::mem_threadgroup); }
    for (uint h = 0; h < 4; h++) for (uint i = 0; i < 4; i++) simdgroup_store(mo[h * 4 + i], y + h * 256 + sg * 32 + i * 8, ROW);      // always eight rows: the buffer has room for them
    tu[t] = n; threadgroup_barrier(mem_flags::mem_threadgroup); if (t < 32) { uint2 a = 0; for (uint k = 0; k < 8; k++) a += tu[t * 8 + k]; sum[(g * 8 + (t & 7)) * HEADS + h0 + (t >> 3)] = float(a.x) * 0x1p-12f + float(a.y) * 0x1p-24f; }
}
#define G(N, P) template [[host_name(N)]] kernel void qs_attend<P>(device const float*, device const half*, device const half*, device const QsE*, device const uint*, device float*, device float*, constant QsP&, device float*, device const half*, uint2, uint, uint, threadgroup float*, threadgroup half*, threadgroup uint2*, threadgroup half*);
G("qs_attend", false) G("qs_attend_pack", true)
#undef G
// As gate_out, with the division by the sum of the weights.
kernel void qs_gate(device float* y [[buffer(0)]], device const float* q [[buffer(1)]], device const float* sum [[buffer(2)]], uint2 id [[thread_position_in_grid]]) { const uint i = id.x, h = i >> 8; y[id.y * ROW + i] = y[id.y * ROW + i] / sum[id.y * HEADS + h] * (1.0f / (1.0f + exp(-q[id.y * ROW + h * 512 + 256 + (i & 255)]))); }

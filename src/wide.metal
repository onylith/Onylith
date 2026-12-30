// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Except the parts of others that THIRD_PARTY.md names: those stay under their own licence.
// Matrix products for prompts: one weight decode serves 128 (or 64) tokens, where `mm` in kernels.metal decodes once per 32.
// The multiplication itself is Apple's matmul2d from the Metal shading library (macOS 26, Metal 4); the weight format is ours.
// Kernel wide_mm is adapted from TUFF's tensorops.metal (Apache-2.0, Copyright 2026 Rex Hall; licences/Apache-2.0-TUFF.txt): the same steps in the same order, in the shape 128 tokens x 16 rows x 256 inputs.
// Changed: weight format, no bias, float output, inputs padded beforehand. Sums are added in the same order as in `mm`; the engine
// compares the bits of both when it starts and goes back to `mm` if they differ or if this file does not compile.
#include <metal_stdlib>
#include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>
using namespace metal; using namespace mpp::tensor_ops;
struct MmP { uint rows, cols, n, xs, ys, pad[3]; };

// inputs to 16 bits, rows after the last one zero
kernel void halve(device const float* x [[buffer(0)]], device half* h [[buffer(1)]], constant MmP& p [[buffer(2)]], uint2 id [[thread_position_in_grid]]) {
    *(device half4*)(h + id.y * p.cols + id.x * 4) = id.y < p.n ? half4(*(device const float4*)(x + id.y * p.xs + id.x * 4)) : half4(0);
}

template<int B, int V, int R, int K>
kernel void wide_mm(device const uchar* W [[buffer(0)]], device const half* S [[buffer(1)]], device half* x [[buffer(2)]], device float* y [[buffer(3)]], constant MmP& p [[buffer(4)]],
                    uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], threadgroup half* sa [[threadgroup(0)]]) {
    constexpr auto d = matmul2d_descriptor(V, R, K, false, true, false, matmul2d_descriptor::mode::multiply_accumulate); matmul2d<d, execution_simdgroups<4>> op;
    using In = tensor<device half, dextents<int32_t, 2>, tensor_inline>; using We = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>; const array<int32_t, 2> step({1, int32_t(p.cols)});
    We w(sa, dextents<int32_t, 2>(K, R), array<int32_t, 2>({1, K})); In first(x + id.y * V * p.cols, dextents<int32_t, 2>(K, V), step);
    auto sum = op.template get_destination_cooperative_tensor<In, We, float>(); for (int e = 0; e < sum.get_capacity(); ++e) sum[e] = 0.0f;
    for (uint k = 0; k < p.cols; k += K) {
        for (uint i = t; i < uint(R * K / 8); i += 128) {
            const uint r = i / (K / 8), c = i % (K / 8) * 8, row = id.x * R + r; const half s = S[row * (p.cols / 32) + (k + c) / 32]; threadgroup half4* o = (threadgroup half4*)(sa + r * K + c);
            if (B == 4) { const ushort2 q = *(device const ushort2*)(W + (row * p.cols + k + c) / 2); for (uint j = 0; j < 2; j++) o[j] = (half4((ushort4(q[j]) >> ushort4(0, 4, 8, 12)) & 15) - 8.0h) * s; }
            else for (uint j = 0; j < 2; j++) o[j] = half4(*(device const char4*)(W + row * p.cols + k + c + j * 4)) * s;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup); In a(x + id.y * V * p.cols + k, dextents<int32_t, 2>(K, V), step); op.run(a, w, sum); threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    for (int e = 0; e < sum.get_capacity(); ++e) { if (!sum.is_valid_element(e)) continue; const auto q = sum.get_multidimensional_index(e); const uint v = id.y * V + uint(q[1]); if (v < p.n) y[v * p.ys + id.x * R + uint(q[0])] = sum[e]; }
}
#define G(B, V, R, K) template [[host_name("wide" #V "_b" #B)]] kernel void wide_mm<B, V, R, K>(device const uchar*, device const half*, device half*, device float*, constant MmP&, uint2, uint, threadgroup half*);
G(4, 128, 16, 256) G(4, 64, 32, 64) G(8, 128, 16, 256) G(8, 64, 32, 64)

#ifdef ARCH_HYPER
// ---------------------------------------------------------------- Qwen4 only (measured on no other model). Own code; the sums are added in the order of the kernels they stand in for, and the engine compares the bits when it starts.
template [[host_name("wide128_b4_32")]] kernel void wide_mm<4, 128, 32, 128>(device const uchar*, device const half*, device half*, device float*, constant MmP&, uint2, uint, threadgroup half*);
constant uint D = ARCH_DIM, EW = ARCH_WIDE, XU = EW * D / 2, XD = 2 * XU, XS = 3 * XU, XT = EW * (D / 32) * 2, HC = 4, HD4 = HC * D;      // as in kernels.metal
inline float sigm(float x) { return 1.0f / (1.0f + exp(-x)); }
using In = tensor<device half, dextents<int32_t, 2>, tensor_inline>; using We = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;
#define OP(V, R, K) constexpr auto desc = matmul2d_descriptor(V, R, K, false, true, false, matmul2d_descriptor::mode::multiply_accumulate); matmul2d<desc, execution_simdgroups<4>> op
#define EACH(x) for (int e = 0; e < x.get_capacity(); ++e)

// Experts. A tile = one expert and up to V of the (token, rank) pairs that chose it, sorted by expert: its weights are unpacked once for all of them. That sharing is the idea of Strata's ragged tiles (MIT, PR 10794); cutting an expert into tiles of 8 to 128 pairs by measured cost is ours.
// The inputs lie in pair order. A tile that is not full also multiplies the rows after its own, and leaves the results out.
struct Tile { ulong addr; uint start, count; };
kernel void pair_rows(device const float* x [[buffer(0)]], device const uint* pair [[buffer(1)]], device half* h [[buffer(2)]], uint2 id [[thread_position_in_grid]]) { *(device half4*)(h + id.y * D + id.x * 4) = half4(*(device const float4*)(x + (pair[id.y] / ARCH_TOP) * D + id.x * 4)); }
template<int R, int K> inline void unpack4(device const uchar* W, device const half* S, uint cols, uint r0, uint k, uint t, threadgroup half* sa) {
    for (uint i = t; i < uint(R * K / 8); i += 128) { const uint r = i / (K / 8), c = i % (K / 8) * 8, row = r0 + r; const half s = S[row * (cols / 32) + (k + c) / 32]; threadgroup half4* o = (threadgroup half4*)(sa + r * K + c);
        const ushort2 q = *(device const ushort2*)(W + (row * cols + k + c) / 2); for (uint j = 0; j < 2; j++) o[j] = (half4((ushort4(q[j]) >> ushort4(0, 4, 8, 12)) & 15) - 8.0h) * s; }
}
template<int V, int R, int K> kernel void pairs_up(device const Tile* tl [[buffer(0)]], device half* x [[buffer(1)]], device half* act [[buffer(2)]], uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], threadgroup half* sa [[threadgroup(0)]]) {
    OP(V, R, K); const array<int32_t, 2> step({1, int32_t(D)}), one({1, K}); const Tile g = tl[id.y]; device const uchar* E = (device const uchar*)g.addr; const uint r0 = id.x * R; threadgroup half* sb = sa + R * K; We wg(sa, dextents<int32_t, 2>(K, R), one), wu(sb, dextents<int32_t, 2>(K, R), one);
    auto a = op.template get_destination_cooperative_tensor<In, We, float>(), b = op.template get_destination_cooperative_tensor<In, We, float>(); EACH(a) a[e] = b[e] = 0.0f;
    for (uint k = 0; k < D; k += K) { unpack4<R, K>(E, (device const half*)(E + XS), D, r0, k, t, sa); unpack4<R, K>(E + XU, (device const half*)(E + XS + XT), D, r0, k, t, sb);
        threadgroup_barrier(mem_flags::mem_threadgroup); In in(x + g.start * D + k, dextents<int32_t, 2>(K, V), step); op.run(in, wg, a); op.run(in, wu, b); threadgroup_barrier(mem_flags::mem_threadgroup); }
    EACH(a) { if (!a.is_valid_element(e)) continue; const auto q = a.get_multidimensional_index(e); const uint v = uint(q[1]); if (v < g.count) act[(g.start + v) * EW + r0 + uint(q[0])] = half(a[e] / (1.0f + exp(-a[e])) * b[e]); }
}
template<int V, int R, int K> kernel void pairs_down(device const Tile* tl [[buffer(0)]], device half* x [[buffer(1)]], device float* y [[buffer(2)]], uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], threadgroup half* sa [[threadgroup(0)]]) {
    OP(V, R, K); const array<int32_t, 2> step({1, int32_t(EW)}); const Tile g = tl[id.y]; device const uchar* E = (device const uchar*)g.addr; const uint r0 = id.x * R; We w(sa, dextents<int32_t, 2>(K, R), array<int32_t, 2>({1, K}));
    auto a = op.template get_destination_cooperative_tensor<In, We, float>(); EACH(a) a[e] = 0.0f;
    for (uint k = 0; k < EW; k += K) { unpack4<R, K>(E + XD, (device const half*)(E + XS + 2 * XT), EW, r0, k, t, sa); threadgroup_barrier(mem_flags::mem_threadgroup); In in(x + g.start * EW + k, dextents<int32_t, 2>(K, V), step); op.run(in, w, a); threadgroup_barrier(mem_flags::mem_threadgroup); }
    EACH(a) { if (!a.is_valid_element(e)) continue; const auto q = a.get_multidimensional_index(e); const uint v = uint(q[1]); if (v < g.count) y[(g.start + v) * D + r0 + uint(q[0])] = a[e]; }
}
#define GU(V, R, K) template [[host_name("pairs_up" #V)]] kernel void pairs_up<V, R, K>(device const Tile*, device half*, device half*, uint2, uint, threadgroup half*);
#define GD(V, R, K) template [[host_name("pairs_down" #V)]] kernel void pairs_down<V, R, K>(device const Tile*, device half*, device float*, uint2, uint, threadgroup half*);
GU(8, 64, 32) GU(16, 64, 32) GU(32, 32, 32) GU(64, 64, 64) GU(128, 32, 128) GD(8, 64, 64) GD(16, 64, 64) GD(32, 64, 64) GD(64, 64, 64) GD(128, 32, 128)

// The mixture of the four streams (hc_norm, down, hc_act, up, hc_mix) in three steps: the numbers in between stay 16-bit or never leave the GPU's own memory. Doing the last step inside the product is also what Strata's qmm_hc_up does (MIT, PR 10794).
template<int R, int K, typename F> inline void unpack8(device const uchar* W, device const half* S, uint cols, uint k, uint t, threadgroup half* sa, F rowOf) {
    for (uint i = t; i < uint(R * K / 8); i += 128) { const uint r = i / (K / 8), c = i % (K / 8) * 8, row = rowOf(r); const half s = S[row * (cols / 32) + (k + c) / 32]; threadgroup half4* o = (threadgroup half4*)(sa + r * K + c); for (uint j = 0; j < 2; j++) o[j] = half4(*(device const char4*)(W + row * cols + k + c + j * 4)) * s; }
}
kernel void mix_down(device const uchar* W [[buffer(0)]], device const half* S [[buffer(1)]], device half* x [[buffer(2)]], device half* y [[buffer(3)]], constant uint& n [[buffer(4)]], uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], threadgroup half* sa [[threadgroup(0)]]) {
    constexpr int V = 64, R = 16, K = 256; OP(V, R, K); const array<int32_t, 2> step({1, int32_t(HD4)}); const uint r0 = id.x * R; We w(sa, dextents<int32_t, 2>(K, R), array<int32_t, 2>({1, K})); auto a = op.get_destination_cooperative_tensor<In, We, float>(); EACH(a) a[e] = 0.0f;
    for (uint k = 0; k < HD4; k += K) { unpack8<R, K>(W, S, HD4, k, t, sa, [&](uint r) { return r0 + r; }); threadgroup_barrier(mem_flags::mem_threadgroup); In in(x + id.y * V * HD4 + k, dextents<int32_t, 2>(K, V), step); op.run(in, w, a); threadgroup_barrier(mem_flags::mem_threadgroup); }
    EACH(a) { if (!a.is_valid_element(e)) continue; const auto q = a.get_multidimensional_index(e); const uint v = id.y * V + uint(q[1]); if (v < n) { const float z = a[e] / HC; y[v * 256 + r0 + uint(q[0])] = half(z * sigm(z)); } }
}
// 8 numbers of each of the four streams per group, so that their sum can be made here
kernel void mix_up(device const uchar* W [[buffer(0)]], device const half* S [[buffer(1)]], device half* x [[buffer(2)]], device const float* z [[buffer(3)]], device float* y [[buffer(4)]], constant uint& n [[buffer(5)]], uint2 id [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], threadgroup half* sa [[threadgroup(0)]], threadgroup float* so [[threadgroup(1)]]) {
    constexpr int V = 128, R = 32, K = 128; OP(V, R, K); const array<int32_t, 2> step({1, 256}); const uint d0 = id.x * (R / HC); We w(sa, dextents<int32_t, 2>(K, R), array<int32_t, 2>({1, K})); auto a = op.get_destination_cooperative_tensor<In, We, float>(); EACH(a) a[e] = 0.0f;
    for (uint k = 0; k < 256; k += K) { unpack8<R, K>(W, S, 256, k, t, sa, [&](uint r) { return r / (R / HC) * D + d0 + r % (R / HC); }); threadgroup_barrier(mem_flags::mem_threadgroup); In in(x + id.y * V * 256 + k, dextents<int32_t, 2>(K, V), step); op.run(in, w, a); threadgroup_barrier(mem_flags::mem_threadgroup); }
    EACH(a) { if (!a.is_valid_element(e)) continue; const auto q = a.get_multidimensional_index(e); so[uint(q[1]) * R + uint(q[0])] = sigm(a[e]); } threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint i = t; i < uint(V * (R / HC)); i += 128) { const uint r = i / (R / HC), j = i % (R / HC), v = id.y * V + r; if (v >= n) continue; float s = 0; for (uint k = 0; k < HC; k++) s += so[r * R + k * (R / HC) + j] * z[v * HD4 + k * D + d0 + j]; y[v * D + d0 + j] = s / HC; }
}
#endif

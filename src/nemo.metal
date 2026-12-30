// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Kernels for Mistral 5 Nano (NemoChonk 95B-A7B). Put behind kernels.metal by the engine, only for this model.
// The mathematics was read in Apple's mlx-lm (pull request 2203) and llama.cpp (src/models/nemochonk.cpp), both MIT, and checked against tools/ref_mistral5.py; the code is our own.
// Three parallel states ("streams") per token: H[row][3][D]. Every step reads a weighted sum of them and writes its result back into all three.
constant uint TOP = ARCH_TOP, S3 = 3, GH = 24, GK = 128, GV = 64, GR = 3;      // GH .. GR: heads, key and value size, updates per token of the gated delta product (GDP)
constant uint UQ = GH * GK, UK = GR * UQ, UV = GR * GH * GV, UA = UQ + UK + UV;      // projected numbers per token: queries, keys, values, all
constant uint NW = 4096, NL = 768;      // width of an expert and the size of its input and output
inline float relu2(float x) { const float y = max(16.0f * tanh(x / 16.0f), 0.0f); return y * y; }
inline float inv5(float sum, float n) { return rsqrt(sum / n + 1e-5f); }

kernel void nm_start(device const float* e [[buffer(0)]], device float* H [[buffer(1)]], uint2 id [[thread_position_in_grid]]) { for (uint s = 0; s < S3; s++) H[(id.y * S3 + s) * D + id.x] = e[id.y * D + id.x]; }
// Up to two results into the streams (each stream keeps a part of itself), then up to three normalised sums out of them. One kernel for what would be five, with a barrier after each.
struct TurnP { float keep[3], gain[3], r[3][3]; uint nu, nr; };
kernel void nm_turn(device float* H [[buffer(0)]], device const float* u0 [[buffer(1)]], device const float* u1 [[buffer(2)]], constant TurnP& p [[buffer(3)]], device const float* w0 [[buffer(4)]], device const float* w1 [[buffer(5)]], device const float* w2 [[buffer(6)]],
                    device float* y0 [[buffer(7)]], device float* y1 [[buffer(8)]], device float* y2 [[buffer(9)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float4* tm [[threadgroup(0)]]) {
    float3 v[PER]; float3 sum = 0;
    for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; float h[3]; const float u = p.nu == 0 ? 0.0f : p.nu == 1 ? u0[row * ROW + i] : u0[row * ROW + i] + u1[row * ROW + i];
        for (uint s = 0; s < S3; s++) { device float& x = H[(row * S3 + s) * D + i]; h[s] = x; if (p.nu) { h[s] = x * p.keep[s] + u * p.gain[s]; x = h[s]; } }
        for (uint k = 0; k < 3; k++) v[j][k] = k < p.nr ? h[0] * p.r[k][0] + h[1] * p.r[k][1] + h[2] * p.r[k][2] : 0.0f; sum += v[j] * v[j]; }
    const float3 q = simd_sum(sum); if (simd_is_first()) tm[sg] = float4(q, 0); threadgroup_barrier(mem_flags::mem_threadgroup); float3 a = 0; for (uint i = 0; i < nsg; i++) a += tm[i].xyz;
    const float3 k = float3(inv5(a.x, D), inv5(a.y, D), inv5(a.z, D));
    for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; if (p.nr > 0) y0[row * D + i] = v[j].x * k.x * w0[i]; if (p.nr > 1) y1[row * D + i] = v[j].y * k.y * w1[i]; if (p.nr > 2) y2[row * D + i] = v[j].z * k.z * w2[i]; }
}

// The best TOP of 512 by sigmoid(score) + bias (ties: lowest number first); weight = sigmoid / sum of the chosen sigmoids * scale, without the bias. p.x: tag for the CPU, which waits for these words. 16 SIMD groups.
kernel void nm_router(device const float* x [[buffer(0)]], device const bfloat* W [[buffer(1)]], device const float* bias [[buffer(2)]], device uint* ids [[buffer(3)]], device float* wt [[buffer(4)]], device uint* flag [[buffer(5)]], constant uint2& p [[buffer(6)]],
                      uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]],
                      threadgroup float* sc [[threadgroup(0)]], threadgroup float* key [[threadgroup(1)]], threadgroup float* top [[threadgroup(2)]]) {
    for (uint r = 0; r < NE / 16; r += 4) { float4 a = 0; const uint r0 = sg * (NE / 16) + r;
        for (uint j = 0; j < D / 128; j++) { const uint i = j * 128 + l * 4; const float4 v = *(device const float4*)(x + row * D + i); for (uint c = 0; c < 4; c++) a[c] += dot(v, float4(*(device const bfloat4*)(W + (r0 + c) * D + i))); }
        a = simd_sum(a); if (l < 4) { const float s = 1.0f / (1.0f + exp(-a[l])); sc[r0 + l] = s; key[r0 + l] = s + bias[r0 + l]; } }
    threadgroup_barrier(mem_flags::mem_threadgroup); uint rank = 0; const float s = key[t]; for (uint j = 0; j < NE; j++) rank += (key[j] > s) || (key[j] == s && j < t);
    if (rank < TOP) { ids[row * TOP + rank] = t; top[rank] = sc[t]; } threadgroup_barrier(mem_flags::mem_threadgroup);
    if (t < TOP) { float z = 0; for (uint j = 0; j < TOP; j++) z += top[j]; wt[row * TOP + t] = top[t] / z * ARCH_SCALE; }
    if (rank < TOP && p.x) flag[row * TOP + rank] = p.x << 10 | t;
}
// Read-ahead: what router W would choose for x if this were already its input. Only numbers, for the CPU.
kernel void nm_guess(device const float* x [[buffer(0)]], device const bfloat* W [[buffer(1)]], device const float* bias [[buffer(2)]], device uint* flag [[buffer(5)]], constant uint2& p [[buffer(6)]],
                     uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]], threadgroup float* key [[threadgroup(1)]]) {
    for (uint r = 0; r < NE / 16; r += 4) { float4 a = 0; const uint r0 = sg * (NE / 16) + r;
        for (uint j = 0; j < D / 128; j++) { const uint i = j * 128 + l * 4; const float4 v = *(device const float4*)(x + row * D + i); for (uint c = 0; c < 4; c++) a[c] += dot(v, float4(*(device const bfloat4*)(W + (r0 + c) * D + i))); }
        a = simd_sum(a); if (l < 4) key[r0 + l] = 1.0f / (1.0f + exp(-a[l])) + bias[r0 + l]; }
    threadgroup_barrier(mem_flags::mem_threadgroup); uint rank = 0; const float s = key[t]; for (uint j = 0; j < NE; j++) rank += (key[j] > s) || (key[j] == s && j < t); if (rank < p.y) flag[row * TOP + rank] = p.x << 10 | t;
}

// Experts as published: 4-bit floats (sign, two exponent bits, one mantissa bit), low nibble first, one power of two per 32 weights. The three low bits, put at the top of a 16-bit float, are the value / 2^14 (also for exponent 0).
inline half4 mx4(ushort w) { const ushort4 q = ushort4(w) >> ushort4(0, 4, 8, 12); return as_type<half4>(ushort4((q & 7) << 9 | (q & 8) << 12)) * 16384.0h; }
template<int N>
inline void mx_rows(device const uchar* W, device const uchar* S, thread device const float** x, uint cols, uint r0, uint lane, thread float4* acc) {
    const uint rowB = cols / 2, groups = cols / 32;
    for (uint b = 0; b < cols / 256; b++) { const uint i = b * 256 + lane * 8, g = b * 8 + (lane >> 2); half4 xa[N], xb[N];
        for (int v = 0; v < N; v++) { xa[v] = half4(*(device const float4*)(x[v] + i) * PRES); xb[v] = half4(*(device const float4*)(x[v] + i + 4) * PRES); }
        for (uint r = 0; r < 4; r++) { const float s = as_type<float>(uint(S[(r0 + r) * groups + g]) << 23) * POST; const ushort2 w = as_type<ushort2>(*(device const uint*)(W + (r0 + r) * rowB + b * 128 + lane * 4)); const half4 wa = mx4(w.x), wb = mx4(w.y);
            for (int v = 0; v < N; v++) acc[v][r] = fma(s, dot8(xa[v], xb[v], wa, wb), acc[v][r]); } }
}
constant uint MW = NW * NL / 2, MS = NW * NL / 32;      // bytes of codes and of scales per matrix
// pair: row * TOP + rank; pad[0]: the place in `act` of the first of them.
template<int N>
kernel void nm_up(device const Grp* grp [[buffer(0)]], device const float* xin [[buffer(1)]], device float* act [[buffer(2)]], uint tg [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    const Grp g = grp[tg / (NW / 32)]; const uint r0 = ((tg % (NW / 32)) * 8 + sg) * 4; device const uchar* E = (device const uchar*)g.addr; device const float* x[N]; float4 a[N];
    for (int v = 0; v < N; v++) { x[v] = xin + (g.pair[v] / TOP) * NL; a[v] = 0; } mx_rows<N>(E, E + MW, x, NL, r0, l, a);
    for (int v = 0; v < N; v++) { const float4 p = simd_sum(a[v]); if (l < 4) act[(g.pad[0] + v) * NW + r0 + l] = relu2(p[l]); }
}
template<int N>
kernel void nm_down(device const Grp* grp [[buffer(0)]], device const float* act [[buffer(1)]], device float* part [[buffer(2)]], uint tg [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    const Grp g = grp[tg / (NL / 32)]; const uint r0 = ((tg % (NL / 32)) * 8 + sg) * 4; device const uchar* E = (device const uchar*)g.addr + MW + MS; device const float* x[N]; float4 a[N];
    for (int v = 0; v < N; v++) { x[v] = act + (g.pad[0] + v) * NW; a[v] = 0; } mx_rows<N>(E, E + MW, x, NW, r0, l, a);
    for (int v = 0; v < N; v++) { const float4 p = simd_sum(a[v]); if (l < 4) part[g.pair[v] * NL + r0 + l] = p[l]; }
}
#define G(N) template [[host_name("nm_up_v" #N)]] kernel void nm_up<N>(device const Grp*, device const float*, device float*, uint, uint, uint); \
             template [[host_name("nm_down_v" #N)]] kernel void nm_down<N>(device const Grp*, device const float*, device float*, uint, uint, uint);
G(1) G(2) G(3) G(4)
#undef G
// The weighted sum in rank order, normalised. 128 threads, 6 numbers each.
kernel void nm_sum(device const float* part [[buffer(0)]], device const float* wt [[buffer(1)]], device const float* w [[buffer(2)]], device float* y [[buffer(3)]], device const uchar* off [[buffer(4)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {      // off: 1 = this expert was not in memory and counts little: left out
    float v[6], s = 0; for (uint j = 0; j < 6; j++) { const uint i = t + 128 * j; float m = 0; for (uint e = 0; e < TOP; e++) if (!off[row * TOP + e]) m += wt[row * TOP + e] * part[(row * TOP + e) * NL + i]; v[j] = m; s += m * m; }
    const float k = inv5(tgsum(s, tm, sg, nsg), NL); for (uint j = 0; j < 6; j++) { const uint i = t + 128 * j; y[row * ROW + i] = v[j] * k * w[i]; }
}
kernel void nm_act(device float* y [[buffer(0)]], uint2 id [[thread_position_in_grid]]) { device float4& v = *(device float4*)(y + id.y * ROW + id.x * 4); const float4 a = max(16.0f * tanh(v / 16.0f), 0.0f); v = a * a; }

// ---- GDP: a state of 64 rows of 128 numbers per head. A token does: s *= g; three times s += ((v - s.k) * b) k; out = s.q. The rows do not depend on each other: one SIMD group walks one row through all tokens.
// Guesses: as with Qwen's delta net, the state in memory stays before them; what they would add is kept, and the next pass first applies the accepted ones.
struct GdpP { uint n, pos, commit, all; };
kernel void nm_ab(device const float* x [[buffer(0)]], device const bfloat* A [[buffer(1)]], device const bfloat* Bm [[buffer(2)]], device const float* alog [[buffer(3)]], device const float* dt [[buffer(4)]], device float* gb [[buffer(5)]],
                  uint row [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    for (uint r = sg * 12; r < sg * 12 + 12; r += 4) { device const bfloat* W = r < GH ? A + r * D : Bm + (r - GH) * D; float4 a = 0;      // 8 SIMD groups: 24 decays, then 72 write strengths
        for (uint j = 0; j < D / 128; j++) { const uint i = j * 128 + l * 4; const float4 v = *(device const float4*)(x + row * D + i); for (uint c = 0; c < 4; c++) a[c] += dot(v, float4(*(device const bfloat4*)(W + c * D + i))); }
        a = simd_sum(a); if (l < 4) { const float z = a[l]; const uint h = r + l; if (h < GH) { const float u = z + dt[h]; gb[row * 96 + h] = exp(-exp(alog[h]) * (max(u, 0.0f) + log(1.0f + exp(-abs(u))))); } else gb[row * 96 + h] = 1.0f / (1.0f + exp(-z)); } }
}
// Convolution over this and the three earlier tokens, SiLU; queries and keys to length one, queries also / sqrt(128). 128 numbers per SIMD group: 24 of queries, 72 of keys, 36 of values.
kernel void nm_in(device const float* q [[buffer(0)]], device const float* k [[buffer(1)]], device const float* v [[buffer(2)]], device const float* past [[buffer(3)]], device const bfloat* Cq [[buffer(4)]], device const bfloat* Ck [[buffer(5)]], device const bfloat* Cv [[buffer(6)]], device float* y [[buffer(7)]],
                  constant GdpP& p [[buffer(8)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint c = id.x * 128 + l * 4; device const float* x = c < UQ ? q : c < UQ + UK ? k : v; device const bfloat* W = c < UQ ? Cq : c < UQ + UK ? Ck : Cv; const uint o = c < UQ ? c : c < UQ + UK ? c - UQ : c - UQ - UK; float4 a = 0;
    for (uint j = 0; j < 4; j++) { const uint pos = p.pos + id.y + j; if (pos < 3) continue; const float4 w = float4(W[o * 4 + j], W[(o + 1) * 4 + j], W[(o + 2) * 4 + j], W[(o + 3) * 4 + j]);
        a += w * (id.y + j >= 3 ? *(device const float4*)(x + (id.y + j - 3) * ROW + o) : *(device const float4*)(past + ((pos - 3) & 15) * UA + c)); }
    a = a / (1.0f + exp(-a)); if (c < UQ + UK) a *= rsqrt(simd_sum(dot(a, a)) + 1e-6f) * (c < UQ ? 0.08838834764831845f : 1.0f); *(device float4*)(y + id.y * UA + c) = a;
}
kernel void nm_run(device float* S [[buffer(0)]], device const float* u [[buffer(1)]], device const float* gb [[buffer(2)]], device const float* pk [[buffer(3)]], device const float* pd [[buffer(4)]], device const float* pg [[buffer(5)]], device float* nd [[buffer(6)]], device float* y [[buffer(7)]],
                   constant GdpP& p [[buffer(8)]], uint2 id [[threadgroup_position_in_grid]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]]) {
    const uint h = id.y, c = h * GV + id.x * 8 + sg, kh = h * GK + l * 4; device float4* s = (device float4*)(S + c * GK + l * 4); float4 a = *s;
    for (uint r = 0; r < p.commit; r++) { a *= pg[r * GH + h]; for (uint i = 0; i < GR; i++) a = fma(*(device const float4*)(pk + r * UK + i * UQ + kh), pd[(r * GR + i) * GH * GV + c], a); } if (p.commit) *s = a;
    for (uint r = 0; r < p.n; r++) { device const float* w = u + r * UA; a *= gb[r * 96 + h];
        for (uint i = 0; i < GR; i++) { const float4 k = *(device const float4*)(w + UQ + i * UQ + kh); const float d = (w[UQ + UK + i * GH * GV + c] - simd_sum(dot(a, k))) * gb[r * 96 + GH + i * GH + h]; a = fma(k, d, a); if (l == 0 && !p.all) nd[(r * GR + i) * GH * GV + c] = d; }
        const float o = simd_sum(dot(a, *(device const float4*)(w + kh))); if (l == 0) y[r * ROW + c] = o; }
    if (p.all) *s = a;
}
// The same for a prompt, 8 rows of the state per SIMD group: they share the reads, and their sums do not wait for each other (the idea is TUFF's, gdn.metal, Apache-2.0). Same order of operations, so the same bits.
kernel void nm_run8(device float* S [[buffer(0)]], device const float* u [[buffer(1)]], device const float* gb [[buffer(2)]], device float* y [[buffer(7)]], constant GdpP& p [[buffer(8)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint h = id.y, c = h * GV + id.x * 8, kh = h * GK + l * 4; device float4* s = (device float4*)(S + c * GK + l * 4); float4 a[8]; for (uint j = 0; j < 8; j++) a[j] = s[j * 32];
    for (uint r = 0; r < p.n; r++) { device const float* w = u + r * UA; const float g = gb[r * 96 + h]; float t[8]; for (uint j = 0; j < 8; j++) a[j] *= g;
        for (uint i = 0; i < GR; i++) { const float4 k = *(device const float4*)(w + UQ + i * UQ + kh), v0 = *(device const float4*)(w + UQ + UK + i * GH * GV + c), v1 = *(device const float4*)(w + UQ + UK + i * GH * GV + c + 4); const float b = gb[r * 96 + GH + i * GH + h];
            for (uint j = 0; j < 8; j++) t[j] = dot(a[j], k); for (uint j = 0; j < 8; j++) t[j] = simd_sum(t[j]); for (uint j = 0; j < 8; j++) a[j] = fma(k, ((j < 4 ? v0[j & 3] : v1[j & 3]) - t[j]) * b, a[j]); }
        const float4 q = *(device const float4*)(w + kh); for (uint j = 0; j < 8; j++) t[j] = dot(a[j], q); for (uint j = 0; j < 8; j++) t[j] = simd_sum(t[j]); if (l < 8) y[r * ROW + c + l] = t[l]; }
    for (uint j = 0; j < 8; j++) s[j * 32] = a[j];
}
// Keeps what later tokens need: raw inputs of the convolution (rows by position modulo 16) and, for guesses, keys and decays. id.x < UA.
kernel void nm_keep(device const float* q [[buffer(0)]], device const float* k [[buffer(1)]], device const float* v [[buffer(2)]], device const float* u [[buffer(3)]], device const float* gb [[buffer(4)]], device float* past [[buffer(5)]], device float* nk [[buffer(6)]], device float* ng [[buffer(7)]], constant GdpP& p [[buffer(8)]], uint2 id [[thread_position_in_grid]]) {
    const uint r = p.n - 1 - id.y, c = id.x; past[((p.pos + r) & 15) * UA + c] = c < UQ ? q[r * ROW + c] : c < UQ + UK ? k[r * ROW + c - UQ] : v[r * ROW + c - UQ - UK]; if (!p.all) { if (c < UK) nk[r * UK + c] = u[r * UA + UQ + c]; if (c < GH) ng[r * GH + c] = gb[r * 96 + c]; }
}
// Gate (SiLU), then every head of 64 numbers to size one; two heads per SIMD group.
kernel void nm_out(device float* y [[buffer(0)]], device const float* z [[buffer(1)]], device const float* w [[buffer(2)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint c = id.x * 128 + l * 4, i = id.y * ROW + c; const float4 g = *(device const float4*)(z + i), a = *(device const float4*)(y + i) * (g / (1.0f + exp(-g))); const float s = dot(a, a); const float2 b = simd_sum(l < 16 ? float2(s, 0) : float2(0, s));
    *(device float4*)(y + i) = a * inv5(l < 16 ? b.x : b.y, GV) * *(device const float4*)(w + c);
}

// ---- Attention: 16 query heads of 256, one head of keys and values, no rotation. Past 2,048 tokens every token first picks its 2,048 best earlier ones with a small second set of keys (sparse attention).
struct NaP { uint n, pos, blocks, pad; };
kernel void nm_kv(device const float* k [[buffer(0)]], device const float* v [[buffer(1)]], device half* K [[buffer(2)]], device half* V [[buffer(3)]], constant NaP& p [[buffer(4)]], uint2 id [[thread_position_in_grid]]) { const uint a = (p.pos + id.y) * 256 + id.x, b = id.y * ROW + id.x; K[a] = half(k[b]); V[a] = half(v[b]); }
// LayerNorm over D numbers, 256 threads; the input of the picker's queries
kernel void nm_ln(device const float* x [[buffer(0)]], device const float* w [[buffer(1)]], device const float* b [[buffer(2)]], device float* y [[buffer(3)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    float s = 0; for (uint j = 0; j < PER; j++) s += x[row * D + t + 256 * j]; const float m = tgsum(s, tm, sg, nsg) / D; s = 0; for (uint j = 0; j < PER; j++) { const float a = x[row * D + t + 256 * j] - m; s += a * a; }
    const float k = rsqrt(tgsum(s, tm, sg, nsg) / D + 1e-6f); for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; y[row * D + i] = (x[row * D + i] - m) * k * w[i] + b[i]; }
}
// The picker's keys (128 numbers, LayerNorm) for these tokens, and the weights of its four query heads. One row per threadgroup of 5 SIMD groups: 4 x 32 rows of the key matrix, then the 4 rows of the weights.
kernel void nm_ikeys(device const float* x [[buffer(0)]], device const bfloat* W [[buffer(1)]], device const bfloat* P [[buffer(2)]], device const float* w [[buffer(3)]], device const float* b [[buffer(4)]], device half* IK [[buffer(5)]], device float* hw [[buffer(6)]], constant NaP& p [[buffer(7)]],
                     uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]], threadgroup float* z [[threadgroup(0)]]) {
    for (uint r = 0; r < (sg < 4 ? 32u : 4u); r += 4) { device const bfloat* M = sg < 4 ? W + (sg * 32 + r) * D : P; float4 a = 0;
        for (uint j = 0; j < D / 128; j++) { const uint i = j * 128 + l * 4; const float4 v = *(device const float4*)(x + row * D + i); for (uint c = 0; c < 4; c++) a[c] += dot(v, float4(*(device const bfloat4*)(M + c * D + i))); }
        a = simd_sum(a); if (l < 4) { if (sg < 4) z[sg * 32 + r + l] = a[l]; else hw[row * 4 + l] = a[l] * 0.04419417382415922f; } }
    threadgroup_barrier(mem_flags::mem_threadgroup); if (t >= 128) return; float m = 0, s = 0; for (uint i = 0; i < 128; i++) m += z[i]; m /= 128; for (uint i = 0; i < 128; i++) s += (z[i] - m) * (z[i] - m);
    IK[(p.pos + row) * 128 + t] = half((z[t] - m) * rsqrt(s / 128 + 1e-6f) * w[t] + b[t]);
}
// Score of every earlier token. One SIMD group per 32 keys and row.
kernel void nm_score(device const float* iq [[buffer(0)]], device const float* hw [[buffer(1)]], device const half* IK [[buffer(2)]], device float* S [[buffer(3)]], constant uint2& p [[buffer(4)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    float4 q[4]; for (uint h = 0; h < 4; h++) q[h] = *(device const float4*)(iq + id.y * ROW + h * 128 + l * 4); const float4 w = *(device const float4*)(hw + id.y * 4);
    for (uint j = 0; j < 32; j++) { const uint at = id.x * 32 + j; if (at >= p.y) break; const float4 k = float4(*(device const half4*)(IK + at * 128 + l * 4)); const float4 d = simd_sum(float4(dot(q[0], k), dot(q[1], k), dot(q[2], k), dot(q[3], k))); if (l == 0) S[id.y * p.x + at] = dot(max(d, 0.0f), w); }
}
// The list of the 2,048 best tokens of a row in order of position (a tie with the last one: the earliest). Finds the 2,048th largest score digit by digit. L[row]: count, then the numbers. Fewer tokens than that: all of them. 256 threads.
inline uint order(float x) { const uint u = as_type<uint>(x + 0.0f); return u & 0x80000000u ? ~u : u | 0x80000000u; }
struct PickP { uint xs, pos, cap; };
kernel void nm_pick(device const float* S [[buffer(0)]], device ushort* L [[buffer(1)]], constant PickP& p [[buffer(2)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]],
                    threadgroup atomic_uint* hist [[threadgroup(0)]], threadgroup uint* cnt [[threadgroup(1)]]) {
    const uint m = p.pos + row + 1; device const float* s = S + row * p.xs; uint need = p.cap, pre = 0;
    for (int d = 24; d >= 0; d -= 8) { atomic_store_explicit(&hist[t], 0, memory_order_relaxed); threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint i = t; i < m; i += 256) { const uint k = order(s[i]); if (d == 24 || (k >> (d + 8)) == pre) atomic_fetch_add_explicit(&hist[(k >> d) & 255], 1, memory_order_relaxed); } threadgroup_barrier(mem_flags::mem_threadgroup);
        uint c = 0; int b = 255; for (; b > 0; b--) { const uint x = atomic_load_explicit(&hist[b], memory_order_relaxed); if (c + x >= need) break; c += x; } need -= c; pre = pre << 8 | uint(b); threadgroup_barrier(mem_flags::mem_threadgroup); }      // everybody must have read the counts before the next round clears them
    // pre is now the score of the last one to take, and `need` how many with exactly this score still fit
    const uint per = (m + 255) / 256, a = t * per, e = min(a + per, m); uint2 n = 0; for (uint i = a; i < e; i++) { const uint k = order(s[i]); n += uint2(k > pre, k == pre); }
    threadgroup uint2* c2 = (threadgroup uint2*)cnt; c2[t] = n; threadgroup_barrier(mem_flags::mem_threadgroup); uint2 b2 = 0; for (uint i = 0; i < t; i++) b2 += c2[i];
    device ushort* o = L + row * (p.cap + 2); uint at = b2.x + min(b2.y, need), eq = b2.y; for (uint i = a; i < e; i++) { const uint k = order(s[i]); if ((k > pre || (k == pre && eq++ < need)) && at < p.cap) o[2 + at++] = ushort(i); } if (t == 255) { *(device uint*)o = at; }
}
// Attention over the list (or over all, sparse 0), first pass: one SIMD group scores 4 query heads against every 32nd entry. Then sdpa2_256 puts the parts together.
struct NsP { uint n, pos, ring, blocks, window, nkv, sparse, cap; };
kernel void nm_att(device const float* Q [[buffer(0)]], device const half* K [[buffer(1)]], device const half* V [[buffer(2)]], device float* O [[buffer(3)]], device float2* M [[buffer(4)]], constant NsP& p [[buffer(5)]], device const ushort* L [[buffer(6)]], uint3 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint b = id.x, q0 = id.y * 4, row = id.z; device const ushort* li = L + row * (p.cap + 2); const uint n = p.sparse ? min(*(device const uint*)li, p.cap) : p.pos + row + 1; float4 q[4][2], o[4][2]; float m[4], s[4];
    for (uint g = 0; g < 4; g++) { m[g] = -INFINITY; s[g] = 0; for (uint j = 0; j < 2; j++) { q[g][j] = *(device const float4*)(Q + row * ROW + (q0 + g) * 256 + l * 8 + j * 4) * 0.0625f; o[g][j] = 0; } }
    for (uint i = b; i < n; i += p.blocks) { const uint k = p.sparse ? li[2 + i] : i, at = k * 256 + l * 8; const float4 k0 = float4(*(device const half4*)(K + at)), k1 = float4(*(device const half4*)(K + at + 4)), v0 = float4(*(device const half4*)(V + at)), v1 = float4(*(device const half4*)(V + at + 4));
        const float4 d = simd_sum(float4(dot(q[0][0], k0) + dot(q[0][1], k1), dot(q[1][0], k0) + dot(q[1][1], k1), dot(q[2][0], k0) + dot(q[2][1], k1), dot(q[3][0], k0) + dot(q[3][1], k1)));
        for (uint g = 0; g < 4; g++) { const float nm = max(m[g], d[g]), f = exp(m[g] - nm), e = exp(d[g] - nm); m[g] = nm; s[g] = s[g] * f + e; o[g][0] = o[g][0] * f + v0 * e; o[g][1] = o[g][1] * f + v1 * e; } }
    for (uint g = 0; g < 4; g++) { const uint at = (row * HEADS + q0 + g) * p.blocks + b; if (l == 0) M[at] = float2(m[g], s[g]); for (uint j = 0; j < 2; j++) *(device float4*)(O + at * 256 + l * 8 + j * 4) = o[g][j]; }
}

// Input of the guessing head: the vector of the next word and the model's last state, both normalised, side by side. 256 threads.
kernel void nm_join(device const float* e [[buffer(0)]], device const float* h [[buffer(1)]], device const float* we [[buffer(2)]], device const float* wh [[buffer(3)]], device float* y [[buffer(4)]], uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    float a = 0, b = 0; for (uint j = 0; j < PER; j++) { const uint i = row * D + t + 256 * j; a += e[i] * e[i]; b += h[i] * h[i]; }
    const float ka = inv5(tgsum(a, tm, sg, nsg), D), kb = inv5(tgsum(b, tm, sg, nsg), D); for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; y[row * 2 * D + i] = e[row * D + i] * ka * we[i]; y[row * 2 * D + D + i] = h[row * D + i] * kb * wh[i]; }
}

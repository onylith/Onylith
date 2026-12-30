// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Kernels for a mixture-of-experts model that fits in memory (MiniCPM5 15B-A2.5B). Put behind kernels.metal by the engine, only for such a model.
// The mathematics was checked against transformers' minicpm5_moe (Apache-2.0); the code is our own. The GPU chooses the experts and writes its own work list: with every expert in memory it never has to wait for the CPU.
constant uint TOP = ARCH_TOP, HD = 128;
template [[host_name("sdpa1_128")]] kernel void sdpa1<128, 4>(device const float*, device const half*, device const half*, device float*, device float2*, constant AttP&, uint3, uint);
template [[host_name("sdpa2_128")]] kernel void sdpa2<128>(device const float*, device const float2*, device float*, constant AttP&, uint2, uint);
template [[host_name("sd_score_128")]] kernel void sd_score<128>(device const float*, device const half*, device float*, constant SdP&, uint3, uint);
template [[host_name("sd_value_128")]] kernel void sd_value<128>(device const half*, device const half*, device const float*, constant SdP&, device float*, uint3, uint, uint, threadgroup float*);

// Queries (a gate of 128 numbers behind each head's 128) and keys: no norm, all 128 numbers rotated in pairs (i, i + 64); values go into the cache as they are. The score's 1/sqrt(128) is put into the queries.
kernel void moe_qkv(device const float* q [[buffer(0)]], device const float* k [[buffer(1)]], device const float* v [[buffer(2)]], device const float2* rope [[buffer(3)]], device float* Q [[buffer(4)]], device half* K [[buffer(5)]], device half* V [[buffer(6)]],
                    constant EpiP& p [[buffer(7)]], uint2 id [[threadgroup_position_in_grid]], uint l [[thread_index_in_simdgroup]]) {
    const uint head = id.x, row = id.y, pos = p.pos + row; const bool isq = head < HEADS; const uint kh = head - HEADS; const ulong at = isq ? row * ROW + head * HD : ((ulong)kh * p.ring + pos % p.ring) * HD;
    device const float* x = isq ? q + row * ROW + head * 2 * HD : k + row * ROW + kh * HD;
    for (uint j = 0; j < 4; j++) { const uint i = l * 4 + j; const float a = x[i], b = x[i ^ 64]; const float2 cs = rope[pos * 64 + (i & 63)]; const float r = i < 64 ? a * cs.x - b * cs.y : a * cs.x + b * cs.y;
        if (isq) Q[at + i] = r * 0.08838834764831845f; else { K[at + i] = half(r); V[at + i] = half(v[row * ROW + kh * HD + i]); } }
}
kernel void moe_gate(device float* y [[buffer(0)]], device const float* q [[buffer(1)]], uint2 id [[thread_position_in_grid]]) { const uint i = id.x; y[id.y * ROW + i] *= sigm(q[id.y * ROW + (i / HD) * 2 * HD + HD + (i % HD)]); }

// The best TOP by sigmoid(score) + bias (ties: lowest number first); weight = sigmoid / sum of the chosen sigmoids * scale, without the bias. All in 32 bits: the bias is large next to the sigmoid.
// Also the work list for the expert kernels: one group per (token, rank), the expert's address taken from a table. p.x: write that list.
kernel void moe_router(device const float* x [[buffer(0)]], device const bfloat* W [[buffer(1)]], device const float* bias [[buffer(2)]], device uint* ids [[buffer(3)]], device float* wt [[buffer(4)]], device Grp* grp [[buffer(5)]], device const ulong* addr [[buffer(6)]], constant uint2& p [[buffer(7)]],
                       uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint l [[thread_index_in_simdgroup]],
                       threadgroup float* sc [[threadgroup(0)]], threadgroup float* key [[threadgroup(1)]], threadgroup float* top [[threadgroup(2)]]) {
    for (uint r = 0; r < NE / 8; r += 4) { float4 a = 0; const uint r0 = sg * (NE / 8) + r;
        for (uint j = 0; j < D / 128; j++) { const uint i = j * 128 + l * 4; const float4 v = *(device const float4*)(x + row * D + i); for (uint c = 0; c < 4; c++) a[c] += dot(v, float4(*(device const bfloat4*)(W + (r0 + c) * D + i))); }
        a = simd_sum(a); if (l < 4) { const float s = sigm(a[l]); sc[r0 + l] = s; key[r0 + l] = s + bias[r0 + l]; } }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (t < NE) { uint rank = 0; const float s = key[t]; for (uint j = 0; j < NE; j++) rank += (key[j] > s) || (key[j] == s && j < t);
        if (rank < TOP) { ids[row * TOP + rank] = t; top[rank] = sc[t]; if (p.x) { device Grp& g = grp[row * TOP + rank]; g.addr = addr[t]; g.pair[0] = row * TOP + rank; } } }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (t < TOP) { float z = 0; for (uint j = 0; j < TOP; j++) z += top[j]; wt[row * TOP + t] = top[t] / (z + 1e-20f) * ARCH_SCALE; }
}
// Closes a layer: h += experts in rank order + shared expert; a = norm(h) * w for the next layer.
kernel void moe_tail(device const float* part [[buffer(0)]], device const float* wt [[buffer(1)]], device const float* d [[buffer(2)]], device float* h [[buffer(3)]], device const float* w [[buffer(4)]], device float* a [[buffer(5)]],
                     uint row [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint nsg [[simdgroups_per_threadgroup]], threadgroup float* tm [[threadgroup(0)]]) {
    float v[PER], s = 0; for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; float m = 0; for (uint e = 0; e < TOP; e++) m += wt[row * TOP + e] * part[(row * TOP + e) * D + i]; v[j] = h[row * D + i] + (m + d[row * ROW + i]); s += v[j] * v[j]; }
    const float k = invrms(tgsum(s, tm, sg, nsg), D); for (uint j = 0; j < PER; j++) { const uint i = t + 256 * j; h[row * D + i] = v[j]; a[row * D + i] = v[j] * k * w[i]; }
}
// The same for a prompt, where `gather` has added the experts up already.
kernel void moe_add(device const float* m [[buffer(0)]], device const float* d [[buffer(1)]], device float* h [[buffer(2)]], uint i [[thread_position_in_grid]]) { h[i] += m[i] + d[i]; }

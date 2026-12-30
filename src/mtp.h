// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// The guessing head that Mistral trained along with the model ("MTP"): one block of attention and experts. From the model's last state and the word chosen after it, it guesses the word after that; fed with its own state, the next ones.
// Names and shapes come from the published weights; the order of the two inputs was found by trying both (tools/mtp_mistral5.py). A wrong guess costs time, never a wrong word.
#pragma once
#include "model.h"
#include <Accelerate/Accelerate.h>
class Mtp {
    Model& m; const int L = LAYERS, E = 28; Model::RowBufs r, rk; Model::Work w, wk; id<MTLBuffer> e, j, x, z, last, mine, src; uint32_t words[MAXN] = {};      /* mine: the states of the last pass, words: what followed them; the next prompt writes over the model's own buffer */ size_t srcAt = 0; Tensor out; std::vector<float> soft; Model::Turn first, only; static const int BIG = 128;
    int from = 0, count = 0;      // `count` states of the model, for positions from .., wait in src for the word that follows them
    const Tensor& T(const char* n) { auto i = m.T.find(n); if (i == m.T.end()) die(std::string("guessing head: missing tensor ") + n); return i->second; }
    static Model::Turn turn(bool add, std::initializer_list<id<MTLBuffer>> norms, int nu = 0) { Model::Turn t; t.p.nu = add ? nu : 0; t.p.keep[0] = t.p.gain[0] = 1; for (auto b : norms) { t.p.r[t.p.nr][0] = 1; t.w[t.p.nr++] = b; } return t; }
    void join(id<MTLBuffer> h, size_t at, int n) { m.use("nm_join"); m.B(0, e); m.B(1, h, at); m.B(2, T("mtp_norm_e.weight").b); m.B(3, T("mtp_norm_h.weight").b); m.B(4, j); [m.en setThreadgroupMemoryLength:64 atIndex:0]; m.go(n, 1, 1, 256); m.bar(); }
    void enter(const Model::RowBufs& b, int n) { m.use("nm_start"); m.B(0, x); m.B(1, b.H); [m.en dispatchThreads:MTLSizeMake(DIM, n, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)]; m.bar(); }
    void store(const Model::Work& b, int pos, int n) { m.vecs("nm_kv", {b.k, b.v, m.extra[0].k, m.extra[0].v}); struct { uint32_t n, pos, blocks, pad; } a{(uint32_t)n, (uint32_t)pos, 32, 0}; m.C(4, a); [m.en dispatchThreads:MTLSizeMake(256, n, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)]; }
    // Keys and values for n states at positions pos ..; t: the words that follow them
    void keys(id<MTLBuffer> h, size_t at, const uint32_t* t, int n, int pos) { for (int s = 0; s < n; s += BIG) { const int k = std::min(BIG, n - s); const bool big = k > MAXN; m.nemoEmbed(t + s, k, (float*)e.contents); auto cb = m.begin(); join(h, at + (size_t)s * DIM * 4, k); m.prod(T("mtp_linear.weight"), j, 0, 2 * DIM, x, DIM, k, big); m.bar(); enter(rk, k); m.turn(only, rk, 0, k, nil, nil, rk.a);
            m.prod(m.W(L, "attention.wk.weight"), rk.a, 0, DIM, wk.k, ROW, k, big); m.prod(m.W(L, "attention.wv.weight"), rk.a, 0, DIM, wk.v, ROW, k, big); m.bar(); store(wk, pos + s, k); [m.en endEncoding]; [cb commit]; m.check(cb); } }
public:
    double seconds = 0; uint64_t steps = 0; const int most = getenv("ENGINE_GUESS") ? atoi(getenv("ENGINE_GUESS")) : 3;
    Mtp(Model& m_, const std::string& dir) : m(m_) {
        m.loadFixed(dir, ""); Model::Blk b; b.mix = '*'; b.ffn = 'E'; b.moe = E; auto N = [&](const char* n) { return m.W(L, n).b; }; first = turn(false, {N("attention_norm.weight"), N("shortcut_moe_pre_norm.weight")}); only = turn(false, {N("attention_norm.weight")}); b.mid = turn(true, {N("ffn_norm.weight")}, 1); b.end = turn(true, {T("mtp_norm.weight").b}, 2); m.bl.push_back(b);
        r = m.rowBufs(1, nil); r.ids = m.buf((size_t)LAYERS * MAXN * arch.top * 4); r.wt = m.buf((size_t)LAYERS * MAXN * arch.top * 4); w = m.work(1); const size_t R = (size_t)(BIG + 32) * DIM * 4; rk.H = m.buf(3 * R); rk.a = m.buf(R); rk.sc = m.buf(R); rk.sg = m.buf(R); wk.k = m.buf((size_t)(BIG + 32) * ROW * 4); wk.v = m.buf((size_t)(BIG + 32) * ROW * 4);
        e = m.buf(R); j = m.buf(2 * R); x = m.buf(R); last = m.buf(DIM * 4); mine = m.buf((size_t)MAXN * DIM * 4); out = m.T.at(arch.head); out.rows = std::min<uint32_t>(out.rows, 131072); z = m.buf((size_t)out.rows * 4); soft.resize(out.rows);      // the first half of the words: rare ones are not worth guessing
        m.extra.push_back({m.buf((size_t)m.ctx * 512), m.buf((size_t)m.ctx * 512), (uint32_t)m.ctx, true, 256, 1, nil, nil}); [m.rs commit]; [m.rs requestResidency];
        m.onFinal = [this](id<MTLBuffer> a, const uint32_t* t, int n, int pos) { if (count > 0 && from + count == pos) { words[count - 1] = t[0]; keys(src, srcAt, words, count, from); } if (n > 1) keys(a, 0, t + 1, n - 1, pos); memcpy(last.contents, (float*)a.contents + (size_t)(n - 1) * DIM, DIM * 4); src = last; srcAt = 0; from = pos + n - 1; count = 1; };
    }
    // After a pass of the model at position C over the words x, of which k are right
    void ran(int C, int k, const uint32_t* x) { memcpy(mine.contents, m.a.contents, (size_t)k * DIM * 4); src = mine; srcAt = 0; from = C; count = k; for (int i = 1; i < k; i++) words[i - 1] = x[i]; }
    bool ready(int C) const { return count > 0 && from + count == C; }      // C: the place of the last word, which the model has not seen yet
    void skip(const uint32_t* next, int C) { if (ready(C)) keys(src, srcAt, next, count, from); count = 0; }      // no guesses this time, only keep up. next: the words after the waiting states
    // One guess: next[0..count-1] are the words after the waiting states, the last of them the newest one. more(p): go on after a guess with this chance?
    int guess(const uint32_t* next, int C, uint32_t* g, float* p, int room, const std::function<bool(int, float)>& more) { @autoreleasepool { if (!ready(C)) return 0; const double t0 = now(); if (count > 1) keys(src, srcAt, next, count - 1, from); uint32_t t = next[count - 1]; id<MTLBuffer> h = src; size_t at = srcAt + (size_t)(count - 1) * DIM * 4; int n = 0;
        while (n < room) { g[n] = t = one(h, at, t, C - 1 + n, p[n]); h = r.a; at = 0; n++; if (n < room && !more(n - 1, p[n - 1])) break; } count = 0; seconds += now() - t0; return n; } }
    uint32_t one(id<MTLBuffer> h, size_t at, uint32_t t, int pos, float& p) {
        m.nemoEmbed(&t, 1, (float*)e.contents); const uint32_t tag = m.nextSeq(); const uint64_t base = m.evv; m.evv += 2; const size_t io = (size_t)E * MAXN * arch.top * 4; auto cb = m.begin(); join(h, at, 1); m.prod(T("mtp_linear.weight"), j, 0, 2 * DIM, x, DIM, 1, false); m.bar(); enter(r, 1); m.turn(first, r, 0, 1, nil, nil, r.a); m.choose(L, r, 0, 1, false, tag, io);
        for (auto& q : {std::pair<const char*, id<MTLBuffer>>{"attention.wq.weight", w.q}, {"attention.wk.weight", w.k}, {"attention.wv.weight", w.v}}) m.prod(m.W(L, q.first), r.a, 0, DIM, q.second, ROW, 1, false); m.bar(); store(w, pos, 1); m.bar();
        const int s0 = std::max(0, pos - 2047); struct { uint32_t n, pos, ring, blocks, window, nkv, sparse, cap; } a{1, (uint32_t)(pos - s0), (uint32_t)m.ctx, 32, 0x7fffffffu, 1, 0, 2048};      // longer texts: only the last 2,048 places
        m.use("nm_att"); m.B(0, w.q); m.B(1, m.extra[0].k, (size_t)s0 * 512); m.B(2, m.extra[0].v, (size_t)s0 * 512); m.B(3, w.aO); m.B(4, w.aM); m.C(5, a); m.B(6, w.L); m.go(32, 4, 1, 32); m.bar(); m.use("sdpa2_256"); m.B(0, w.aO); m.B(1, w.aM); m.B(2, w.y); m.C(3, a); m.go(16, 1, 1, 32); m.bar();
        m.prod(m.W(L, "attention.wo.weight"), w.y, 0, ROW, w.o, ROW, 1, false); m.bar(); m.turn(m.bl[L].mid, r, 0, 1, w.o, nil, r.fi); m.ffn(L, r, w, 0, 1, false); [m.en endEncoding]; m.nmLate(cb, E, 1, base, r); m.finish(L, r, w, 0, 1, false, io); m.wide(out, r.a, DIM, z, out.rows, 1); [m.en endEncoding]; [cb commit];
        m.nmServe(E, 1, tag, base, {cb}, false); [cb waitUntilCompleted]; if (cb.error) die(cb.error.description.UTF8String);
        float mx; vDSP_Length i; int k = (int)out.rows; auto y = (const float*)z.contents; vDSP_maxvi(y, 1, &mx, &i, k); const float b = -mx; vDSP_vsadd(y, 1, &b, soft.data(), 1, k); vvexpf(soft.data(), soft.data(), &k); float sum; vDSP_sve(soft.data(), 1, &sum, k); p = 1 / sum; steps++; return (uint32_t)i; }
};

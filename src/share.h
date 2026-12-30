// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// The CPU's part of the large matrix products while a prompt is read. The GPU computes the first output columns of a product, the CPU the rest: 4-bit or 8-bit weights are unpacked block by block and
// multiplied with Accelerate's sgemm. Giving the CPU such a share is mlx-dspark's idea (MIT, Copyright (c) 2026 erahim3); the code is our own.
#pragma once
#include <Accelerate/Accelerate.h>
#include <arm_neon.h>
#include <atomic>
#include <condition_variable>
#include <mutex>
#include <thread>
#include <vector>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>

class Share {
public:
    struct Job { const uint8_t* w; const __fp16* s; int bits, cols, xs, ys, r0, r1; const float* x; float* y; };      // output columns r0 .. r1 of y = x * W
private:
    static const int BLOCK = 128, RING = 1024, LEAST = 16;      // LEAST: fewer rows are padded, because sgemm rounds a single row differently
    struct Stage { uint64_t start = 0, done = 0; int n = 0, parts = 0; std::vector<Job> jobs; std::atomic<int> next{0}, left{0}; };
    std::vector<Stage> ring{RING}; std::atomic<uint64_t> published{0}, go{0}; std::atomic<bool> active{false}, stop{false}; std::mutex m; std::condition_variable cv; std::vector<std::thread> t; id<MTLSharedEvent> ev; std::atomic<uint32_t>* word;
    static void unpack4(const uint8_t* w, const __fp16* s, int cols, float* o) { const int8x16_t e = vdupq_n_s8(8); const uint8x16_t m = vdupq_n_u8(15);
        for (int k = 0; k < cols; k += 32) { const uint8x16_t b = vld1q_u8(w + k / 2), lo = vandq_u8(b, m), hi = vshrq_n_u8(b, 4); const int8x16_t q[2] = {vsubq_s8(vreinterpretq_s8_u8(vzip1q_u8(lo, hi)), e), vsubq_s8(vreinterpretq_s8_u8(vzip2q_u8(lo, hi)), e)}; for (int j = 0; j < 2; j++) put(q[j], s[k / 32], o + k + j * 16); } }
    static void unpack8(const uint8_t* w, const __fp16* s, int cols, float* o) { for (int k = 0; k < cols; k += 16) put(vld1q_s8((const int8_t*)w + k), s[k / 32], o + k); }
    static void put(int8x16_t q, float f, float* p) { const int16x8_t a = vmovl_s8(vget_low_s8(q)), c = vmovl_s8(vget_high_s8(q)); vst1q_f32(p, vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(a))), f)); vst1q_f32(p + 4, vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(a))), f)); vst1q_f32(p + 8, vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(c))), f)); vst1q_f32(p + 12, vmulq_n_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(c))), f)); }
    static void part(const Job& j, int at, int n, std::vector<float>& f, std::vector<float>& pad) { const int k = std::min(BLOCK, j.r1 - at); f.resize((size_t)BLOCK * j.cols);
        for (int i = 0; i < k; i++) { const size_t r = (size_t)(at + i) * j.cols; (j.bits == 4 ? unpack4 : unpack8)(j.w + r * j.bits / 8, j.s + r / 32, j.cols, f.data() + (size_t)i * j.cols); }
        if (n >= LEAST) { cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, n, k, j.cols, 1, j.x, j.xs, f.data(), j.cols, 0, j.y + at, j.ys); return; }
        pad.assign((size_t)LEAST * (j.cols + BLOCK), 0); float* o = pad.data() + (size_t)LEAST * j.cols; for (int i = 0; i < n; i++) memcpy(pad.data() + (size_t)i * j.cols, j.x + (size_t)i * j.xs, j.cols * 4); cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, LEAST, k, j.cols, 1, pad.data(), j.cols, f.data(), j.cols, 0, o, BLOCK); for (int i = 0; i < n; i++) memcpy(j.y + (size_t)i * j.ys + at, o + (size_t)i * BLOCK, k * 4); }
    void run(int me) { pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0); std::vector<float> f, pad;
        for (uint64_t i = 0;; i++) { for (int idle = 0; published.load(std::memory_order_acquire) <= i;) { if (stop) return; if (active) { __builtin_arm_yield(); continue; } if (++idle > 2000) { std::unique_lock<std::mutex> l(m); cv.wait(l, [&] { return stop || active || published > i; }); } }
            Stage& s = ring[i % RING]; if (!me) { const double w0 = CACurrentMediaTime(); for (uint32_t k = 1; ev.signaledValue < s.start; k++) { if (stop) return; __builtin_arm_yield(); if (!(k & 0xffff) && CACurrentMediaTime() - w0 > 60) { fprintf(stderr, "the GPU did not answer for 60 s while a prompt was read\n"); _exit(1); } } const double t0 = CACurrentMediaTime(); waited = waited + t0 - w0; stages++; began = t0; go.store(i + 1, std::memory_order_release); } else while (go.load(std::memory_order_acquire) <= i) { if (stop) return; __builtin_arm_yield(); }
            for (int p; (p = s.next.fetch_add(1)) < s.parts;) { int q = p; for (auto& j : s.jobs) { const int c = (j.r1 - j.r0 + BLOCK - 1) / BLOCK; if (q < c) { part(j, j.r0 + q * BLOCK, s.n, f, pad); break; } q -= c; }
                if (s.left.fetch_sub(1) == 1) { busy = busy + CACurrentMediaTime() - began; ev2.signaledValue = s.done; word->store((uint32_t)s.done, std::memory_order_seq_cst); } } } }
public:
    std::atomic<double> busy{0}, began{0}, waited{0}; std::atomic<int> stages{0}; id<MTLSharedEvent> ev2;      // ev: the GPU says the inputs are there; ev2 and word: the CPU says its part is done
    Share(id<MTLSharedEvent> in, id<MTLSharedEvent> out, void* w, int threads) : ev(in), word((std::atomic<uint32_t>*)w), ev2(out) { for (int i = 0; i < threads; i++) t.emplace_back([this, i] { run(i); }); }
    ~Share() { { std::lock_guard<std::mutex> l(m); stop = true; } cv.notify_all(); for (auto& x : t) x.join(); }
    void wake(bool on) { { std::lock_guard<std::mutex> l(m); active = on; } if (on) cv.notify_all(); }
    void add(uint64_t start, uint64_t done, int n, std::vector<Job>& jobs) { const uint64_t i = published.load(); Stage& s = ring[i % RING]; s.start = start; s.done = done; s.n = n; s.jobs.swap(jobs); jobs.clear(); s.parts = 0; for (auto& j : s.jobs) s.parts += (j.r1 - j.r0 + BLOCK - 1) / BLOCK; s.left = s.parts; s.next = 0; published.store(i + 1, std::memory_order_release); }
};

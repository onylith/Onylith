// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Correctness (against a slow CPU version) and speed of single kernels, and the cost of CPU-GPU round trips.
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <random>
#include <vector>
#include <cstdio>
#include <atomic>
#include <algorithm>
// 16-bit inputs have a rounding unit of 4.9e-4; averaged over a row the error must stay well below it. (With 32-bit arithmetic it was 3e-8.)
static const double TOL = 1.5e-4;
static id<MTLDevice> dev; static id<MTLCommandQueue> q; static id<MTLLibrary> lib;
static double now() { return CACurrentMediaTime(); }
static id<MTLComputePipelineState> pso(NSString* n) {
    NSError* e = nil; id<MTLFunction> f = [lib newFunctionWithName:n]; if (!f) { printf("no kernel %s\n", n.UTF8String); exit(1); }
    auto p = [dev newComputePipelineStateWithFunction:f error:&e]; if (!p) { printf("%s\n", e.description.UTF8String); exit(1); } return p;
}
struct MatP { uint32_t rows, cols, a, b; };
static int bad = 0;

static void gemv(id<MTLBuffer> W, id<MTLBuffer> S, int N, int B, uint32_t rows, uint32_t cols, int copies, int reps) {
    auto p = pso([NSString stringWithFormat:@"gemv_v%d_b%d", N, B]); uint32_t xs = (cols + 255) / 256 * 256, ys = rows;
    auto x = [dev newBufferWithLength:xs * N * 4 options:0], y = [dev newBufferWithLength:ys * N * 4 options:0];
    float* X = (float*)x.contents; std::mt19937 r(1); std::normal_distribution<float> nd; for (int v = 0; v < N; v++) for (uint32_t i = 0; i < cols; i++) X[v * xs + i] = nd(r);
    size_t wb = (size_t)rows * cols * B / 8, sb = (size_t)rows * cols / 32 * 2; MatP mp{rows, cols, 0, 0}; uint32_t st[2] = {xs, ys};
    double bestAll = 1e9; int bestS = 0;
    for (int nsg : {1, 2, 4, 8}) {
        double best = 1e9;
        for (int k = 0; k < reps; k++) @autoreleasepool {
            auto cb = [q commandBufferWithUnretainedReferences]; auto e = [cb computeCommandEncoder];
            [e setComputePipelineState:p]; [e setBuffer:x offset:0 atIndex:2]; [e setBuffer:y offset:0 atIndex:3]; [e setBytes:&mp length:16 atIndex:4]; [e setBytes:st length:8 atIndex:5];
            for (int c = 0; c < copies; c++) { [e setBuffer:W offset:c * wb atIndex:0]; [e setBuffer:S offset:c * sb atIndex:1];
                [e dispatchThreadgroups:MTLSizeMake((rows + 4 * nsg - 1) / (4 * nsg), 1, 1) threadsPerThreadgroup:MTLSizeMake(32 * nsg, 1, 1)]; }
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("%s\n", cb.error.description.UTF8String); exit(1); }
            best = std::min(best, cb.GPUEndTime - cb.GPUStartTime);
        }
        if (best < bestAll) { bestAll = best; bestS = nsg; }
    }
    // check the last copy
    const uint8_t* w = (uint8_t*)W.contents + (copies - 1) * wb; const __fp16* s = (__fp16*)S.contents + (copies - 1) * (sb / 2); double worst = 0;
    for (int v = 0; v < N; v++) for (uint32_t i = 0; i < rows; i += std::max(1u, rows / 300)) {
        double a = 0, mag = 0; for (uint32_t c = 0; c < cols; c++) { size_t k = (size_t)i * cols + c; int code = B == 4 ? ((w[k / 2] >> (4 * (k & 1))) & 15) - 8 : (int8_t)w[k];
            double t = (double)code * s[k / 32] * X[v * xs + c]; a += t; mag += fabs(t); }
        worst = std::max(worst, fabs(a - ((float*)y.contents)[v * ys + i]) / mag);
    }
    bool ok = worst < TOL; if (!ok) bad++;
    printf("gemv %6ux%-5u x%d %d-bit  %7.3f ms per matrix  %6.1f GB/s  (simd groups %d)  worst error %.1e %s\n", rows, cols, N, B, bestAll * 1e3 / copies, (wb + sb) * copies / bestAll / 1e9, bestS, worst, ok ? "ok" : "WRONG");
}

static void matmat(NSString* name, id<MTLBuffer> W, id<MTLBuffer> S, uint32_t N, int B, uint32_t rows, uint32_t cols, int copies, int reps) {
    auto p = pso(name); uint32_t xs = cols, ys = rows; auto x = [dev newBufferWithLength:(size_t)xs * (N + 32) * 4 options:0], y = [dev newBufferWithLength:(size_t)ys * (N + 32) * 4 options:0];
    float* X = (float*)x.contents; std::mt19937 r(1); std::normal_distribution<float> nd; for (uint32_t i = 0; i < N * cols; i++) X[i] = nd(r);
    size_t wb = (size_t)rows * cols * B / 8, sb = (size_t)rows * cols / 32 * 2; uint32_t mp[8] = {rows, cols, N, xs, ys}; double best = 1e9; bool f2 = [name hasPrefix:@"few2"], f1 = !f2 && [name hasPrefix:@"few"];
    for (int k = 0; k < reps; k++) @autoreleasepool { auto cb = [q commandBufferWithUnretainedReferences]; auto e = [cb computeCommandEncoder]; [e setComputePipelineState:p]; [e setBuffer:x offset:0 atIndex:2]; [e setBuffer:y offset:0 atIndex:3]; [e setBytes:mp length:32 atIndex:4];
        [e setThreadgroupMemoryLength:4096 atIndex:0]; if (!f2) { [e setThreadgroupMemoryLength:2048 atIndex:1]; [e setThreadgroupMemoryLength:8192 atIndex:2]; }
        for (int c = 0; c < copies; c++) { [e setBuffer:W offset:c * wb atIndex:0]; [e setBuffer:S offset:c * sb atIndex:1]; if (f2) [e dispatchThreadgroups:MTLSizeMake(rows / 64, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)]; else [e dispatchThreadgroups:MTLSizeMake(rows / 64, f1 ? 1 : (N + 31) / 32, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)]; }
        [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("%s\n", cb.error.description.UTF8String); exit(1); } best = std::min(best, cb.GPUEndTime - cb.GPUStartTime); }
    const uint8_t* w = (uint8_t*)W.contents + (copies - 1) * wb; const __fp16* s = (__fp16*)S.contents + (copies - 1) * (sb / 2); double worst = 0;
    for (uint32_t v = 0; v < N; v += std::max(1u, N / 7)) for (uint32_t i = 0; i < rows; i += std::max(1u, rows / 100)) { double a = 0, mag = 0; for (uint32_t c = 0; c < cols; c++) { size_t k = (size_t)i * cols + c; int code = B == 4 ? ((w[k / 2] >> (4 * (k & 1))) & 15) - 8 : (int8_t)w[k]; double t = (double)code * s[k / 32] * X[v * xs + c]; a += t; mag += fabs(t); }
        worst = std::max(worst, fabs(a - ((float*)y.contents)[v * ys + i]) / mag); }
    bool ok = worst < TOL; if (!ok) bad++; printf("%-8s %6ux%-5u x%-3u %d-bit  %7.3f ms per matrix  %6.1f GB/s  %.2f Tmad/s  worst error %.1e %s\n", name.UTF8String, rows, cols, N, B, best * 1e3 / copies, (wb + sb) * copies / best / 1e9, (double)rows * cols * N * copies / best / 1e12, worst, ok ? "ok" : "WRONG");
}
static void wide8(id<MTLBuffer> W, id<MTLBuffer> S, uint32_t N, uint32_t rows, uint32_t cols, int copies, int NT, int NS) {
    auto p = pso([NSString stringWithFormat:@"wide_%d_%d", NT, NS]); uint32_t xs = cols, ys = rows; auto x = [dev newBufferWithLength:(size_t)xs * 8 * 4 options:0], y = [dev newBufferWithLength:(size_t)ys * 8 * 4 options:0]; float* X = (float*)x.contents; std::mt19937 r(1); std::normal_distribution<float> nd; for (uint32_t i = 0; i < N * cols; i++) X[i] = nd(r);
    size_t wb = (size_t)rows * cols / 2, sb = (size_t)rows * cols / 16; uint32_t mp[8] = {rows, cols, N, xs, ys}; double best = 1e9;
    for (int k = 0; k < 5; k++) @autoreleasepool { auto cb = [q commandBufferWithUnretainedReferences]; auto e = [cb computeCommandEncoder]; [e setComputePipelineState:p]; [e setBuffer:x offset:0 atIndex:2]; [e setBuffer:y offset:0 atIndex:3]; [e setBytes:mp length:32 atIndex:4]; [e setThreadgroupMemoryLength:NT * NS * 256 atIndex:0];
        for (int c = 0; c < copies; c++) { [e setBuffer:W offset:c * wb atIndex:0]; [e setBuffer:S offset:c * sb atIndex:1]; [e dispatchThreadgroups:MTLSizeMake(rows / (8 * NT), 1, 1) threadsPerThreadgroup:MTLSizeMake(32 * NS, 1, 1)]; } [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("%s\n", cb.error.description.UTF8String); exit(1); } best = std::min(best, cb.GPUEndTime - cb.GPUStartTime); }
    const uint8_t* w = (uint8_t*)W.contents + (copies - 1) * wb; const __fp16* s = (__fp16*)S.contents + (copies - 1) * (sb / 2); double worst = 0;
    for (uint32_t v = 0; v < N; v++) for (uint32_t i = 0; i < rows; i += std::max(1u, rows / 100) | 1) { double a = 0, mag = 0; for (uint32_t c = 0; c < cols; c++) { size_t k = (size_t)i * cols + c; double t = (double)(((w[k / 2] >> (4 * (k & 1))) & 15) - 8) * s[k / 32] * X[v * xs + c]; a += t; mag += fabs(t); } worst = std::max(worst, fabs(a - ((float*)y.contents)[v * ys + i]) / mag); }
    bool ok = worst < TOL; if (!ok) bad++; printf("wide_%d_%d %6ux%-5u x%u  %7.3f ms per matrix  %6.1f GB/s  %.2f Tmad/s  worst error %.1e %s\n", NT, NS, rows, cols, N, best * 1e3 / copies, (wb + sb) * copies / best / 1e9, (double)rows * cols * N * copies / best / 1e12, worst, ok ? "ok" : "WRONG");
}
static void roundtrips() {
    auto f = pso(@"flag_kernel"); auto b = [dev newBufferWithLength:4096 options:0]; volatile uint32_t* F = (uint32_t*)b.contents;
    auto enc = [&](id<MTLCommandBuffer> cb, uint32_t v, int off) { auto e = [cb computeCommandEncoder]; [e setComputePipelineState:f]; [e setBuffer:b offset:off atIndex:0]; [e setBytes:&v length:4 atIndex:1];
        [e dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; [e endEncoding]; };
    const int N = 300; std::vector<double> t;
    for (int i = 0; i < N; i++) @autoreleasepool { double a = now(); auto cb = [q commandBufferWithUnretainedReferences]; enc(cb, i, 0); [cb commit]; [cb waitUntilCompleted]; t.push_back(now() - a); }
    std::sort(t.begin(), t.end()); printf("commit + waitUntilCompleted: median %.0f us\n", t[N / 2] * 1e6);
    // One command buffer: GPU signals, the CPU answers, the GPU goes on. 100 trips per buffer.
    for (int spin = 0; spin < 2; spin++) @autoreleasepool {
        auto ev = [dev newSharedEvent]; auto cb = [q commandBufferWithUnretainedReferences]; const int M = 100; int late = 0; F[16] = 0;
        for (int i = 0; i < M; i++) { enc(cb, i + 1, 64); [cb encodeSignalEvent:ev value:2 * i + 1]; [cb encodeWaitForEvent:ev value:2 * i + 2]; } enc(cb, 7, 0);
        [cb commit];
        for (int i = 0; i < M; i++) { if (spin) { double a = now(); while (F[16] != (uint32_t)i + 1 && now() - a < 0.002) {} if (F[16] != (uint32_t)i + 1) late++; } while (ev.signaledValue < (uint64_t)2 * i + 1) {} ev.signaledValue = 2 * i + 2; }
        [cb waitUntilCompleted]; printf("shared event there and back, CPU polling (%s): %.0f us per trip, flag not visible %d times\n", spin ? "memory flag first" : "event value", (cb.GPUEndTime - cb.GPUStartTime) / M * 1e6, late);
    }
    // Chain of command buffers, each waiting for an event the CPU sets after polling the previous one's flag in memory.
    @autoreleasepool { auto ev = [dev newSharedEvent]; const int M = 50; F[16] = 0; std::vector<id<MTLCommandBuffer>> cbs;
        for (int i = 0; i < M; i++) { auto cb = [q commandBufferWithUnretainedReferences]; if (i) [cb encodeWaitForEvent:ev value:i]; enc(cb, i + 1, 64); [cb commit]; cbs.push_back(cb); }
        int early = 0; for (int i = 0; i < M - 1; i++) { { double a = now(); while (F[16] != (uint32_t)i + 1 && now() - a < 0.002) {} } if (cbs[i].status != MTLCommandBufferStatusCompleted) early++; ev.signaledValue = i + 1; }
        [cbs.back() waitUntilCompleted]; printf("chain of command buffers, CPU polls memory: %.0f us per trip; flag seen before completion: %d of %d\n", (cbs.back().GPUEndTime - cbs[0].GPUStartTime) / M * 1e6, early, M - 1); }
    @autoreleasepool { const int M = 100; auto cb = [q commandBufferWithUnretainedReferences]; auto e = [cb computeCommandEncoder]; [e setComputePipelineState:f]; [e setBuffer:b offset:0 atIndex:0];
        for (uint32_t i = 0; i < M * 10; i++) { [e setBytes:&i length:4 atIndex:1]; [e dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)]; }
        [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; printf("dependent tiny kernels in one encoder: %.2f us each\n", (cb.GPUEndTime - cb.GPUStartTime) / (M * 10) * 1e6); }
}

int main(int argc, char** argv) { @autoreleasepool { setvbuf(stdout, nullptr, _IOLBF, 0);
    dev = MTLCreateSystemDefaultDevice(); q = [dev newCommandQueue]; NSError* er = nil; NSString* src = [NSString stringWithContentsOfFile:@"src/kernels.metal" encoding:NSUTF8StringEncoding error:&er];
    auto o = [MTLCompileOptions new]; o.mathMode = MTLMathModeSafe; double t = now(); lib = [dev newLibraryWithSource:src options:o error:&er]; if (!lib) { printf("%s\n", er.description.UTF8String); return 1; } printf("kernels compiled in %.2f s\n", now() - t);
    roundtrips();
    size_t wn = 700u << 20, sn = 100u << 20; auto W = [dev newBufferWithLength:wn options:0], S = [dev newBufferWithLength:sn options:0]; std::mt19937_64 r(3);
    for (size_t i = 0; i < wn / 8; i++) ((uint64_t*)W.contents)[i] = r(); for (size_t i = 0; i < sn / 2; i++) ((__fp16*)S.contents)[i] = 0.001f + (r() & 1023) * 1e-5f;
    if (argc > 1 && !strcmp(argv[1], "wide")) { struct { uint32_t r, c; int k; } z[] = {{248320, 4096, 1}, {12288, 4096, 12}, {4096, 12288, 12}, {4096, 4096, 30}, {1024, 4096, 60}}; for (auto& t : z) { matmat(@"few_b4", W, S, 8, 4, t.r, t.c, t.k, 5); for (auto& g : std::vector<std::pair<int, int>>{{2, 4}, {2, 8}, {4, 2}, {4, 4}, {4, 8}, {8, 2}, {8, 4}}) wide8(W, S, 8, t.r, t.c, t.k, g.first, g.second); wide8(W, S, 3, t.r, t.c, t.k, 4, 4); } printf(bad ? "%d WRONG\n" : "all correct\n", bad); return bad != 0; }
    if (argc > 1) { for (int n : {4, 8}) { matmat(@"few_b4", W, S, n, 4, 262144, 2816, 1, 4); matmat(@"few_b4", W, S, n, 4, 4096, 2816, 30, 5); matmat(@"few_b4", W, S, n, 4, 704, 2816, 200, 5); matmat(@"few_b4", W, S, n, 4, 2816, 704, 200, 5); }
        for (int n : {32, 256}) { matmat(@"mm_b4", W, S, n, 4, 4096, 2816, 8, 4); matmat(@"mm_b4", W, S, n, 4, 704, 2816, 20, 4); matmat(@"mm_b4", W, S, n, 4, 2816, 704, 20, 4); matmat(@"mm_b8", W, S, n, 8, 2816, 2112, 8, 4); } printf(bad ? "%d WRONG\n" : "all correct\n", bad); return bad != 0; }
    for (int n : {1, 2, 3, 4}) { gemv(W, S, n, 4, 262144, 2816, 1, 4); gemv(W, S, n, 4, 4096, 2816, 30, 5); gemv(W, S, n, 4, 704, 2816, 200, 5); gemv(W, S, n, 4, 2816, 704, 200, 5); gemv(W, S, n, 8, 2816, 2112, 40, 5); }
    printf(bad ? "%d WRONG\n" : "all correct\n", bad); return bad != 0;
} }

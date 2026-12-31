// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// What kind of model this is. Every converted model describes itself in the "arch" block of its index.json; one model per process.
#pragma once
#import <Foundation/Foundation.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

static const int MAXN = 8, MAXE = 512;                              // most rows per pass (see Model::rows); most experts per layer (256 where the numbers travel in 8 bits)
inline int LAYERS = 0, EXPERTS = 0, DIM = 0, VOCAB = 0, WIDE = 0;   // EXPERTS 0: a dense model; WIDE: width of one expert
inline uint32_t ROW = 0;                                            // distance between rows in the work buffers, in floats
inline size_t STRIDE = 0;                                           // bytes of one expert in experts.bin and in memory
[[noreturn]] inline void die(const std::string& s) { fprintf(stderr, "error: %s\n", s.c_str()); exit(1); }

// Attention: numbers per head, key heads, rotated pairs, window (0 = all), base of the rotation. ownV false: values are the keys. gate: next to each query sits a gate for the output.
struct Mix { uint32_t hd = 0, nkv = 0, nrot = 0, window = 0; double theta = 0; bool ownV = true, gate = false; };
enum Kind { Local, Full, Delta };
struct Arch {
    Mix mix[2]; std::vector<int> kind; int heads = 0, dense = 0, keep = 0; float softcap = 0; std::vector<uint32_t> stop; std::string name, head = "embed_tokens.weight", text = "gemma";       // kind: per layer; keep: rows of a local cache; head: the output matrix
    int shared = 0, ngramLayer = -1; uint32_t ngramEos = 0;      // hyper: width of the shared expert; the layer that reads the n-gram table; the token that ends a text for it
    bool hyper = false;     // Qwen4: four parallel states per token (hyper-connections), experts next to a shared expert, n-gram table on the SSD
    bool moe = false; int top = 8, first = 0; double scale = 1;      // moe: Qwen's kind of layer with experts and a shared expert, all of them in memory (MiniCPM5); top: experts per token; first: layers before it have no experts; scale: factor of the expert weights
    bool plain = false, delta = false;      // plain: Qwen's layer (norm, mixer, norm, SiLU block; no experts). Otherwise Gemma's layer with experts.
    bool nemo = false; std::string blocks;      // Mistral 5 Nano: three streams, blocks of a mixer (M, *) and what follows it (E experts, - dense, or nothing); see nemo.h
    uint32_t whole = UINT32_MAX;     // rows of the context that keep 16 bits per number; later ones have `small` (Qwen4 only). A multiple of 256, at least 2,048: up to there every query looks at everything
    int small = 4;      // 8 or 4 bits per number for the later rows
    bool ends(uint32_t t) const { for (uint32_t s : stop) if (s == t) return true; return false; }
    int last(int k) const { for (int l = LAYERS - 1; l >= 0; l--) if (kind[l] == k) return l; die("the model has no such layer"); }
    void read(const std::string& dir) {
        NSData* d = [NSData dataWithContentsOfFile:@((dir + "/index.json").c_str())]; if (!d) die("no index.json in " + dir); NSDictionary* idx = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil]; NSDictionary* a = [idx isKindOfClass:NSDictionary.class] ? idx[@"arch"] : nil; if (!a) die(dir + " has no description of the model (arch)");
        auto need = [&](NSDictionary* o, NSString* k) -> id { id x = o[k]; if (!x) die("arch: missing " + std::string(k.UTF8String)); return x; }; auto num = [&](NSDictionary* o, NSString* k) { return [need(o, k) doubleValue]; }; auto word = [&](NSString* k, const char* other) { return std::string(a[k] ? [a[k] UTF8String] : other); };
        auto only = [&](NSDictionary* o, NSArray* w) { for (NSString* k in o) if (![w containsObject:k]) die("arch: unknown word " + std::string(k.UTF8String)); };       // a newer model must not run half understood
        if (a[@"blocks"]) { only(a, @[@"name", @"dim", @"vocab", @"blocks", @"stop", @"text", @"stride"]); nemo = delta = true; name = word(@"name", ""); text = word(@"text", ""); blocks = word(@"blocks", ""); DIM = num(a, @"dim"); VOCAB = num(a, @"vocab"); heads = 16; top = 10; scale = 3.16; head = "output.weight"; EXPERTS = 512; WIDE = 4096; ROW = 12288; STRIDE = 3342336; dense = 12288; shared = 4096; mix[1] = {256, 1, 0, 0, 0, true, false};
            for (char c : blocks) { if (c == 'M') kind.push_back(Delta); else if (c == '*') kind.push_back(Full); else if ((c != 'E' && c != '-') || kind.empty()) die("arch: unknown block"); } LAYERS = (int)kind.size(); for (NSNumber* s in need(a, @"stop")) stop.push_back(s.unsignedIntValue); if (DIM != 3072 || !LAYERS || text != "mistral5" || (size_t)num(a, @"stride") != STRIDE) die("arch: these sizes are not supported"); return; }
        only(a, @[@"name", @"dim", @"vocab", @"layers", @"heads", @"pattern", @"mix", @"dense", @"experts", @"softcap", @"stop", @"norms", @"act", @"head", @"text", @"shared", @"ngram"]);
        name = word(@"name", ""); DIM = num(a, @"dim"); VOCAB = num(a, @"vocab"); LAYERS = num(a, @"layers"); heads = num(a, @"heads"); dense = num(a, @"dense"); softcap = num(a, @"softcap"); head = word(@"head", "embed_tokens.weight"); text = word(@"text", "gemma");
        const std::string norms = word(@"norms", "sandwich"), act = word(@"act", "gelu"); hyper = norms == "hyper"; if (hyper) { const char* w = getenv("ENGINE_WHOLE"); const long k = w ? atol(w) : 16384; whole = k <= 0 ? UINT32_MAX : (uint32_t)(std::clamp(k, 2048L, 1L << 20) + 255) / 256 * 256; }      /* ENGINE_WHOLE=0: all of it in 16 bits */ if (const char* s = getenv("ENGINE_SMALL")) small = atoi(s) == 8 ? 8 : 4; NSDictionary* e = a[@"experts"]; moe = norms == "pre" && e; plain = norms == "pre" && !e; if (hyper) { shared = num(a, @"shared"); NSDictionary* g = need(a, @"ngram"); only(g, @[@"layer", @"eos"]); ngramLayer = num(g, @"layer"); if (ngramLayer < 1) die("arch: the n-gram table must come after the first layer"); ngramEos = num(g, @"eos"); if (DIM != 2048 || shared != 512 || !e || dense) die("arch: these sizes are not supported"); }
        if ((!plain && !moe && !hyper && norms != "sandwich") || act != (plain || moe || hyper ? "silu" : "gelu") || plain == (e != nil) || (text != "gemma" && text != "chatml" && text != "chatml4" && text != "minicpm5") || moe != (text == "minicpm5")) die("arch: this combination is not supported");
        if (e) { only(e, @[@"n", @"width", @"stride", @"top", @"first", @"score", @"scale"]); EXPERTS = num(e, @"n"); WIDE = num(e, @"width"); if (moe) { top = num(e, @"top"); first = num(e, @"first"); scale = num(e, @"scale"); shared = num(a, @"shared"); if (top != 16 || first != 1 || std::string([need(e, @"score") UTF8String]) != "sigmoid") die("arch: these experts are not supported"); } else if (e[@"top"] || e[@"first"] || e[@"score"] || e[@"scale"]) die("arch: these experts are not supported"); } NSDictionary* mx = need(a, @"mix"); only(mx, @[@"local", @"full", @"delta"]);
        for (int k = 0; k < 2; k++) if (NSDictionary* m = mx[k ? @"full" : @"local"]) { only(m, @[@"hd", @"kv", @"rotate", @"window", @"theta", @"own_v", @"gate", @"v_norm", @"qk_norm"]); if ((m[@"qk_norm"] ? [m[@"qk_norm"] boolValue] : true) == moe) die("arch: this attention is not supported"); mix[k] = {(uint32_t)num(m, @"hd"), (uint32_t)num(m, @"kv"), (uint32_t)num(m, @"rotate"), (uint32_t)num(m, @"window"), num(m, @"theta"), (bool)num(m, @"own_v"), (bool)[m[@"gate"] boolValue]};
                if ((m[@"v_norm"] ? [m[@"v_norm"] boolValue] : true) == (plain || moe || hyper) || mix[k].gate != (plain || moe || hyper) || mix[k].hd != (moe ? 128 : k && !plain && !hyper ? 512 : 256)) die("arch: this attention is not supported"); ROW = std::max(ROW, heads * mix[k].hd * (mix[k].gate ? 2 : 1)); }
        if (NSDictionary* m = mx[@"delta"]) { delta = true; only(m, @[@"key_heads", @"value_heads", @"hd", @"conv"]); if (!(plain || hyper) || num(m, @"key_heads") != 16 || num(m, @"value_heads") != 32 || num(m, @"hd") != 128 || num(m, @"conv") != 4) die("arch: this delta net is not supported"); ROW = std::max(ROW, 8192u); }
        NSArray* p = need(a, @"pattern"); if (!p.count) die("arch: empty pattern"); for (int l = 0; l < LAYERS; l++) { NSString* s = p[l % p.count]; if (!mx[s]) die("arch: unknown layer"); kind.push_back([s isEqualToString:@"full"] ? Full : [s isEqualToString:@"delta"] ? Delta : Local); } for (NSNumber* s in need(a, @"stop")) stop.push_back(s.unsignedIntValue);
        ROW = std::max<uint32_t>(ROW, (std::max(DIM, dense) + 255) / 256 * 256); keep = mix[0].window + 256; STRIDE = (3 * ((size_t)WIDE * DIM / 2 + (size_t)WIDE * (DIM / 32) * 2) + 16383) / 16384 * 16384;        // three matrices of 4 bits, then one half per 32 weights; whole pages
        if (DIM % 256 || WIDE % 64 || dense % 32 || EXPERTS > 256 || EXPERTS % 32 || (hyper && EXPERTS != 256) || heads != (moe ? 32 : 16) || (moe && (mix[1].nrot != 64 || shared % 256 || shared > (int)ROW)) || !mix[1].hd || mix[1].window || softcap < 0) die("arch: these sizes are not supported"); if (e && (size_t)[need(e, @"stride") unsignedLongLongValue] != STRIDE) die("arch: the experts have an unexpected size");
    }
    // The same sizes for the kernels (a dense model gets sizes for the expert kernels that it never uses).
    std::string defines() const { char s[700]; snprintf(s, sizeof s, "#define ARCH_HEADS %d\n#define ARCH_TOP %d\n#define ARCH_SCALE float(%.17g)\n#define ARCH_DIM %d\n#define ARCH_ROW %u\n#define ARCH_EXPERTS %d\n#define ARCH_WIDE %d\n#define ARCH_ROOT float(%.17g)\n#define ARCH_UNROOT float(%.17g)\n#define ARCH_WHOLE %uu\n#define ARCH_SMALL %d\n%s", heads, top, scale, DIM, ROW, EXPERTS ? EXPERTS : 128, WIDE ? WIDE : 64, plain || moe || hyper ? 1.0 : sqrt((double)DIM), 1 / sqrt((double)DIM), whole, small, plain || moe ? "#define ARCH_SILU\n" : hyper ? "#define ARCH_SILU\n#define ARCH_HYPER\n" : ""); return s; }
};
inline Arch arch;

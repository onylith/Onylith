// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// src/stats.h alone: no torn snapshot with readers at full speed, the cost of a hook, and the two texts with a hostile model name.  test_stats WRITES
#include "../src/stats.h"
#include <cstdlib>
#include <mutex>
#include <vector>
using namespace stats; static int bad = 0;
static void ok(const char* what, bool x) { printf("%s %s\n", x ? "ok   " : "WRONG", what); bad += !x; }
int main(int c, char** v) {
    const uint64_t N = c > 1 ? strtoull(v[1], nullptr, 10) : 10000000;
    {   struct Big { uint64_t x[130]; }; static Board<Big> b; std::atomic<bool> go{true}; std::atomic<uint64_t> torn{0}, seen{0}, gaveUp{0}, back{0}; std::vector<std::thread> r;
        for (int k = 0; k < 4; k++) r.emplace_back([&] { uint64_t last = 0; Big g; while (go) { if (!b.get(g)) { gaveUp++; continue; } seen++; for (int i = 1; i < 130; i++) if (g.x[i] != g.x[0] * (i + 1)) { torn++; break; } if (g.x[0] < last) back++; last = g.x[0]; } });
        std::mutex m; auto w = [&](uint64_t part) { for (uint64_t i = 0; i < N / 2; i++) { std::lock_guard<std::mutex> l(m); static uint64_t n = 0; n++; Big g; for (int j = 0; j < 130; j++) g.x[j] = n * (j + 1); b.put(g); (void)part; } };      // two writers in turn, as with the server's lock
        std::thread a(w, 0), d(w, 1); a.join(); d.join(); go = false; for (auto& t : r) t.join(); printf("%llu writes, %llu reads, %llu torn, %llu went back, %llu gave up\n", N, (uint64_t)seen, (uint64_t)torn, (uint64_t)back, (uint64_t)gaveUp); ok("no torn snapshot", !torn && !back && seen > 0); }
    {   Live l(28); Counters k; const int R = (int)std::min<uint64_t>(N, 200000); double t = secs(); for (int i = 0; i < R; i++) { k.uses += 9; l.guessed(k); l.word(false, false, true); l.round(3, 2, k); } const double ns = (secs() - t) / R * 1e9; printf("a round with all its hooks: %.0f ns; snapshot of %zu bytes, history %zu\n", ns, sizeof(Shot), sizeof(Past)); ok("at most 2 microseconds a round", ns < 2000 || N < 1000000); }
    {   Live l(4); Counters k; k.uses = 1000; k.io = 5; const double t0 = secs(); l.begin(t0 - 0.7, 100, k, 2); l.found(60, 20); l.start(40); l.tick(60, 1); Shot s; l.get(s); ok("progress inside a batch", s.done == 80 && s.phase == Reading); l.tick(60, -1); l.get(s); ok("progress never falls", s.done == 80); l.read(40, 100, k, 2.5); l.writing(k); l.first(); l.word(true, false, false);
        k.io += .25; k.uses += 5; l.guessed(k); k.io += .5; k.gpu += 1; k.uses += 10; k.misses += 3; k.skips += 2; k.earlyUsed++; l.round(4, 3, k); l.get(s); const Write& w = s.now.w; ok("a round", w.out == 4 && w.thought == 1 && w.drafted == 3 && w.accepted == 2 && w.chosen == 17 && w.misses == 3 && w.skipped == 2 && w.ahead == 1 && w.ioMain == .5 && w.io == .75 && w.span == 1); ok("the prompt", s.now.r.kept == 40 && s.now.r.disk == 20 && s.now.r.tokens == 40 && s.read.io == .5 && s.done == 100);
        l.end(Stop); { Live::Ask a{&l}; l.prepare(k, 3); l.found(90, 0); l.read(7, 97, k, 3); } l.get(s); ok("preparing is counted apart", s.tidy.tokens == 7 && s.read.tokens == 40 && s.phase == Idle && s.ended[Stop] == 1 && s.ended[Cancelled] == 0 && s.now.r.tokens == 40);
        l.begin(secs(), 5, k, 3); { Live::Ask a{&l}; } try { Live::Ask a{&l}; l.begin(secs(), 5, k, 3); throw 1; } catch (int) {} l.get(s); ok("left and gone wrong", s.ended[Cancelled] == 1 && s.ended[Error] == 1 && !s.open); for (int i = 0; i < 30; i++) { l.begin(secs(), 1, k, 3); l.end(Length); } l.get(s);
        About a; a.name = "\"><img src=x onerror=alert(1)>\n\\end"; a.guesser = "mtp"; a.streams = a.experts = a.guesses = true; Past p; l.get(p); Machine m; m.thermal = 1; if (c > 2) { FILE* f = fopen(v[2], "w"); fputs(metrics(s, a, m, 2, 3).c_str(), f); fclose(f); f = fopen(v[3], "w"); fputs(data(s, p, a, m, 2, 3).c_str(), f); fclose(f); } }
    puts(bad ? "WRONG" : "OK"); return bad != 0; }

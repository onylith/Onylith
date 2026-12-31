// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// How many experts the engine keeps in memory on Macs of other sizes, asked of its own rule (src/room.h). No model is loaded. tests/test_places.sh builds and runs it.
#include "room.h"
static int bad = 0; static void ok(const char* what, bool good, const std::string& more = "") { bad += !good; printf("%s %s  %s\n", good ? "ok   " : "WRONG", what, more.c_str()); }
// The real sizes: bytes of an expert, of the file that is read whole, and of everything but the experts
struct M { const char* name; double each, file, base, perToken; int experts, cap; double rest(int ctx) const { return base + ctx * perToken - (perToken == 21450 ? std::max(0.0, ctx - 16384.0) * 14720 : 0); }
    room::Ask ask(int ctx) const { room::Ask a; a.rest = rest(ctx); a.need = std::max(file + 1e9, a.rest); a.each = each; a.experts = experts; a.before = !experts ? 0 : cap ? cap : (int)std::max(0.0, (.92 * 12.72e9 - a.rest) / each); a.few = std::max(160, a.before / 2); return a; } };
int main() {
    const M q{"Qwen4", 1769472, 1874695680, 2.50e9, 21450, 10240, (int)(2700.0 * 3358720 / 1769472)}, g{"Gemma", 3358720, 1631467008, 2.50e9, 24000, 3840, 2700}, m{"Mistral", 3342336, 3220849670, 3220849670 + .6e9, 12000, 14848, 0};
    const double GiB = 1073741824.0, L16 = 12713115648.0;
    auto n = [&](const M& x, int ctx, double gb, double limit, double busy, double others = 0, double own = 0) { return room::places(gb * GiB, busy, others, limit, x.ask(ctx), own); };
    auto old = [&](const M& x, int ctx, double limit) { const auto a = x.ask(ctx); return (int)std::max(0.0, std::min({x.cap ? 2700.0 * 3358720 / x.each : 1e9, (double)x.experts, (.92 * limit - a.rest) / x.each})); };      // 1.2.1
    auto need = [&](const M& x, int ctx, int k) { return x.ask(ctx).need + k * x.each; };
    bool same = true; for (auto x : {q, g, m}) for (int ctx : {2048, 4096, 16384, 40960, 200000, 500000}) for (double busy : {2e9, 5e9, 12e9}) for (double other : {0.0, 2e9, 7.6e9}) if (&x != &m || ctx < 60000) if (x.rest(ctx) < 9e9) same &= n(x, ctx, 16, L16, busy, other) == old(x, ctx, L16);
    ok("16 GB: exactly as before, whatever else is open", same);
    // limits that Apple gives: about two thirds to three quarters of the memory
    struct Mac { double gb, limit; }; const std::vector<Mac> macs{{18, 12.9e9}, {24, 17.18e9}, {24, 19.07e9}, {32, 22.9e9}, {36, 28.99e9}, {48, 38.65e9}, {64, 51.5e9}, {96, 77.3e9}, {128, 110e9}, {512, 498e9}};
    struct Run { const M& x; int ctx; }; const std::vector<Run> runs{{q, 16384}, {q, 500000}, {g, 16384}, {m, 16384}};
    bool top = true, free6 = true, graphics = true; for (auto c : macs) for (auto r : runs) for (double extra = 0; extra < 12.1e9; extra += 1e9) {
        const double busy = 3e9 + extra; const int k = n(r.x, r.ctx, c.gb, c.limit, busy), was = std::min(r.x.ask(r.ctx).before, old(r.x, r.ctx, c.limit)); const double u = need(r.x, r.ctx, k);
        if (!extra && c.gb < 100) printf("      %3.0f GB  %-8s %6d tokens: %5d of %5d experts, engine %.1f GB, left %.1f GB\n", c.gb, r.x.name, r.ctx, k, r.x.experts, u / 1e9, (c.gb * GiB - u) / 1e9);
        top &= k >= was && k <= r.x.experts && r.x.rest(r.ctx) + k * r.x.each <= .92 * c.limit + 1; if (k > was) { free6 &= c.gb * GiB - busy - u >= room::LEAVE - 1; graphics &= u + extra <= .92 * c.limit + 1; } }
    ok("never fewer than a Mac with 16 GB, never above Apple's limit less 8%", top); ok("more than that only with 6 GB left", free6); ok("and only when the graphics chip has room for the other AI program too", graphics);
    ok("32 GB: Qwen4 uses more than before", n(q, 500000, 32, 22.9e9, 3e9) > 1.5 * q.cap); ok("64 GB: every expert in memory", n(q, 500000, 64, 51.5e9, 4e9) == 10240 && n(g, 16384, 64, 51.5e9, 4e9) == 3840);
    // the second engine: what it chooses always fits, and it goes below the old number only when that would be refused
    const M o{"Ornith", 1, 0, 7.63e9, 0, 0, 0}; int pairs = 0, fit = 0, lost = 0; bool good = true; std::string gone; for (double extra : {0.0, 3e9, 5e9}) for (auto c : macs) if (c.gb > 20) for (auto a : {Run{q, 500000}, Run{q, 16384}, Run{g, 16384}, Run{m, 16384}, Run{o, 0}}) for (auto b : {Run{q, 500000}, Run{q, 16384}, Run{g, 16384}, Run{m, 16384}, Run{o, 0}}) {
        const double first = a.x.experts ? need(a.x, a.ctx, n(a.x, a.ctx, c.gb, c.limit, 3e9)) : 7.63e9, before = a.x.experts ? need(a.x, a.ctx, old(a.x, a.ctx, c.limit)) : 7.63e9;
        const bool plain = !b.x.experts; const int k = plain ? 0 : n(b.x, b.ctx, c.gb, c.limit, 3e9 + extra + first, first), low = plain ? 0 : std::min(b.x.ask(b.ctx).before, old(b.x, b.ctx, c.limit)); const double all = first + (plain ? 7.63e9 : need(b.x, b.ctx, k)); const bool runsNow = all <= c.limit, ran = before + (plain ? 7.63e9 : need(b.x, b.ctx, old(b.x, b.ctx, c.limit))) <= c.limit;
        if (!extra) { pairs++; fit += runsNow; } good &= k <= low ? k == low || (all + extra <= .92 * c.limit + 1 && first + need(b.x, b.ctx, low) > c.limit) : all + extra <= .92 * c.limit + 1; if (!extra && ran && !runsNow) { lost++; gone += "\n        " + std::to_string((int)c.gb) + " GB: " + a.x.name + " " + std::to_string(a.ctx) + ", then " + b.x.name + " " + std::to_string(b.ctx); } }
    ok("a second engine takes what is left, with 8% free, or starts not at all", good, std::to_string(fit) + " of " + std::to_string(pairs) + " pairs fit; in 1.2.1 these did too, and now only with ENGINE_MEMORY for the first: " + std::to_string(lost) + gone);
    // the user's own limit
    const int free = n(q, 500000, 32, 22.9e9, 3e9); bool mine = true; for (auto r : runs) for (double w : {9e9, 14e9, 16e9}) { const int k = n(r.x, r.ctx, 32, 22.9e9, 3e9, 0, w); mine &= k > 0 && need(r.x, r.ctx, k) <= w; }
    ok("the user's own limit counts", mine); ok("a limit above what fits changes nothing", n(q, 500000, 32, 22.9e9, 3e9, 0, 100e9) == free); ok("a limit that is too small gives none, not a negative number", n(q, 500000, 32, 22.9e9, 3e9, 0, 1e9) == 0);
    // choosing and promising in one step, on a pretended Mac; nothing is really taken
    char dir[] = "/tmp/places-XXXXXX"; if (!mkdtemp(dir)) return 1; const std::string D = dir; setenv("ENGINE_ROOM", dir, 1); setenv("ENGINE_PATIENCE", "8", 1); unsetenv("ENGINE_MEMORY");
    auto promise = [&](int pid, double x) { const int fd = open((D + "/engine-" + std::to_string(pid)).c_str(), O_RDWR | O_CREAT, 0644); flock(fd, LOCK_EX); dprintf(fd, "%.0f\n", x); return fd; };
    auto start = [&](const room::Ask& a, double limit, double gb) { int p[2]; pipe(p); fflush(stdout); const pid_t c = fork(); if (!c) { for (int i = 3; i < 64; i++) if (i != p[1]) close(i);      // or it would hold the pretended promises too
        freopen("/dev/null", "w", stdout); freopen("/dev/null", "w", stderr); const int k = room::take(a, limit, gb * GiB); write(p[1], &k, sizeof k); usleep(7000000); _exit(0); } close(p[1]); return p[0]; };
    auto got = [](int fd) { int k = -1; if (read(fd, &k, sizeof k) != sizeof k) k = -1; return k; };
    const auto Q = q.ask(500000), G = g.ask(16384);
    { const int a = got(start(Q, 51.5e9, 64)); ok("a Mac with 64 GB: take() gives every expert", a == 10240, std::to_string(a)); sleep(7); }
    { const int fd = start(Q, 38.65e9, 48), fe = start(G, 38.65e9, 48); const int a = got(fd), b = got(fe); ok("two at the same moment on 48 GB: both start, and together they fit", a > 0 && b > 0 && need(q, 500000, a) + need(g, 16384, b) <= 38.65e9, std::to_string(a) + " and " + std::to_string(b)); sleep(7); }
    { const int f = promise(4242, 24.2e9), fd = start(Q, 38.65e9, 48); usleep(1500000); close(f); const int a = got(fd); ok("the engine before it stops: the new one waits for its memory", a == 10240, std::to_string(a)); }
    { setenv("ENGINE_PATIENCE", "30", 1); const int f = promise(4244, 24.2e9); const int fd = start(Q, 28.99e9, 36); usleep(15600000); ftruncate(f, 0); lseek(f, 0, SEEK_SET); dprintf(f, "%.0f\n", 13e9); usleep(1000000); close(f); const int a = got(fd); ok("also when that takes longer than 15 seconds", a == 10240, std::to_string(a)); setenv("ENGINE_PATIENCE", "8", 1); }
    { const int f = promise(4243, 24.2e9), fd = start(G, 28.99e9, 36); const int a = got(fd); ok("no room beside another engine: it does not start", a == -1); close(f); }
    system(("rm -r " + D).c_str()); puts(bad ? "WRONG" : "ALL OK"); return bad != 0; }

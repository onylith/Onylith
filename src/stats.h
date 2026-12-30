// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Live statistics (--stats on): what the thread that answers has counted, published for other threads without a lock, and written out for Prometheus and for the page.
// Pure C++, no Metal, so that tests/test_stats.cpp can run it alone under ThreadSanitizer. Design: docs/stats/ARCHITECTURE.md. With --stats off no object of this file exists.
#pragma once
#include <algorithm>
#include <array>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <exception>
#include <string>
#include <thread>
#include <type_traits>

// What the model counts in any case.
struct Counters { uint64_t uses = 0, misses = 0, early = 0, earlyUsed = 0, late = 0, taken = 0, tokens = 0, passes = 0, missLayers = 0, skips = 0; double wait = 0, gpu = 0, io = 0; };

namespace stats {
inline double secs() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) * 1e-9; }      // the scale of now() in model.h

// A sequence lock: the writer never waits, a reader that saw half a change tries again. One writer at a time (whoever holds Server::one).
// No atomic_thread_fence on purpose: ThreadSanitizer does not know it. A reader that picks up any newer word synchronises with that store, and so its last look at seq sees the change.
template<class T> class Board {
    static_assert(std::is_trivially_copyable_v<T> && sizeof(T) % 8 == 0); static constexpr size_t N = sizeof(T) / 8;
    alignas(128) std::atomic<uint64_t> seq{0}; alignas(128) std::atomic<uint64_t> w[N]{};
public:
    void put(const T& x) { uint64_t v[N]; memcpy(v, &x, sizeof x); const uint64_t s = seq.load(std::memory_order_relaxed); seq.store(s + 1, std::memory_order_relaxed); for (size_t i = 0; i < N; i++) w[i].store(v[i], std::memory_order_release); seq.store(s + 2, std::memory_order_release); }
    bool get(T& x) const { uint64_t v[N]; for (int k = 0; k < 10000; k++) { const uint64_t s = seq.load(std::memory_order_acquire); if (s & 1) { std::this_thread::yield(); continue; } for (size_t i = 0; i < N; i++) v[i] = w[i].load(std::memory_order_acquire); if (seq.load(std::memory_order_relaxed) == s) { memcpy(&x, v, sizeof x); return true; } } return false; }
};

enum Phase : uint64_t { Idle, Reading, Thinking, Writing, Tool, Preparing };
enum End : uint64_t { Stop, Length, Tools, Cancelled, Error, ENDS };
inline const char* const PHASES[] = {"idle", "reading", "thinking", "writing", "tool", "preparing"};
inline const char* const ENDINGS[] = {"stop", "length", "tool_calls", "cancelled", "error"};
inline constexpr double LE[] = {0.5, 1, 2, 4, 7, 10, 15, 20, 30, 60, 120, 300}; inline constexpr int BUCKETS = sizeof LE / sizeof *LE;
inline constexpr int HISTORY = 20;

// Only members of 8 bytes from here on: they are copied word by word.
struct Read { uint64_t tokens, kept, disk; double seconds, io; };      // tokens: computed; kept: still in memory; disk: loaded from the SSD
struct Write { uint64_t out, thought, rounds, drafted, accepted, chosen, misses, ahead, skipped; double seconds, guess, span, ioMain, io; };      // guess: the time before the main pass, its own SSD wait included; ioMain: SSD wait of the main pass; io: of both; ahead: experts that were fetched before they were asked for
struct Answer { uint64_t id, at, prompt, end; double queued, first, answer; Read r; Write w; };      // at: seconds since 1970; first, answer: from the arrival to the first token and to the first word of the answer itself (0: none yet)
struct Shot { double started, phaseSince, done; uint64_t phase, open, answers, ended[ENDS], bucket[BUCKETS + 1]; double firstSum; Answer now; Read read, tidy; Write write; };      // done: progress in the prompt, in tokens; open: an answer is being made
using Past = std::array<Answer, HISTORY>;

class Live {
    Shot s{}; Past past{}; Counters c0{}, cm{}; double io0 = 0, mark = 0, arrived = 0, lastTick = 0; bool prep = false; int batch = 0; Board<Shot> board; Board<Past> old;
    void to(Phase p) { if (s.phase != p) { s.phase = p; s.phaseSince = secs(); } }
    void publish() { board.put(s); }
    template<class F> void both(F f) { f(s.now.w); f(s.write); }      // this answer and everything since the start
public:
    const int sweeps;      // layers the model reports while it reads a prompt
    std::atomic<uint64_t> refused{0}, left{0};      // left: hung up while they waited for their turn
    explicit Live(int sweeps_) : sweeps(std::max(1, sweeps_)) { s.started = (double)time(nullptr); s.phaseSince = secs(); old.put(past); publish(); }
    // --- the thread that answers
    void sync(const Counters& c, double io) { c0 = cm = c; io0 = io; mark = secs(); }      // what was counted until here belongs to nobody
    void begin(double arrived_, int prompt, const Counters& c, double io) { sync(c, io); arrived = arrived_; prep = false; s.now = {}; s.now.id = ++s.answers; s.now.at = (uint64_t)time(nullptr); s.now.prompt = prompt; s.now.queued = mark - arrived; s.done = 0; s.open = 1; to(Reading); publish(); }
    void prepare(const Counters& c, double io) { sync(c, io); prep = true; to(Preparing); publish(); }
    void found(int kept, int disk) { Read& a = prep ? s.tidy : s.read; const uint64_t k = std::max(0, kept - disk); a.kept += k; a.disk += disk; if (!prep) { s.now.r.kept = k; s.now.r.disk = disk; s.done = kept; } publish(); }
    void start(int n) { batch = n; }
    void tick(int before, int sweep) { if (prep) return; const double d = before + (sweep >= 0 ? (double)batch * std::min(sweep + 1, sweeps) / sweeps : 0), t = secs(); if (d <= s.done || t - lastTick < 0.05) return; lastTick = t; s.done = std::min(d, (double)s.now.prompt); publish(); }
    void read(int tokens, int total, const Counters& c, double io) { const double t = secs(); for (Read* a : {prep ? &s.tidy : &s.read, &s.now.r}) { if (prep && a == &s.now.r) break; a->tokens += tokens; a->seconds += t - mark; a->io += io - io0; } io0 = io; c0 = c; mark = t; if (!prep) s.done = std::max(s.done, (double)total); publish(); }
    void writing(const Counters& c) { c0 = cm = c; mark = secs(); }
    void first() { const double t = secs(); both([&](Write& w) { w.out++; w.seconds += t - mark; }); mark = t; if (s.open) { s.now.first = t - arrived; int b = 0; while (b < BUCKETS && s.now.first > LE[b]) b++; s.bucket[b]++; s.firstSum += s.now.first; } to(Writing); publish(); }
    void word(bool thought, bool call, bool answer) { if (thought) both([](Write& w) { w.thought++; }); if (answer && !s.now.answer) s.now.answer = secs() - arrived; to(call ? Tool : thought ? Thinking : Writing); }
    void guessed(const Counters& c) { const double t = secs(); both([&](Write& w) { w.guess += t - mark; }); cm = c; }      // just before the main pass
    void round(int rows, int out, const Counters& c) { const double t = secs(); both([&](Write& w) { w.out += out; w.rounds++; w.drafted += rows - 1; w.accepted += out - 1; w.chosen += c.uses - c0.uses + c.skips - c0.skips; w.misses += c.misses - c0.misses; w.ahead += c.earlyUsed - c0.earlyUsed; w.skipped += c.skips - c0.skips; w.seconds += t - mark; w.span += c.gpu - c0.gpu; w.ioMain += c.io - cm.io; w.io += c.io - c0.io; }); c0 = c; mark = t; publish(); }
    void answered(bool any) { if (s.open && any && !s.now.answer) s.now.answer = secs() - arrived; }      // words that were held back until the end
    void end(End how) { if (!s.open) return; s.open = 0; to(Idle); s.ended[how]++; s.now.end = how; past[(s.now.id - 1) % HISTORY] = s.now; old.put(past); publish(); }
    void idle() { prep = false; to(Idle); publish(); }
    // Lives as long as the lock is held: an answer that was not ended in the normal way was left, or went wrong.
    struct Ask { Live* v; const int n = std::uncaught_exceptions(); ~Ask() { if (v) { v->end(std::uncaught_exceptions() > n ? Error : Cancelled); v->idle(); } } };
    // --- any thread
    bool get(Shot& x) const { return board.get(x); }
    bool get(Past& x) const { return old.get(x); }
};

// ------------------------------------------------------------------ writing it out
struct About { std::string name, guesser; bool fast = false, experts = false, streams = false, guesses = false; int layers = 0, expertLayers = 0, perLayer = 0, perWord = 0, slots = 0, ctx = 0; double expertBytes = 0; };
struct Machine { double footprint = -1, gpu = -1, gpuLimit = -1, swap = -1; int thermal = -1; };      // below 0: not known

inline std::string num(double x) { char b[40]; if (x == (double)(int64_t)x && x > -9e15 && x < 9e15) snprintf(b, sizeof b, "%lld", (long long)x); else snprintf(b, sizeof b, "%.10g", x); return b; }
inline std::string label(const std::string& x) { std::string r; for (char c : x) { if (c == '\\') r += "\\\\"; else if (c == '"') r += "\\\""; else if (c == '\n') r += "\\n"; else if ((unsigned char)c >= 32) r += c; } return r; }
inline std::string quoted(const std::string& x) { std::string r = "\""; char b[8]; for (char c : x) { if (c == '"' || c == '\\') { r += '\\'; r += c; } else if ((unsigned char)c < 32 || c == '<') { snprintf(b, sizeof b, "\\u%04x", c); r += b; } else r += c; } return r + "\""; }

// The Prometheus text format, version 0.0.4.
inline std::string metrics(const Shot& s, const About& a, const Machine& m, int waiting, uint64_t refused) {
    std::string o; o.reserve(8192); auto head = [&](const char* n, const char* type, const char* help) { o += std::string("# HELP ") + n + " " + help + "\n# TYPE " + n + " " + type + "\n"; }; auto row = [&](const std::string& n, double x) { o += n + " " + num(x) + "\n"; }; auto one = [&](const char* n, const char* type, const char* help, double x) { head(n, type, help); row(n, x); };
    one("process_start_time_seconds", "gauge", "Start of the engine, seconds since 1970.", s.started);
    head("onylith_model_info", "gauge", "The model that is loaded; the value is always 1."); row("onylith_model_info{model=\"" + label(a.name) + "\",guesser=\"" + label(a.guesser) + "\",mode=\"" + (a.fast ? "fast" : "exact") + "\"}", 1);
    head("onylith_requests_total", "counter", "Finished requests by how they ended."); for (int i = 0; i < ENDS; i++) row(std::string("onylith_requests_total{outcome=\"") + ENDINGS[i] + "\"}", s.ended[i]);
    one("onylith_requests_rejected_total", "counter", "Requests that were refused: not understood (status 400) or too many waiting (503).", refused);
    one("onylith_requests_running", "gauge", "1 while an answer is being made.", s.open); one("onylith_requests_waiting", "gauge", "Requests that wait for their turn.", waiting);
    head("onylith_prompt_tokens_total", "counter", "Tokens of the prompts, by where they came from."); row("onylith_prompt_tokens_total{source=\"computed\"}", s.read.tokens); row("onylith_prompt_tokens_total{source=\"memory\"}", s.read.kept); row("onylith_prompt_tokens_total{source=\"ssd\"}", s.read.disk);
    one("onylith_read_seconds_total", "counter", "Time spent reading prompts.", s.read.seconds); const Write& w = s.write;
    one("onylith_prepare_seconds_total", "counter", "Time spent preparing the next turn after an answer.", s.tidy.seconds);
    one("onylith_written_tokens_total", "counter", "Tokens written, thinking included.", w.out); one("onylith_thinking_tokens_total", "counter", "Tokens written while thinking; part of the written ones.", w.thought);
    one("onylith_write_seconds_total", "counter", "Time spent writing answers.", w.seconds); one("onylith_write_steps_total", "counter", "Passes of the main model while writing.", w.rounds);
    if (a.guesses) { one("onylith_guessed_tokens_total", "counter", "Tokens guessed ahead by the helper.", w.drafted); one("onylith_guessed_tokens_accepted_total", "counter", "Guessed tokens the main model agreed with.", w.accepted); one("onylith_guess_seconds_total", "counter", "Time spent guessing, waiting included.", w.guess); }
    if (a.streams) { head("onylith_expert_chosen_total", "counter", "Experts the router chose, per layer and pass."); row("onylith_expert_chosen_total{phase=\"write\"}", w.chosen); head("onylith_expert_hits_total", "counter", "Chosen experts already in memory or on their way."); row("onylith_expert_hits_total{phase=\"write\"}", (double)w.chosen - w.skipped - w.misses);
        head("onylith_expert_misses_total", "counter", "Chosen experts that had to be asked from the SSD on the spot."); row("onylith_expert_misses_total{phase=\"write\"}", w.misses); head("onylith_expert_skipped_total", "counter", "Chosen experts left out because they were not in memory."); row("onylith_expert_skipped_total{phase=\"write\"}", w.skipped);
        head("onylith_ssd_wait_seconds_total", "counter", "Time the engine waited for the SSD."); row("onylith_ssd_wait_seconds_total{phase=\"read\"}", s.read.io); row("onylith_ssd_wait_seconds_total{phase=\"write\"}", w.io); }
    head("onylith_time_to_first_token_seconds", "histogram", "Arrival of a request to its first token, thinking included."); uint64_t n = 0; for (int i = 0; i < BUCKETS; i++) row("onylith_time_to_first_token_seconds_bucket{le=\"" + num(LE[i]) + "\"}", n += s.bucket[i]); n += s.bucket[BUCKETS]; row("onylith_time_to_first_token_seconds_bucket{le=\"+Inf\"}", n); row("onylith_time_to_first_token_seconds_sum", s.firstSum); row("onylith_time_to_first_token_seconds_count", n);
    if (m.footprint >= 0) one("onylith_memory_footprint_bytes", "gauge", "Memory macOS counts for the engine.", m.footprint); if (m.gpu >= 0) one("onylith_gpu_memory_allocated_bytes", "gauge", "Memory the engine reserved for the GPU.", m.gpu); if (m.gpuLimit >= 0) one("onylith_gpu_memory_recommended_bytes", "gauge", "The most Apple advises to reserve for the GPU.", m.gpuLimit); if (m.swap >= 0) one("onylith_swap_used_bytes", "gauge", "Swap in use by the whole Mac.", m.swap); if (m.thermal >= 0) one("onylith_thermal_state", "gauge", "Thermal state reported by macOS: 0 nominal, 1 fair, 2 serious, 3 critical.", m.thermal);
    return o; }

// What the page draws. The same snapshot, the same numbers.
inline std::string data(const Shot& s, const Past& past, const About& a, const Machine& m, int waiting, uint64_t refused) {
    std::string o; o.reserve(8192); bool fresh = true; auto key = [&](const char* k) { if (!fresh) o += ','; fresh = false; o += '"'; o += k; o += "\":"; }; auto n = [&](const char* k, double x) { key(k); o += num(x); }; auto b = [&](const char* k, bool x) { key(k); o += x ? "true" : "false"; }; auto t = [&](const char* k, const std::string& x) { key(k); o += quoted(x); }; auto open = [&](const char* k) { key(k); o += '{'; fresh = true; }; auto close = [&] { o += '}'; fresh = false; };
    auto write = [&](const Write& w) { n("out", w.out); n("thought", w.thought); n("write_s", w.seconds); n("rounds", w.rounds); n("drafted", w.drafted); n("accepted", w.accepted); n("chosen", w.chosen); n("misses", w.misses); n("ahead", w.ahead); n("skipped", w.skipped); n("guess_s", w.guess); n("gpu_span_s", w.span); n("ssd_wait_s", w.ioMain); n("ssd_wait_all_s", w.io); };
    auto read = [&](const Read& r) { n("read", r.tokens); n("kept", r.kept); n("from_disk", r.disk); n("read_s", r.seconds); n("read_ssd_s", r.io); };
    auto answer = [&](const Answer& x) { n("id", x.id); n("at", x.at); n("prompt", x.prompt); n("queued_s", x.queued); n("first_s", x.first); n("answer_s", x.answer); read(x.r); write(x.w); };
    o += '{'; n("v", 1); n("started", s.started); open("model"); t("name", a.name); t("guesser", a.guesser); b("fast", a.fast); b("experts", a.experts); b("streams", a.streams); b("guesses", a.guesses); n("layers", a.layers); n("expert_layers", a.expertLayers); n("per_layer", a.perLayer); n("per_word", a.perWord); n("slots", a.slots); n("ctx", a.ctx); n("expert_bytes", a.expertBytes); close();
    open("now"); t("phase", PHASES[std::min<uint64_t>(s.phase, 5)]); n("phase_s", std::max(0.0, secs() - s.phaseSince)); b("open", s.open); n("waiting", waiting); n("done", s.done); answer(s.now); close();
    open("total"); n("answers", s.answers); n("refused", refused); for (int i = 0; i < ENDS; i++) n(ENDINGS[i], s.ended[i]); read(s.read); write(s.write); n("prepare_s", s.tidy.seconds); close();
    open("machine"); if (m.footprint >= 0) n("footprint", m.footprint); if (m.gpu >= 0) n("gpu", m.gpu); if (m.gpuLimit >= 0) n("gpu_limit", m.gpuLimit); if (m.swap >= 0) n("swap", m.swap); if (m.thermal >= 0) n("thermal", m.thermal); close();
    key("answers"); o += '['; uint64_t top = 0; for (auto& x : past) top = std::max(top, x.id); bool any = false; for (uint64_t i = top; i > 0 && top - i < HISTORY; i--) { const Answer& x = past[(i - 1) % HISTORY]; if (x.id != i) continue; if (any) o += ','; any = true; o += '{'; fresh = true; answer(x); t("end", ENDINGS[std::min<uint64_t>(x.end, ENDS - 1)]); close(); } return o + "]}\n"; }
}

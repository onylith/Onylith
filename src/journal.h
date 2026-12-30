// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// The logbook (ENGINE_LOG=folder; off without it): one JSON line for every request, to see afterwards what agent programs did and where time went. tools/logs.py reads it.
// Kinds of lines: start (once per file), begun (a request got its turn), message and tools (each different one once, with the number that requests refer to), request, prepared, refused.
// It holds everything that was asked and answered, so only the user can read it (0700, 0600). The key and the headers are never written.
#pragma once
#include "text.h"
#include <algorithm>
#include <filesystem>
#include <map>
#include <mutex>
#include <regex>
#include <set>
#include <sys/stat.h>
#include <unistd.h>

class Journal {
    std::mutex m; std::string dir; FILE* f = nullptr; size_t size = 0; bool full = false; double again = 0; std::set<std::string> seen; Json first; double lastNo = -1e9; std::map<std::string, uint64_t> unsaid; int part = 0;
    static constexpr size_t EACH = 32u << 20, ALL = 256u << 20; static constexpr uint64_t FREE = 1ull << 30;      // bytes in one file, in all of them, and what stays free on the disk
    static std::string stamp(const char* form) { char b[40]; time_t t = time(nullptr); tm x; localtime_r(&t, &x); strftime(b, sizeof b, form, &x); return b; }
    void open() {
        std::error_code e; if (f) fclose(f); f = nullptr; seen.clear(); size = 0; std::vector<std::filesystem::path> old; size_t sum = 0;      // our own files only, oldest first (the name starts with the time)
        for (auto& x : std::filesystem::directory_iterator(dir, e)) { const std::string n = x.path().filename(); static const std::regex ours("agent-[0-9]{8}-[0-9]{6}-[0-9]{5}-[0-9]{3}\\.jsonl"); if (std::regex_match(n, ours)) { old.push_back(x.path()); sum += x.file_size(e); } }
        std::sort(old.begin(), old.end()); for (auto& p : old) { if (sum + EACH <= ALL) break; const size_t n = std::filesystem::file_size(p, e); if (!e && std::filesystem::remove(p, e)) sum -= n; }
        char tail[40]; snprintf(tail, sizeof tail, "-%05d-%03d.jsonl", (int)getpid(), ++part); const int d = ::open((dir + "/agent-" + stamp("%Y%m%d-%H%M%S") + tail).c_str(), O_WRONLY | O_CREAT | O_EXCL, 0600); if (d >= 0) f = fdopen(d, "w"); if (f) line(first); }
    void line(const Json& j) { if (!f) return; std::string s = j.dump(); s += '\n'; bool bad = false; for (size_t at = 0; at < s.size() && !bad;) { const ssize_t k = ::write(fileno(f), s.data() + at, s.size() - at); if (k > 0) at += k; else bad = k == 0 || errno != EINTR; }      /* in one go: an engine that is stopped at this moment leaves no half line */ if (bad) { fclose(f); f = nullptr; stop("the logbook cannot be written"); return; } size += s.size(); }
    void stop(const char* why) { if (!full) printf("%s: the logbook waits\n", why); full = true; again = time(nullptr) + 60; }
    bool room() { if (full && time(nullptr) < again) return false; std::error_code e; const auto s = std::filesystem::space(dir, e); if (!e && s.available < FREE) { stop("less than 1 GB free on the disk"); return false; } if (size > EACH || !f) open(); if (!f) { stop("the logbook cannot be opened"); return false; } if (full) { full = false; printf("the logbook goes on\n"); line(Json::obj().set("kind", "gap").set("at", (double)time(nullptr))); } return f; }
    static std::string number(const std::string& s) { uint64_t h = 1469598103934665603ull; for (unsigned char c : s) h = (h ^ c) * 1099511628211ull; char b[20]; snprintf(b, sizeof b, "%016llx", (unsigned long long)h); return b; }
public:
    bool on() const { return !dir.empty(); }
    void begin(const std::string& where, Json about) { if (where.empty()) return; std::error_code e; const bool made = std::filesystem::create_directories(where, e); if (!std::filesystem::is_directory(where, e)) { printf("no logbook: %s cannot be made\n", where.c_str()); return; } if (made) chmod(where.c_str(), 0700); dir = where; first = Json::obj().set("kind", "start").set("at", (double)time(nullptr)); for (auto& p : about.o) first.set(p.first, p.second); std::lock_guard<std::mutex> l(m); open(); if (f) printf("logbook in %s\n", where.c_str()); }
    // One request. `msgs` and `tools` are written only as far as this file does not have them yet.
    void request(Json note, const Json& msgs, const Json& tools) { if (!on()) return; std::lock_guard<std::mutex> l(m); if (!room()) return;
        auto once = [&](const char* kind, const Json& v) { const std::string n = number(v.dump()); if (seen.insert(kind + n).second) line(Json::obj().set("kind", kind).set("n", n).set("v", v)); return n; };
        Json list = Json::arr(); for (auto& x : msgs.a) list.push(once("message", x)); note.set("messages", list); if (!tools.a.empty()) note.set("tools", once("tools", tools)); line(note); }
    void add(const Json& j) { if (!on()) return; std::lock_guard<std::mutex> l(m); if (room()) line(j); }
    // Refused before it was a request (no key, unknown address): at most one moment a second, or a stranger could fill the logbook.
    void no(Json j, double t) { if (!on()) return; std::lock_guard<std::mutex> l(m); const std::string who = j["from"].s + " " + j["code"].s; if (t - lastNo < 1) { if (unsaid.size() < 100 || unsaid.count(who)) unsaid[who]++; return; } if (!room()) return; lastNo = t; line(j); for (auto& u : unsaid) { const size_t p = u.first.find(' '); line(Json::obj().set("kind", "refused").set("at", j["at"]).set("from", u.first.substr(0, p)).set("code", atoi(u.first.c_str() + p + 1)).set("times", (double)u.second)); } unsaid.clear(); }
};

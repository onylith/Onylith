// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Except the parts of others that THIRD_PARTY.md names: those stay under their own licence.
// Text side: JSON, the tokenizer (byte-pair merges with byte fallback) and Gemma 4's chat template.
#pragma once
#import <Foundation/Foundation.h>
#include <algorithm>
#include <array>
#include <charconv>
#include <cstring>
#include <functional>
#include <queue>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>
#include <cmath>
#include <stdexcept>
#include <fstream>
#include <sstream>

// ------------------------------------------------------------------ JSON (objects keep their order; numbers keep their text)
struct Json {
    enum Kind { Undef, Null, Bool, Num, Str, Arr, Obj } k = Undef; bool b = false; std::string s; std::vector<Json> a; std::vector<std::pair<std::string, Json>> o;
    Json() {} Json(const char* x) : k(Str), s(x) {} Json(const std::string& x) : k(Str), s(x) {} Json(bool x) : k(Bool), b(x) {} Json(int x) : k(Num), s(std::to_string(x)) {} Json(long long x) : k(Num), s(std::to_string(x)) {}
    Json(double x) : k(Num) { char t[40]; auto r = std::to_chars(t, t + 40, x); s.assign(t, r.ptr); }
    static Json null() { Json j; j.k = Null; return j; } static Json arr() { Json j; j.k = Arr; return j; } static Json obj() { Json j; j.k = Obj; return j; }
    bool str() const { return k == Str; } bool map() const { return k == Obj; } bool list() const { return k == Arr; } bool none() const { return k == Null || k == Undef; }
    const Json& operator[](const char* n) const { static const Json u; if (k == Obj) for (auto& p : o) if (p.first == n) return p.second; return u; }
    Json& set(const std::string& n, Json v) { k = Obj; for (auto& p : o) if (p.first == n) { p.second = std::move(v); return *this; } o.emplace_back(n, std::move(v)); return *this; }
    Json& push(Json v) { k = Arr; a.push_back(std::move(v)); return *this; }
    double num(double d) const { return k == Num ? strtod(s.c_str(), nullptr) : d; }
    bool truthy() const { switch (k) { case Undef: case Null: return false; case Bool: return b; case Num: return num(0) != 0; case Str: return !s.empty(); case Arr: return !a.empty(); case Obj: return !o.empty(); } return false; }
    static void quote(std::string& r, const std::string& s) { r += '"'; for (unsigned char c : s) { if (c == '"') r += "\\\""; else if (c == '\\') r += "\\\\"; else if (c == '\n') r += "\\n"; else if (c == '\r') r += "\\r"; else if (c == '\t') r += "\\t"; else if (c < 32) { char t[8]; snprintf(t, 8, "\\u%04x", c); r += t; } else r += (char)c; } r += '"'; }
    void dump(std::string& r) const { switch (k) { case Undef: case Null: r += "null"; break; case Bool: r += b ? "true" : "false"; break; case Num: r += s; break; case Str: quote(r, s); break;
        case Arr: r += '['; for (size_t i = 0; i < a.size(); i++) { if (i) r += ','; a[i].dump(r); } r += ']'; break; case Obj: r += '{'; for (size_t i = 0; i < o.size(); i++) { if (i) r += ','; quote(r, o[i].first); r += ':'; o[i].second.dump(r); } r += '}'; break; } }
    std::string dump() const { std::string r; dump(r); return r; }
    static Json parse(std::string_view t) { size_t p = 0; left() = 200000; Json j = val(t, p, 0); ws(t, p); if (p != t.size()) throw std::runtime_error("text after the JSON value"); return j; }
private:
    static int& left() { static thread_local int n; return n; }      // bounds the memory one request can take
    static void ws(std::string_view t, size_t& p) { while (p < t.size() && (t[p] == ' ' || t[p] == '\n' || t[p] == '\r' || t[p] == '\t')) p++; }
    static unsigned hex4(std::string_view t, size_t& p) { if (p + 4 > t.size()) throw std::runtime_error("bad \\u"); unsigned v = 0; for (int i = 0; i < 4; i++) { char c = t[p++]; int d = c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'f' ? (c | 32) - 'a' + 10 : -1; if (d < 0) throw std::runtime_error("bad \\u"); v = v * 16 + d; } return v; }
public:
    static void utf8(std::string& r, unsigned c) { if (c < 0x80) r += (char)c; else if (c < 0x800) { r += (char)(0xC0 | c >> 6); r += (char)(0x80 | (c & 63)); } else if (c < 0x10000) { r += (char)(0xE0 | c >> 12); r += (char)(0x80 | (c >> 6 & 63)); r += (char)(0x80 | (c & 63)); } else { r += (char)(0xF0 | c >> 18); r += (char)(0x80 | (c >> 12 & 63)); r += (char)(0x80 | (c >> 6 & 63)); r += (char)(0x80 | (c & 63)); } }
private:
    static std::string strv(std::string_view t, size_t& p) { std::string r; p++; for (;;) { if (p >= t.size()) throw std::runtime_error("unfinished string"); char c = t[p++]; if (c == '"') return r; if ((unsigned char)c < 32) throw std::runtime_error("control character in string"); if (c != '\\') { r += c; continue; } if (p >= t.size()) throw std::runtime_error("unfinished string"); c = t[p++];
        switch (c) { case 'n': r += '\n'; break; case 't': r += '\t'; break; case 'r': r += '\r'; break; case 'b': r += '\b'; break; case 'f': r += '\f'; break; case '/': case '\\': case '"': r += c; break;
            case 'u': { unsigned u = hex4(t, p); if (u >= 0xD800 && u < 0xDC00 && p + 6 <= t.size() && t[p] == '\\' && t[p + 1] == 'u') { size_t q = p + 2; unsigned v = hex4(t, q); if (v >= 0xDC00 && v < 0xE000) { p = q; u = 0x10000 + ((u - 0xD800) << 10) + (v - 0xDC00); } } if (u >= 0xD800 && u < 0xE000) u = 0xFFFD; utf8(r, u); break; }
            default: throw std::runtime_error("bad escape"); } } }
    static Json val(std::string_view t, size_t& p, int depth) { if (depth > 100) throw std::runtime_error("JSON nested too deeply"); if (--left() < 0) throw std::runtime_error("too many JSON values"); ws(t, p); if (p >= t.size()) throw std::runtime_error("empty JSON"); char c = t[p]; Json j;
        if (c == '"') { j.k = Str; j.s = strv(t, p); return j; }
        if (c == '{') { j.k = Obj; p++; ws(t, p); if (p < t.size() && t[p] == '}') { p++; return j; } for (;;) { ws(t, p); if (p >= t.size() || t[p] != '"') throw std::runtime_error("expected a name"); std::string n = strv(t, p); ws(t, p); if (p >= t.size() || t[p++] != ':') throw std::runtime_error("expected ':'"); j.set(n, val(t, p, depth + 1)); if (j.o.size() > 4096) throw std::runtime_error("too many names in one JSON object"); ws(t, p); if (p >= t.size()) throw std::runtime_error("unfinished object"); if (t[p] == ',') { p++; continue; } if (t[p] == '}') { p++; return j; } throw std::runtime_error("expected ',' or '}'"); } }
        if (c == '[') { j.k = Arr; p++; ws(t, p); if (p < t.size() && t[p] == ']') { p++; return j; } for (;;) { j.a.push_back(val(t, p, depth + 1)); ws(t, p); if (p >= t.size()) throw std::runtime_error("unfinished list"); if (t[p] == ',') { p++; continue; } if (t[p] == ']') { p++; return j; } throw std::runtime_error("expected ',' or ']'"); } }
        for (auto w : {"true", "false", "null"}) if (t.substr(p, strlen(w)) == w) { p += strlen(w); if (*w == 'n') return null(); return Json(*w == 't'); }
        size_t q = p; auto dig = [&] { size_t a = q; while (q < t.size() && t[q] >= '0' && t[q] <= '9') q++; if (q == a) throw std::runtime_error("unexpected character in JSON"); return q - a; }; if (t[q] == '-') q++; const size_t z = q; if (dig() > 1 && t[z] == '0') throw std::runtime_error("number with a leading zero");
        if (q < t.size() && t[q] == '.') { q++; dig(); } if (q < t.size() && (t[q] == 'e' || t[q] == 'E')) { q++; if (q < t.size() && (t[q] == '+' || t[q] == '-')) q++; dig(); } if (q - p > 400) throw std::runtime_error("number too long"); j.k = Num; j.s = std::string(t.substr(p, q - p)); p = q; return j; }
};

// ------------------------------------------------------------------ tokenizer
class Tokenizer {
    std::vector<uint32_t> off; std::string text; std::unordered_map<std::string_view, uint32_t> chars; std::vector<uint64_t> key; std::vector<uint32_t> rank, neu; size_t mask = 0; uint32_t bytes[256]; std::vector<uint16_t> cls; std::unordered_map<uint32_t, std::array<uint32_t, 2>> apart; std::unordered_map<uint64_t, uint32_t> joined; bool raw = false, four = false, five = false; std::string lead = "<"; std::unordered_map<std::string_view, uint32_t> whole;      // cls: only for byte-level tokenizers; per character 1 letter, 2 mark, 3 number, 4 white space; + 256 x joining order of accents. lead: the characters control tokens start with
    static uint64_t mix(uint64_t x) { x ^= x >> 31; x *= 0x9E3779B97F4A7C15ull; return x ^ x >> 29; }
    bool find(uint32_t a, uint32_t b, uint32_t& r, uint32_t& n) const { const uint64_t k = (uint64_t)a << 32 | b; for (size_t i = mix(k) & mask;; i = (i + 1) & mask) { if (key[i] == k) { r = rank[i]; n = neu[i]; return true; } if (key[i] == ~0ull) return false; } }
public:
    std::vector<uint32_t> special; std::vector<bool> isSpecial;
    explicit Tokenizer(const std::string& file) {
        std::ifstream f(file, std::ios::binary); std::stringstream ss; ss << f.rdbuf(); std::string d = ss.str(); auto u = (const uint32_t*)d.data(); if (d.size() < 24 || (u[0] != 0x314B4F54 && u[0] != 0x324B4F54 && u[0] != 0x334B4F54 && u[0] != 0x344B4F54 && u[0] != 0x354B4F54)) throw std::runtime_error("not a tokenizer file: " + file);
        five = u[0] == 0x354B4F54; four = u[0] == 0x344B4F54; raw = four || five || u[0] == 0x334B4F54; const bool two = raw || u[0] == 0x324B4F54; const uint32_t n = u[1], m = u[2], s = u[3], g = two ? u[4] : 0, jn = two ? u[5] : 0; u += two ? 6 : 4; off.assign(u, u + n + 1); u += n + 1; const uint32_t* M = u; u += 3 * m; special.assign(u, u + s); u += s; isSpecial.assign(n, false); for (uint32_t i = 0; i < s; i++) isSpecial[special[i]] = !two || u[i]; if (two) { u += s; cls.resize(0x110000); for (uint32_t i = 0; i < g; i++) std::fill(cls.begin() + u[2 * i], i + 1 < g ? cls.begin() + u[2 * i + 2] : cls.end(), (uint16_t)u[2 * i + 1]); u += 2 * g; for (uint32_t i = 0; i < jn; i++, u += 3) { apart[u[0]] = {u[1], u[2] & 0x7fffffff}; if (u[2] >> 31) joined[(uint64_t)u[1] << 32 | (u[2] & 0x7fffffff)] = u[0]; } } text.assign((const char*)u, off[n]);
        mask = 1; while (mask < m * 2) mask *= 2; key.assign(mask, ~0ull); rank.resize(mask); neu.resize(mask); mask--; for (uint32_t i = 0; i < m; i++) { const uint64_t k = (uint64_t)M[3 * i] << 32 | M[3 * i + 1]; size_t p = mix(k) & mask; while (key[p] != ~0ull && key[p] != k) p = (p + 1) & mask; if (key[p] == k) continue; key[p] = k; rank[p] = i; neu[p] = M[3 * i + 2]; }
        if (two) { for (uint32_t i = 0; i < n; i++) if (piece(i).size() == 1) bytes[(unsigned char)piece(i)[0]] = i; if (five) { lead = "<["; for (uint32_t i = 0; i < 1000; i++) isSpecial[i] = true; for (uint32_t i = 1000; i < n; i++) whole.emplace(piece(i), i); } else if (four) { for (uint32_t i : special) if (lead.find(piece(i)[0]) == lead.npos) lead += piece(i)[0]; } else if (raw) { std::vector<bool> made(n, false); for (uint32_t i = 0; i < m; i++) made[M[3 * i + 2]] = true; for (uint32_t i : special) made[i] = true; for (uint32_t i = 0; i < n; i++) if (!made[i] && piece(i).size() > 1) whole.emplace(piece(i), i); } return; }      // words that are a token although no merges lead to it
        for (uint32_t i = 0; i < n; i++) { auto t = piece(i); if (!t.empty() && t.size() <= 4 && !isSpecial[i]) { size_t l = len((unsigned char)t[0]); if (l == t.size()) chars.emplace(t, i); } }
        for (int b = 0; b < 256; b++) { char t[8]; snprintf(t, 8, "<0x%02X>", b); bytes[b] = 3; for (uint32_t i = 0; i < 1000; i++) if (piece(i) == t) bytes[b] = i; }
    }
    static size_t len(unsigned char c) { return c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4; }
    std::string_view piece(uint32_t i) const { return i + 1 < off.size() ? std::string_view(text).substr(off[i], off[i + 1] - off[i]) : std::string_view(); }
    uint32_t size() const { return (uint32_t)off.size() - 1; }
    // Text of one token as bytes (may be part of a character).
    std::string bytesOf(uint32_t i) const { auto t = piece(i); if (!cls.empty()) return std::string(t); if (t.size() == 6 && t.substr(0, 3) == "<0x" && t[5] == '>') return std::string(1, (char)strtol(std::string(t.substr(3, 2)).c_str(), nullptr, 16)); std::string r; for (size_t p = 0; p < t.size();) if (t.compare(p, 3, "\xE2\x96\x81") == 0) { r += ' '; p += 3; } else r += t[p++]; return r; }
    struct Sym { uint32_t id; int prev, next; };
    static uint32_t point(std::string_view s, size_t p, size_t& n) { const unsigned char b = s[p]; n = std::min(len(b), s.size() - p); uint32_t c = n == 1 ? b : b & (0xFF >> (n + 1)); for (size_t i = 1; i < n; i++) c = c << 6 | (s[p + i] & 63); return c; }
    // Unicode's composed form (NFC): take apart, sort the accents, join. Own code, because Apple's joins accents to some characters above U+FFFF that have none.
    std::string nfc(std::string_view s) const {
        std::vector<uint32_t> v; std::function<void(uint32_t)> split = [&](uint32_t c) { if (c >= 0xAC00 && c < 0xD7A4) { c -= 0xAC00; v.push_back(0x1100 + c / 588); v.push_back(0x1161 + c % 588 / 28); if (c % 28) v.push_back(0x11A7 + c % 28); return; } auto it = c < 0xC0 ? apart.end() : apart.find(c); if (it == apart.end()) { v.push_back(c); return; } split(it->second[0]); if (it->second[1]) split(it->second[1]); };
        for (size_t p = 0, n; p < s.size(); p += n) split(point(s, p, n)); auto ord = [&](uint32_t c) { return c < cls.size() ? cls[c] >> 8 : 0; };
        for (size_t i = 0; i < v.size();) { size_t e = i + 1; if (ord(v[i])) { while (e < v.size() && ord(v[e])) e++; std::stable_sort(v.begin() + i, v.begin() + e, [&](uint32_t a, uint32_t b) { return ord(a) < ord(b); }); } i = e; }
        size_t w = 0; long base = -1; int prev = 0; for (uint32_t c : v) { const int o = ord(c); if (base >= 0 && (w == (size_t)base + 1 || (prev < o && prev))) { const uint32_t b = v[base]; uint32_t j = 0; if (b >= 0x1100 && b < 0x1113 && c >= 0x1161 && c < 0x1176) j = 0xAC00 + ((b - 0x1100) * 21 + c - 0x1161) * 28; else if (b >= 0xAC00 && b < 0xD7A4 && (b - 0xAC00) % 28 == 0 && c > 0x11A7 && c < 0x11C3) j = b + c - 0x11A7; else if (auto it = joined.find((uint64_t)b << 32 | c); it != joined.end()) j = it->second; if (j) { v[base] = j; continue; } }
            if (!o) base = w; prev = o; v[w++] = c; }
        std::string r; for (size_t i = 0; i < w; i++) Json::utf8(r, v[i]); return r;
    }
    // Mistral's Tekken (five). Classes: 1 small letter, 2 letter without case, 5 capital, 6 mark, 3 digit, 4 white space, 0 the rest. Its pattern:
    // [^\r\n L N]? [capital, caseless, mark]* [small, caseless, mark]+ | the same with + and * swapped | digits in threes from the right | space? [^ white L N]+ [\r\n/]* | white space. Pieces join while the joined bytes are a token, the lowest number first.
    void tekken(std::string_view in, std::vector<uint32_t>& out) const {
        struct Ch { uint32_t at, c; uint8_t k; }; std::vector<Ch> v; v.reserve(in.size() + 1); for (size_t p = 0; p < in.size();) { size_t n; const uint32_t c = point(in, p, n); v.push_back({(uint32_t)p, c, c < cls.size() ? (uint8_t)(cls[c] & 7) : (uint8_t)0}); p += n; }
        const size_t N = v.size(); v.push_back({(uint32_t)in.size(), 0, 7}); auto up = [&](size_t i) { const int k = v[i].k; return k == 5 || k == 2 || k == 6; }; auto low = [&](size_t i) { const int k = v[i].k; return k == 1 || k == 2 || k == 6; }; auto nl = [&](size_t i) { return i < N && (v[i].c == '\r' || v[i].c == '\n'); }; auto rest = [&](size_t i) { return v[i].k == 0 || v[i].k == 6; };
        auto first = [&](size_t j) -> size_t { size_t e = j, last = 0; while (up(e)) { if (low(e)) last = e + 1; e++; } if (v[e].k == 1) { while (low(e)) e++; return e; } return last; };      // end of the first form from j on, or 0
        std::vector<Sym> y; size_t digits = 0;      /* the end of the present run of digits */ for (size_t i = 0; i < N;) { const int k = v[i].k; size_t e = 0; const bool x = !nl(i) && (k == 0 || k == 4 || k == 6);
            if (x) e = first(i + 1); if (!e) e = first(i); if (!e) { size_t j = x && up(i + 1) ? i + 1 : i; if (up(j)) { while (up(j)) j++; e = j; } }
            if (!e && k == 3) { if (i >= digits) { digits = i; while (v[digits].k == 3) digits++; } e = i + (digits - i - 1) % 3 + 1; }
            if (!e && (rest(i) || (v[i].c == ' ' && rest(i + 1)))) { e = i + 1; while (rest(e)) e++; while (nl(e) || (e < N && v[e].c == '/')) e++; }
            if (!e) { e = i; while (v[e].k == 4) e++; size_t z = e; while (z > i && !nl(z - 1)) z--; if (z > i) e = z; else if (e < N && e > i + 1) e--; }
            const auto s = in.substr(v[i].at, v[e].at - v[i].at); i = e; if (auto w = whole.find(s); w != whole.end()) { out.push_back(w->second); continue; }
            struct P { uint32_t at, n; int prev, next; }; std::vector<P> p(s.size()); for (int j = 0; j < (int)s.size(); j++) p[j] = {(uint32_t)j, 1, j - 1, j + 1 < (int)s.size() ? j + 1 : -1}; struct Q { uint32_t r; int p; uint32_t n; bool operator<(const Q& o) const { return r != o.r ? r > o.r : p > o.p; } }; std::priority_queue<Q> q;
            auto add = [&](int j) { if (j < 0 || p[j].next < 0) return; const uint32_t n = p[j].n + p[p[j].next].n; if (auto w = whole.find(s.substr(p[j].at, n)); w != whole.end()) q.push({w->second, j, n}); }; for (int j = 0; j < (int)s.size(); j++) add(j);
            while (!q.empty()) { const Q t = q.top(); q.pop(); if (!p[t.p].n || p[t.p].next < 0 || p[t.p].n + p[p[t.p].next].n != t.n) continue; const int o = p[t.p].next; p[t.p].n = t.n; p[t.p].next = p[o].next; p[o].n = 0; if (p[o].next >= 0) p[p[o].next].prev = t.p; add(p[t.p].prev); add(t.p); }
            for (int j = 0; j >= 0; j = p[j].next) out.push_back(whole.at(s.substr(p[j].at, p[j].n))); }
    }
    // Byte-level tokenizers first cut the text into words; no token crosses a cut. This is the pattern checked in tools/make_tokenizer_bytes.py. four (MiniCPM5): digits are cut out first, in threes; nothing else sees across them, so white space before a digit is at the end of its piece. Marks are no letters there.
    void words(std::string_view in, std::vector<uint32_t>& out) const {
        std::string norm; bool high = false; for (unsigned char c : in) high |= c >= 0xCC; if (high && !raw) { norm = nfc(in); in = norm; }      // below U+0300 nothing changes
        struct Ch { uint32_t at, c; uint8_t k; }; std::vector<Ch> v; v.reserve(in.size() + 1); for (size_t p = 0; p < in.size();) { size_t n; const uint32_t c = point(in, p, n); v.push_back({(uint32_t)p, c, c < cls.size() ? (uint8_t)(cls[c] & 7) : (uint8_t)0}); p += n; }
        const size_t N = v.size(); v.push_back({(uint32_t)in.size(), 0, 0}); auto nl = [&](size_t i) { return i < N && (v[i].c == '\r' || v[i].c == '\n'); }; auto word = [&](size_t i) { return i < N && (v[i].k == 1 || (v[i].k == 2 && !four)); }; auto other = [&](size_t i) { return i < N && (v[i].k == 0 || (v[i].k == 2 && four)); }; auto low = [&](size_t i) -> uint32_t { return i >= N ? 0 : v[i].c == 0x17F ? 's' : v[i].c < 128 ? tolower(v[i].c) : v[i].c; };
        std::vector<Sym> y; for (size_t i = 0; i < N;) { size_t e = i; const uint32_t a = low(i + 1), b = low(i + 2);
            if (v[i].c == '\'' && (a == 's' || a == 't' || a == 'm' || a == 'd')) e = i + 2; else if (v[i].c == '\'' && ((a == 'r' && b == 'e') || (a == 'v' && b == 'e') || (a == 'l' && b == 'l'))) e = i + 3;
            else if (word(i) || (!nl(i) && v[i].k != 3 && word(i + 1))) { e = i + 1; while (word(e)) e++; } else if (v[i].k == 3) { e = i + 1; if (four) while (e < N && e < i + 3 && v[e].k == 3) e++; }
            else if (other(i) || (v[i].c == ' ' && other(i + 1))) { e = i + 1; while (other(e)) e++; while (nl(e)) e++; }
            else { while (e < N && v[e].k == 4) e++; size_t z = e; while (z > i && !nl(z - 1)) z--; if (z > i) e = z; else if (e < N && e > i + 1 && !(four && v[e].k == 3)) e--; }
            if (!whole.empty()) if (auto w = whole.find(in.substr(v[i].at, v[e].at - v[i].at)); w != whole.end()) { out.push_back(w->second); i = e; continue; } y.clear(); for (size_t p = v[i].at; p < v[e].at; p++) y.push_back({bytes[(unsigned char)in[p]], (int)y.size() - 1, (int)y.size() + 1}); merge(y, out); i = e; }
    }
    // Ordinary text without control tokens.
    void plain(std::string_view s, std::vector<uint32_t>& out) const {
        if (five) return tekken(s, out); if (!cls.empty()) return words(s, out); std::vector<Sym> y; y.reserve(s.size());
        for (size_t p = 0; p < s.size();) { std::string_view c = s[p] == ' ' ? std::string_view("\xE2\x96\x81") : s.substr(p, len((unsigned char)s[p])); auto it = chars.find(c); if (it != chars.end()) y.push_back({it->second, (int)y.size() - 1, (int)y.size() + 1}); else for (char b : c) y.push_back({bytes[(unsigned char)b], (int)y.size() - 1, (int)y.size() + 1}); p += s[p] == ' ' ? 1 : c.size(); }
        merge(y, out);
    }
    void merge(std::vector<Sym>& y, std::vector<uint32_t>& out) const {
        if (y.empty()) return; y.back().next = -1; struct Q { uint32_t r; int p; uint32_t n; bool operator<(const Q& o) const { return r != o.r ? r > o.r : p > o.p; } }; std::priority_queue<Q> q; auto add = [&](int p) { if (p < 0 || y[p].next < 0) return; uint32_t r, n; if (find(y[p].id, y[y[p].next].id, r, n)) q.push({r, p, n}); };
        std::vector<bool> dead(y.size()); for (int i = 0; i + 1 < (int)y.size(); i++) add(i);
        while (!q.empty()) { Q t = q.top(); q.pop(); if (dead[t.p] || y[t.p].next < 0) continue; uint32_t r, n; const int x = y[t.p].next; if (!find(y[t.p].id, y[x].id, r, n) || n != t.n) continue; y[t.p].id = n; y[t.p].next = y[x].next; dead[x] = true; if (y[x].next >= 0) y[y[x].next].prev = t.p; add(y[t.p].prev); add(t.p); }
        for (int i = 0; i >= 0; i = y[i].next) out.push_back(y[i].id);
    }
    // Someone's text must not be able to end a turn or start a new one. guard puts a byte that no UTF-8 text holds (FF) inside every control token it finds; encode then sees no token there and takes the byte out again.
    std::string guard(const std::string& s, std::initializer_list<uint32_t> allowed = {}) const {
        std::string r; size_t from = 0; for (size_t p = s.find_first_of(lead); p != s.npos; p = s.find_first_of(lead, p + 1)) for (uint32_t i : special) if (isSpecial[i] && std::find(allowed.begin(), allowed.end(), i) == allowed.end()) { auto t = piece(i); if (t.size() > 1 && s.compare(p, t.size(), t) == 0) { r.append(s, from, p + 1 - from); r += '\xFF'; from = p + 1; break; } }
        return from ? r + s.substr(from) : s;
    }
    void part(std::string_view s, std::vector<uint32_t>& out) const { if (s.find('\xFF') == s.npos) return plain(s, out); std::string t(s); std::erase(t, '\xFF'); plain(t, out); }
    // Text in which control tokens such as <|turn> are recognised, as the reference does.
    std::vector<uint32_t> encode(std::string_view s) const {
        std::vector<uint32_t> out; size_t from = 0; for (size_t p = s.find_first_of(lead); p != std::string_view::npos;) { uint32_t hit = ~0u; size_t l = 0; for (uint32_t i : special) { auto t = piece(i); if (t.size() > l && s.compare(p, t.size(), t) == 0) { hit = i; l = t.size(); } }
            if (hit != ~0u) { part(s.substr(from, p - from), out); out.push_back(hit); from = p + l; p = s.find_first_of(lead, from); } else p = s.find_first_of(lead, p + 1); } part(s.substr(from), out); return out;
    }
    std::string decode(const std::vector<uint32_t>& v) const { std::string r; for (uint32_t i : v) r += bytesOf(i); return r; }
};

// ------------------------------------------------------------------ Gemma 4 chat template (Google's canonical template of 2026-07-09, written out in C++)
namespace chat {
inline std::string caseOf(const std::string& s, bool up) { @autoreleasepool { bool plain = true; for (unsigned char c : s) plain &= c < 128; if (plain) { std::string r = s; for (char& c : r) c = up ? toupper(c) : tolower(c); return r; } NSString* n = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding]; return n ? (up ? n.uppercaseString : n.lowercaseString).UTF8String : s; } }
inline std::string trim(const std::string& s) {       // Python's str.strip()
    auto sp = [&](size_t p, size_t n) { unsigned c = 0; if (n == 1) { c = (unsigned char)s[p]; return (c >= 9 && c <= 13) || (c >= 28 && c <= 32); } if (n == 2) c = (s[p] & 31) << 6 | (s[p + 1] & 63); else if (n == 3) c = (s[p] & 15) << 12 | (s[p + 1] & 63) << 6 | (s[p + 2] & 63); return c == 0x85 || c == 0xA0 || c == 0x1680 || (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000; };
    size_t a = 0, b = s.size(); while (a < b) { size_t n = std::min(Tokenizer::len((unsigned char)s[a]), b - a); if (!sp(a, n)) break; a += n; } while (b > a) { size_t p = b - 1; while (p > a && (s[p] & 0xC0) == 0x80) p--; if (!sp(p, b - p)) break; b = p; } return s.substr(a, b - a);
}
inline std::string number(const std::string& t) {     // as Python prints it
    if (t.find_first_of(".eE") == std::string::npos) return t == "-0" ? "0" : t; const double x = strtod(t.c_str(), nullptr); if (std::isinf(x)) return x < 0 ? "-inf" : "inf"; if (x == 0) return std::signbit(x) ? "-0.0" : "0.0";
    char b[48]; auto r = std::to_chars(b, b + 48, x, std::chars_format::scientific); std::string s(b, r.ptr); bool neg = s[0] == '-'; if (neg) s.erase(0, 1); size_t e = s.find('e'); int ex = atoi(s.c_str() + e + 1); std::string d = s.substr(0, 1) + (e > 2 ? s.substr(2, e - 2) : ""), o;
    if (ex < -4 || ex >= 16) { o = d.substr(0, 1); if (d.size() > 1) o += "." + d.substr(1); char q[8]; snprintf(q, 8, "e%c%02d", ex < 0 ? '-' : '+', abs(ex)); o += q; } else if (ex < 0) o = "0." + std::string(-ex - 1, '0') + d; else if ((int)d.size() <= ex + 1) o = d + std::string(ex + 1 - d.size(), '0') + ".0"; else o = d.substr(0, ex + 1) + "." + d.substr(ex + 1); return (neg ? "-" : "") + o;
}
inline std::string repr(const std::string& s) { const char q = s.find('\'') != std::string::npos && s.find('"') == std::string::npos ? '"' : '\''; std::string r(1, q); for (char c : s) { if (c == q || c == '\\') r += '\\'; if (c == '\n') r += "\\n"; else if (c == '\t') r += "\\t"; else if (c == '\r') r += "\\r"; else r += c; } return r + q; }
inline std::string py(const Json& j, bool inner = false) { switch (j.k) { case Json::Undef: return ""; case Json::Null: return "None"; case Json::Bool: return j.b ? "True" : "False"; case Json::Num: return number(j.s); case Json::Str: return inner ? repr(j.s) : j.s;
    case Json::Arr: { std::string r = "["; for (size_t i = 0; i < j.a.size(); i++) r += (i ? ", " : "") + py(j.a[i], true); return r + "]"; } case Json::Obj: { std::string r = "{"; for (size_t i = 0; i < j.o.size(); i++) r += (i ? ", " : "") + repr(j.o[i].first) + ": " + py(j.o[i].second, true); return r + "}"; } } return ""; }
inline std::vector<const std::pair<std::string, Json>*> sorted(const Json& j) { std::vector<std::pair<std::string, const std::pair<std::string, Json>*>> v; for (auto& p : j.o) v.push_back({caseOf(p.first, false), &p}); std::stable_sort(v.begin(), v.end(), [](auto& a, auto& b) { return a.first < b.first; }); std::vector<const std::pair<std::string, Json>*> r; for (auto& x : v) r.push_back(x.second); return r; }
static const std::string Q = "<|\"|>";
inline std::string argument(const Json& a, bool esc = true) {
    if (a.k == Json::Null) return "null"; if (a.str()) return Q + a.s + Q; if (a.k == Json::Bool) return a.b ? "true" : "false";
    if (a.map()) { std::string r = "{"; bool f = false; for (auto p : sorted(a)) { if (f) r += ","; f = true; r += esc ? Q + p->first + Q : p->first; r += ":" + argument(p->second, esc); } return r + "}"; }
    if (a.list()) { std::string r = "["; for (size_t i = 0; i < a.a.size(); i++) { if (i) r += ","; r += argument(a.a[i], esc); } return r + "]"; } return py(a);
}
inline std::string names(const Json& l) { std::string r; for (size_t i = 0; i < l.a.size(); i++) r += (i ? "," : "") + Q + py(l.a[i]) + Q; return r; }
inline std::string parameters(const Json& props, bool filter = false) {
    std::string r; bool found = false; for (auto kv : sorted(props)) { const std::string& key = kv->first; const Json& v = kv->second; if (filter && (key == "description" || key == "type" || key == "properties" || key == "required" || key == "nullable")) continue;
        if (found) r += ","; found = true; r += key + ":{"; bool comma = false; auto sep = [&] { if (comma) r += ","; comma = true; }; if (v["description"].truthy()) { r += "description:" + Q + py(v["description"]) + Q; comma = true; }
        const std::string ty = caseOf(py(v["type"]), true);
        if (ty == "STRING") { if (v["enum"].truthy()) { sep(); r += "enum:" + argument(v["enum"]); } }
        else if (ty == "ARRAY" && v["items"].map() && v["items"].truthy()) { sep(); r += "items:{"; bool fi = false; for (auto it : sorted(v["items"])) { const Json& x = it->second; if (x.k == Json::Null) continue; if (fi) r += ","; fi = true;
                if (it->first == "properties") { r += "properties:{"; if (x.map()) r += parameters(x); r += "}"; } else if (it->first == "required") r += "required:[" + names(x) + "]";
                else if (it->first == "type") { if (x.str()) r += "type:" + argument(Json(caseOf(x.s, true))); else { Json u = Json::arr(); for (auto& e : x.a) u.push(Json(caseOf(py(e), true))); r += "type:" + argument(u); } } else r += it->first + ":" + argument(x); } r += "}"; }
        if (v["nullable"].truthy()) { sep(); r += "nullable:true"; }
        if (ty == "OBJECT") { sep(); r += "properties:{" + (v["properties"].map() ? parameters(v["properties"]) : parameters(v, true)) + "}"; if (v["required"].truthy()) { sep(); r += "required:[" + names(v["required"]) + "]"; } }
        sep(); r += "type:" + Q + ty + Q + "}"; } return r;
}
inline std::string declaration(const Json& t) {
    const Json& f = t["function"]; std::string r = "declaration:" + py(f["name"]) + "{description:" + Q + py(f["description"]) + Q; const Json& p = f["parameters"];
    if (p.truthy()) { r += ",parameters:{"; if (p["properties"].truthy()) r += "properties:{" + parameters(p["properties"]) + "},"; if (p["required"].truthy()) r += "required:[" + names(p["required"]) + "],"; if (p["type"].truthy()) r += "type:" + Q + caseOf(py(p["type"]), true) + Q + "}"; }
    if (f["response"].k != Json::Undef) { const Json& s = f["response"]; r += ",response:{"; if (s["description"].truthy()) r += "description:" + Q + py(s["description"]) + Q + ","; if (caseOf(py(s["type"]), true) == "OBJECT") r += "type:" + Q + "OBJECT" + Q + "}"; } return r + "}";
}
inline std::string strip(const std::string& s) { std::string r; size_t p = 0; for (;;) { size_t e = s.find("<channel|>", p); std::string part = s.substr(p, e == std::string::npos ? e : e - p); size_t c = part.find("<|channel>"); r += c == std::string::npos ? part : part.substr(0, c); if (e == std::string::npos) break; p = e + 10; } return trim(r); }
inline std::string toolResponse(const std::string& name, const Json& x) { std::string r = "<|tool_response>response:" + name + "{"; if (x.map()) { bool f = false; for (auto p : sorted(x)) { if (f) r += ","; f = true; r += p->first + ":" + argument(p->second, false); } } else r += "value:" + argument(x, false); return r + "}<tool_response|>"; }
inline std::string media(const Json& p) { const std::string& t = p["type"].s; return t == "image" || t == "image_url" ? "<|image|>" : t == "audio" || t == "input_audio" ? "<|audio|>" : t == "video" ? "<|video|>" : ""; }

inline std::string render(const Json& messages, const Json& tools, bool think, bool preserve = false, bool generation = true) {
    std::string r = "<bos>"; enum { None, Think, Tool, Call, Resp } prev = None; std::string prevRole; const auto& M = messages.a; size_t first = 0; const bool sys = !M.empty() && (M[0]["role"].s == "system" || M[0]["role"].s == "developer");
    if (think || tools.truthy() || sys) { r += "<|turn>system\n"; if (think) { r += "<|think|>\n"; prev = Think; } if (sys) { const Json& c = M[0]["content"]; if (c.str()) r += trim(c.s); else if (c.list()) for (auto& i : c.a) r += trim(py(i["text"])) + " "; first = 1; } if (tools.truthy()) { for (auto& t : tools.a) r += "<|tool>" + trim(declaration(t)) + "<tool|>"; prev = Tool; } r += "<turn|>\n"; }
    const long n = (long)M.size() - (long)first; auto at = [&](long i) -> const Json& { return M[first + i]; }; long lastUser = -1; for (long i = 0; i < n; i++) if (at(i)["role"].s == "user") lastUser = i;
    for (long i = 0; i < n; i++) { const Json& m = at(i); if (m["role"].s == "tool") continue; prev = None; const std::string role = m["role"].s == "assistant" ? "model" : m["role"].s; if (!(role == "model" && prevRole == "assistant")) r += "<|turn>" + role + "\n";
        const Json& th = m["reasoning"].truthy() ? m["reasoning"] : m["reasoning_content"]; const Json& calls = m["tool_calls"]; if (th.truthy() && (i > lastUser || (preserve && calls.truthy()))) r += "<|channel>thought\n" + py(th) + "\n<channel|>";
        if (calls.truthy()) { for (auto& c : calls.a) { const Json& f = c["function"]; r += "<|tool_call>call:" + py(f["name"]) + "{"; const Json& g = f["arguments"]; if (g.map()) { bool k = false; for (auto p : sorted(g)) { if (k) r += ","; k = true; r += p->first + ":" + argument(p->second, false); } } else if (g.k != Json::Null) throw std::runtime_error("tool call arguments must be a JSON object"); r += "}<tool_call|>"; } prev = Call; }
        bool out = false; if (m["tool_responses"].truthy()) { for (auto& t : m["tool_responses"].a) { r += toolResponse(t["name"].truthy() ? py(t["name"]) : "unknown", t["response"]); out = true; prev = Resp; } }
        else if (calls.truthy()) for (long k = i + 1; k < n && at(k)["role"].s == "tool"; k++) { const Json& f = at(k); std::string name = f["name"].truthy() ? py(f["name"]) : "unknown"; for (auto& c : calls.a) { const Json &x = c["id"], &y = f["tool_call_id"]; if ((x.none() && y.none()) || (x.k == y.k && x.s == y.s)) name = py(c["function"]["name"]); }
                const Json& b = f["content"]; if (b.list() || (b.map() && b.o.empty())) { std::string s; for (auto& p : b.a) if (p["type"].s == "text") s += py(p["text"]); r += toolResponse(name, Json(s)); for (auto& p : b.a) r += media(p); } else r += toolResponse(name, b.k == Json::Undef ? Json::null() : b); out = true; prev = Resp; }
        std::string c; const Json& b = m["content"]; auto text = [&](const std::string& s) { return role == "model" ? strip(s) : trim(s); }; if (b.str()) c = text(b.s); else if (b.list()) for (auto& p : b.a) c += p["type"].s == "text" ? text(py(p["text"])) : media(p); r += c;
        const bool has = !trim(c).empty(); long j = i + 1; while (j < n && at(j)["role"].s == "tool") j++; const bool found = j < n; const bool cont = role == "model" && found && at(j)["role"].s == "assistant" && (!calls.truthy() || out);
        if (prev == Call && !out) r += "<|tool_response>"; else if (cont) {} else if (!(out && !has && !found)) r += "<turn|>\n"; prevRole = m["role"].s; }
    if (generation) { if (prev != Resp && prev != Call) { r += "<|turn>model\n"; if (!think) r += "<|channel>thought\n<channel|>"; } else if (prev == Resp && think) r += "<|channel>thought\n"; } return r;
}

// The model's own notation for a call, name{key:value,...}, back to JSON.
struct Call { std::string name; Json args; };
// What the tool that is called says about its parameters. For the models that write values as plain text.
inline const Json* parameters(const Json& tools, const std::string& name) { const Json* r = nullptr; for (auto& x : tools.a) { const Json& f = x["function"].map() ? x["function"] : x; if (f["name"].str() && f["name"].s == name) r = &f["parameters"]["properties"]; } return r; }
// Such a value as JSON. It stays text when the tool allows text for it (also through anyOf or oneOf, as many programs describe optional values). guess: what to do when the tool says nothing.
inline Json typed(const std::string& v, const Json& spec, bool guess) {
    bool text = false, known = false; auto look = [&](const Json& ty) { if (ty.none()) return; known = true; text |= ty.str() && ty.s == "string"; for (auto& x : ty.a) text |= x.str() && x.s == "string"; }; look(spec["type"]); for (const char* k : {"anyOf", "oneOf"}) for (auto& x : spec[k].a) look(x["type"]);
    if (text || (!known && !guess)) return Json(v); std::string u = v; if (known) { u = trim(v); u = u == "True" ? "true" : u == "False" ? "false" : u == "None" ? "null" : u; } try { return Json::parse(u); } catch (std::exception&) { return Json(v); }
}
class CallParser { std::string_view t; size_t p = 0; bool ok = true;
    bool at(std::string_view w) { if (t.substr(p, w.size()) == w) { p += w.size(); return true; } return false; }
    std::string quoted() { size_t e = t.find(Q, p); if (e == t.npos) { ok = false; return ""; } std::string s(t.substr(p, e - p)); p = e + Q.size(); return s; }
    void sp() { while (p < t.size() && isspace((unsigned char)t[p])) p++; }
    Json value(int d) { Json v = value1(d); sp(); return v; }
    Json value1(int d) { if (d > 90) { ok = false; return {}; } sp(); if (at(Q)) return Json(quoted()); if (at("{")) return object(d); if (at("[")) { Json l = Json::arr(); sp(); if (at("]")) return l; do l.push(value(d + 1)); while (ok && at(",")); if (!at("]")) ok = false; return l; }
        size_t e = p; while (e < t.size() && t[e] != ',' && t[e] != '}' && t[e] != ']') e++; std::string s = trim(std::string(t.substr(p, e - p))); p = e; if (s == "True") s = "true"; if (s == "False") s = "false"; if (s == "None") s = "null"; try { return Json::parse(s); } catch (...) { return Json(s); } }
    Json object(int d) { Json o = Json::obj(); sp(); if (at("}")) return o; do { while (p < t.size() && isspace((unsigned char)t[p])) p++; std::string k; if (at(Q)) { k = quoted(); if (!at(":")) ok = false; } else { size_t e = t.find(':', p); if (e == t.npos) { ok = false; break; } k = trim(std::string(t.substr(p, e - p))); p = e + 1; } o.set(k, value(d + 1)); } while (ok && at(",")); if (!at("}")) ok = false; return o; }
public:
    explicit CallParser(std::string_view s) : t(s) {}
    bool parse(Call& c) { if (!at("call:")) return false; size_t e = t.find('{', p); if (e == t.npos) return false; c.name = trim(std::string(t.substr(p, e - p))); p = e + 1; c.args = object(0); return ok; }
};
}

// Changed from the original: a port to C++ of encoding_qwen4.py from Qwen/Qwen4-35B-A3B (Apache-2.0, Copyright 2026 Alibaba Cloud; licences/Apache-2.0-Qwen4.txt), with its literal prompt texts.
// The chat template of Qwen4 (as shipped with Qwen4-35B-A3B), written out in C++, and its XML-like tool calls.
#pragma once
#include "chatml.h"

namespace chatml4 {
using chat::trim; using chat::py; using chatml::json; using chatml::has;
// The conversation in pieces, cut where the maker's encoder (encoding_qwen4.py) cuts. control: <|im_start|> and the like are control tokens in this piece; elsewhere they are ordinary text.
struct Piece { std::string text; bool control; };
using Pieces = std::vector<Piece>;
[[noreturn]] inline void bad(const std::string& s) { throw std::runtime_error(s); }
inline void add(Pieces& r, std::string s, bool control) { if (!s.empty()) r.push_back({std::move(s), control}); }
inline std::string text(const Json& part) { return part["text"].truthy() ? py(part["text"]) : ""; }

inline void content(Pieces& r, const Json& c) {
    if (c.none()) return; if (c.str()) return add(r, c.s, false); if (!c.list()) return add(r, json(c), false);
    for (auto& i : c.a) { if (i.str()) { add(r, i.s, false); continue; } if (!i.map()) bad("Unexpected content part."); const Json& k = i["type"]; const std::string t = k.str() ? k.s : "";
        if (t == "text") add(r, text(i), false); else if (t == "image" || t == "image_url") add(r, "<|vision_start|><|image_pad|><|vision_end|>", true); else if (t == "video" || t == "video_url") add(r, "<|vision_start|><|video_pad|><|vision_end|>", true); else if (t == "audio" || t == "audio_url") add(r, "<|audio_start|><|audio_pad|><|audio_end|>", true);
        else bad("Unexpected content part type " + (k.none() ? "None" : py(k)) + ". Supported types are text, image, image_url, video, video_url, audio and audio_url."); }
}
inline std::string reasoning(const Json& c) {
    if (c.none()) return ""; if (c.str()) return c.s; if (!c.list()) return json(c); std::string r;
    for (auto& i : c.a) { if (i.str()) { r += i.s; continue; } if (!i.map()) bad("Unexpected reasoning part."); const Json& t = i["type"]; r += t.none() || (t.str() && t.s == "text") ? text(i) : json(i); } return r;
}
// The effort that applies. think: true, false or null (not asked for); effort: "xhigh", "high", "low", "off" or null.
inline std::string effort(const Json& think, const Json& e) {
    if (!think.none() && think.k != Json::Bool) bad("Unexpected enable_thinking " + py(think) + ". Expected true, false or none."); if (!e.none() && !(e.str() && (e.s == "xhigh" || e.s == "high" || e.s == "low" || e.s == "off"))) bad("Unexpected reasoning effort " + py(e) + ". Supported efforts are xhigh, high, low and off.");
    if (think.none() || think.b) { if (!think.none() && e.s == "off") bad("Conflicting thinking settings: enable_thinking=true with reasoning_effort=off."); return e.none() ? "high" : e.s; }
    if (!e.none() && e.s != "off") bad("Conflicting thinking settings: enable_thinking=false with reasoning_effort=" + e.s + "."); return "off";
}
inline void describe(Pieces& r, const Json& tools) {
    add(r, "# Tools\n\nYou may call one or more functions to assist with the user query.\n\nYou are provided with function signatures within <tools></tools> XML tags:\n<tools>\n", true);
    for (auto& t : tools.a) { if (!t.map()) bad("Unexpected tool spec " + py(t) + ". Expected a function schema dict."); const bool f = has(t, "function"); add(r, json(f && t["type"].str() && t["type"].s == "function" ? t : Json::obj().set("type", "function").set("function", f ? t["function"] : t)), false); add(r, "\n", true); }
    add(r, "</tools>\n\nIf you choose to call a function, use exactly this format:\n", true); add(r, "<tool_call>\n", true); add(r, "<function={function-name}>\n<parameter={parameter-name}>\n{parameter-value}\n</parameter>\n</function>\n", false); add(r, "</tool_call>", true);
}
inline void calls(Pieces& r, const Json& l) {
    if (!l.truthy()) return; if (!l.list()) bad("tool_calls must be a list.");
    for (auto& k : l.a) { if (!k.map()) bad("Unexpected tool call."); const Json& f = k["function"].map() ? k["function"] : k; const Json &n = f["name"], &g = f["arguments"]; std::string s = "<function=" + py(n) + ">\n";
        if (g.map()) for (auto& p : g.o) s += "<parameter=" + p.first + ">\n" + (p.second.str() ? p.second.s : json(p.second)) + "\n</parameter>\n"; else if (!g.none() && !(g.str() && trim(g.s).empty())) bad("Unexpected argument types. Expected dict.");
        add(r, "<tool_call>\n", true); add(r, s + "</function>\n", false); add(r, "</tool_call>", true); }
}
// Tool results in the order of the calls they answer; a row of results stays as it came when one of them has no known id or holds more than text.
inline std::vector<const Json*> ordered(const Json& messages) {
    std::vector<const Json*> r; std::vector<std::string> ids; std::vector<std::pair<size_t, const Json*>> row; bool known = true;
    auto flush = [&] { if (known) std::stable_sort(row.begin(), row.end(), [](auto& a, auto& b) { return a.first < b.first; }); for (auto& x : row) r.push_back(x.second); row.clear(); known = true; };
    for (auto& m : messages.a) { if (m.k == Json::Null) { flush(); continue; } if (!m.map()) bad("Unexpected message."); const Json& role = m["role"];
        if (!role.str() || role.s != "tool") { flush(); if (role.str() && role.s == "assistant") { ids.clear(); for (auto& c : m["tool_calls"].a) if (!c["id"].none()) ids.push_back(py(c["id"])); } r.push_back(&m); continue; }
        const Json &c = m["content"], &id = m["tool_call_id"]; if (c.list()) { for (auto& p : c.a) known &= p.str() || (p["type"].str() && p["type"].s == "text"); } else known &= c.none() || c.str();
        const size_t at = id.none() ? ids.size() : std::find(ids.begin(), ids.end(), py(id)) - ids.begin(); known &= at < ids.size(); row.push_back({at, &m}); }
    flush(); return r;
}
inline Pieces pieces(const Json& messages, const Json& tools, const Json& think = Json(), const Json& level = Json(), bool generation = true, const Json& preserve = Json()) {
    const std::string e = effort(think, level); if (!preserve.none() && preserve.k != Json::Bool) bad("Unexpected preserve_thinking " + py(preserve) + ". Expected true, false or none."); const bool all = preserve.none() || preserve.b; if (!messages.list()) bad("messages must be a list."); if (!tools.none() && !tools.list()) bad("tools must be a list.");
    Pieces r; add(r, "<|im_start|>system\n", true); add(r, "Reasoning effort is set to " + e + ".", false); if (!tools.a.empty()) { add(r, "\n\n", true); describe(r, tools); } add(r, "<|im_end|>\n", true);
    const auto M = ordered(messages); size_t last = 0; if (!all) for (size_t i = 0; i < M.size(); i++) if ((*M[i])["role"].str() && (*M[i])["role"].s == "user") last = i;      // reasoning before the last question goes
    for (size_t i = 0; i < M.size(); i++) { const Json& m = *M[i]; const Json& k = m["role"]; const std::string role = !k.str() ? "" : k.s == "developer" ? "system" : k.s;
        if (role == "system" || role == "user") { add(r, "<|im_start|>" + role + "\n", true); content(r, m["content"]); add(r, "<|im_end|>\n", true); }
        else if (role == "tool") { add(r, "<|im_start|>tool\n", true); content(r, m["content"]); add(r, "\n<|im_end|>\n", true); }
        else if (role == "assistant") { add(r, "<|im_start|>assistant\n", true); add(r, "<think>", true); if (all || i >= last) add(r, trim(reasoning(has(m, "reasoning_content") ? m["reasoning_content"] : m["reasoning"])), false); add(r, "</think>", true);
            Pieces c; content(c, m["content"]); auto cut = [](Piece& p, bool front) { std::string t = trim(front ? p.text + "x" : "x" + p.text); if (front) t.pop_back(); else t.erase(0, 1); p.text = t; return !t.empty(); };
            for (size_t j = 0; j < c.size(); j++) if (c[j].control || cut(c[j], true)) break; for (size_t j = c.size(); j-- > 0;) if (c[j].control || (!c[j].text.empty() && cut(c[j], false))) break; for (auto& p : c) add(r, std::move(p.text), p.control);
            calls(r, m["tool_calls"]); add(r, "<|im_end|>", true); add(r, "\n", true); }
        else bad("Unexpected message role " + (k.none() ? "None" : py(k)) + ". Supported roles are system, developer, user, assistant and tool."); }
    if (generation) { add(r, "<|im_start|>assistant\n", true); add(r, "<think>", true); if (e == "off") add(r, "</think>", true); } return r;
}
// The same as one text: byte for byte what chat_template.jinja gives.
inline std::string render(const Json& messages, const Json& tools, const Json& think = Json(), const Json& level = Json(), bool generation = true, const Json& preserve = Json()) { std::string r; for (auto& p : pieces(messages, tools, think, level, generation, preserve)) r += p.text; return r; }
// The tokens the model was trained on: every piece on its own, and no control tokens out of anybody's text.
inline std::vector<uint32_t> tokens(const Tokenizer& t, const Pieces& l) { std::vector<uint32_t> r; for (auto& p : l) { if (!p.control) { t.plain(p.text, r); continue; } auto v = t.encode(p.text); r.insert(r.end(), v.begin(), v.end()); } return r; }

// Text between <tool_call> and </tool_call> back to a call. Reads what the maker's parser reads, with two differences: a value may contain a closing tag, and the tool's own description says which values are text.
inline bool parse(const std::string& raw, const Json& tools, chat::Call& c) {
    const std::string t = trim(raw); const std::string F = "<function=", E = "</function>", P = "<parameter=", Q = "\n</parameter>"; if (!t.starts_with(F) || !t.ends_with(E)) return false;
    auto head = [&](size_t p, std::string& name) { for (size_t e = p; (e = t.find('>', e)) != t.npos; e++) { const size_t n = t.compare(e + 1, 1, "\n") == 0 ? 2 : t.compare(e + 1, 2, "\r\n") == 0 ? 3 : 0; if (n) { name = t.substr(p, e - p); return e + n; } } return std::string::npos; };       // the name ends at the first > at the end of a line
    c.name.clear(); c.args = Json::obj(); const size_t end = t.size() - E.size(); size_t p = head(F.size(), c.name); if (p == t.npos || p > end || c.name.empty()) return false; const size_t body = p;
    const Json* props = chat::parameters(tools, c.name);
    for (; (p = t.find(P, p)) != t.npos && p < end;) { if (p != body && t[p - 1] != '\n') { p++; continue; } std::string k; const size_t v = head(p + P.size(), k); if (v == t.npos || v > end) break;
        size_t q = t.npos; for (size_t f = v - 1, x; (x = t.find(Q, f)) != t.npos && x < end; f = x + 1) { if (x < v) continue; if (q == t.npos) q = x; size_t n = x + Q.size(); while (n < end && isspace((unsigned char)t[n])) n++; if (n == end || (t[n - 1] == '\n' && t.compare(n, P.size(), P) == 0)) { q = x; break; } }      // the first closing tag with a parameter or the end after it, else the first one
        if (q == t.npos) break; std::string s = t.substr(v, q - v); if (!s.empty() && s.back() == '\r') s.pop_back(); p = q + Q.size();
        c.args.set(k, chat::typed(s, props ? (*props)[k.c_str()] : Json(), true)); }
    return true;
}
}

// Part of Onylith, but it follows the work of others and stays under their licence: see THIRD_PARTY.md
// Contains the literal tool instruction of the template of openbmb/MiniCPM5-15B-A2.5B (Apache-2.0).
// The chat template of MiniCPM5, written out in C++, and its XML-like tool calls.
#pragma once
#include "chatml.h"

namespace minicpm {
using chat::trim; using chat::py; using chatml::json;
[[noreturn]] inline void bad(const std::string& s) { throw std::runtime_error(s); }
static const std::string BEFORE = "# Tools\n\nYou are provided with function signatures within <tools></tools> XML tags:\n<tools>", AFTER = "\n</tools>\n\nTool usage guidelines:\n- You may call zero or more functions. If no function calls are needed, just answer normally and do not include any <function ... </function>.\n- When calling a function, return an XML object within <function ... </function> using:\n<function name=\"function-name\"><param name=\"param-name\">param-value</param></function>\n- param-value may be multi-line. If it contains <, & or newline characters, wrap it in a CDATA block: <param name=\"param-name\"><![CDATA[...multi-line value...]]></param>", CDATA = "<![CDATA[", END = "</param>";
inline std::string left(const std::string& s) { return s.substr(std::min(s.find_first_not_of('\n'), s.size())); }
inline std::string right(const std::string& s) { const size_t e = s.find_last_not_of('\n'); return e == s.npos ? "" : s.substr(0, e + 1); }
// Byte for byte what chat_template.jinja gives; where the template raises or cannot go on, a runtime_error. think false: enable_thinking=false; true: anything else.
inline std::string render(const Json& messages, const Json& tools, bool think, bool generation = true) {
    const auto& M = messages.a; if (M.empty()) bad("No messages provided."); std::string r = "<s>"; const bool sys = M[0]["role"].str() && M[0]["role"].s == "system"; if (sys && !M[0]["content"].str()) bad("The system message must be text.");
    if (!tools.a.empty()) { std::string d = BEFORE; for (auto& t : tools.a) d += "\n" + json(t); d += AFTER; r += "<|im_start|>system\n"; const std::string sep = "<tool_def_sep>"; std::string c = sys ? M[0]["content"].s : sep; if (c.find(sep) == c.npos) c += "\n\n" + sep;
        size_t from = 0; for (size_t p; (p = c.find(sep, from)) != c.npos; from = p + sep.size()) r += c.substr(from, p - from) + d; r += c.substr(from) + "<|im_end|>\n"; }
    else if (sys) r += "<|im_start|>system\n" + M[0]["content"].s + "<|im_end|>\n";
    auto is = [&](size_t i, const char* n) { return M[i]["role"].str() && M[i]["role"].s == n; };
    for (size_t i = 0; i < M.size(); i++) { const Json& m = M[i]; const std::string text = m["content"].str() ? m["content"].s : "";
        if (is(i, "user") || (is(i, "system") && i)) r += "<|im_start|>" + m["role"].s + "\n" + text + "<|im_end|>\n";
        else if (is(i, "assistant")) { std::string th, c = text; if (m["reasoning_content"].str()) th = m["reasoning_content"].s; else if (size_t p = c.find("</think>"); p != c.npos) { th = right(c.substr(0, p)); if (size_t q = th.rfind("<think>"); q != th.npos) th.erase(0, q + 7); th = left(th); c = left(c.substr(c.rfind("</think>") + 8)); }
            r += "<|im_start|>assistant\n"; if (!th.empty()) r += "<think>\n" + right(left(th)) + "\n</think>\n\n" + left(c); else if (c.find("<think>") == c.npos && c.find("</think>") == c.npos) r += "<think>\n\n</think>\n\n" + left(c); else r += c;
            const Json& l = m["tool_calls"]; if (l.truthy() && !l.list()) bad("tool_calls must be a list."); bool line = !c.empty();
            for (auto& k : l.a) { const Json& f = k["function"].truthy() ? k["function"] : k; const Json& g = f["arguments"]; if (g.str() && !trim(g.s).empty()) bad("tool_call.arguments must be an object, not a string."); if (line) r += "\n"; line = true; r += "<function name=\"" + py(f["name"]) + "\">";
                for (auto& p : g.o) { const std::string v = p.second.str() ? p.second.s : json(p.second); r += "<param name=\"" + p.first + "\">" + (v.find_first_of("<&\n") != v.npos ? CDATA + v + "]]>" : v) + END; } r += "</function>"; }
            r += "<|im_end|>\n"; }
        else if (is(i, "tool")) { if (m["content"].k == Json::Undef) bad("A tool result has no content."); if (!i || !is(i - 1, "tool")) r += "<|im_start|>user"; r += "\n<tool_response>\n" + (m["content"].str() ? text : json(m["content"])) + "\n</tool_response>"; if (i + 1 == M.size() || !is(i + 1, "tool")) r += "<|im_end|>\n"; } }
    if (generation) r += std::string("<|im_start|>assistant\n") + (think ? "<think>\n" : "<think>\n\n</think>\n\n"); return r;
}
// For the server, before render: the template drops content that is not a string without a word (or prints it as JSON, in a tool result). A list of text parts becomes one text, as in the other templates here; no content becomes "".
inline void flatten(Json& m) {
    const Json& c = m["content"]; if (c.str()) return; std::string r; if (c.list()) for (auto& i : c.a) { if (i["text"].k == Json::Undef) bad("Unexpected item type in content."); r += py(i["text"]); } else if (!c.none()) { if (m["role"].s == "tool") return; bad("Unexpected content type."); } m.set("content", r);
}

// Calls: <function name="f"><param name="p">value</param><param name="q"><![CDATA[value]]></param></function>
inline size_t skip(const std::string& t, size_t p) { while (p < t.size() && isspace((unsigned char)t[p])) p++; return p; }
// Reads name="..." and the > after it, from p, just behind <function or <param. Returns the place behind the >, or npos.
inline size_t named(const std::string& t, size_t p, std::string& name) {
    size_t q = skip(t, p); if (q == p || t.compare(q, 4, "name")) return t.npos; q = skip(t, q + 4); if (q >= t.size() || t[q] != '=') return t.npos; q = skip(t, q + 1); if (q >= t.size() || (t[q] != '"' && t[q] != '\'')) return t.npos;
    const size_t e = t.find(t[q], q + 1); if (e == t.npos) return e; name = trim(t.substr(q + 1, e - q - 1)); q = skip(t, e + 1); return q < t.size() && t[q] == '>' && !name.empty() ? q + 1 : t.npos;
}
// Whether text behind <function may still become a call; if not, the model only writes about the mark. Looks as far as the first <param.
inline bool maybe(const std::string& t) {
    size_t p = skip(t, 0); if (p == t.size()) return true; const size_t n = std::min<size_t>(4, t.size() - p); if (!p || t.compare(p, n, "name", n)) return false; p = skip(t, p + n); if (p >= t.size()) return true; if (t[p] != '=') return false; p = skip(t, p + 1); if (p >= t.size()) return true; if (t[p] != '"' && t[p] != '\'') return false;
    p = t.find(t[p], p + 1); if (p == t.npos) return true; p = skip(t, p + 1); if (p >= t.size()) return true; if (t[p] != '>') return false; p = skip(t, p + 1); return t.compare(p, 6, "<param", std::min<size_t>(6, t.size() - p)) == 0;
}
// The text between the marks <function and </function> back to a call. Open: a CDATA value has not ended, so this </function> belongs to the value. The template does not escape ]]> in a value: a value that itself shows a call with CDATA (deep: a <param ...> with <![CDATA[ right behind it) is read as nested, else the call would run with half a value. last: no more text comes, so take the first end that fits. Values are plain text; the tool's own description says which ones are not strings.
enum Read { No, Yes, Open };
inline Read parse(const std::string& t, const Json& tools, chat::Call& c, bool last = false) {
    c.name.clear(); c.args = Json::obj(); size_t p = named(t, 0, c.name); if (p == t.npos) return No; const Json* props = chat::parameters(tools, c.name);
    auto opens = [&](size_t at) { std::string s; return t.compare(at, 6, "<param") == 0 && named(t, at + 6, s) != t.npos; };
    while ((p = skip(t, p)) < t.size()) { std::string k, v; if (t.compare(p, 6, "<param")) return No; const size_t at = named(t, p + 6, k); if (at == t.npos) return No; size_t d = skip(t, at);
        if (t.compare(d, CDATA.size(), CDATA) == 0) { d += CDATA.size(); size_t q = d, x = d; int deep = 0; for (;; q++) { q = t.find("]]>", q); if (q == t.npos) return t.size() - d >= 3 && trim(t.substr(d)).ends_with("]]>") ? No : Open; for (std::string s; (x = t.find("<param", x)) < q; x += 6) if (const size_t b = named(t, x + 6, s); b != t.npos && t.compare(skip(t, b), CDATA.size(), CDATA) == 0) deep++; if (!last && deep) { deep--; continue; } const size_t e = skip(t, q + 3); if (t.compare(e, END.size(), END)) continue; p = skip(t, e + END.size()); if (p == t.size() || opens(p)) break; }      // the value may hold ]]></param> itself: it ends where another parameter or nothing follows
            v = t.substr(d, q - d); }
        else { const size_t q = t.find(END, at); if (q == t.npos) return No; for (size_t x = at; (x = t.find("<param", x)) < q; x++) if (opens(x)) return No; v = t.substr(at, q - at); p = q + END.size(); }      // a parameter that begins inside a value: its closing tag is missing
        c.args.set(k, chat::typed(v, props ? (*props)[k.c_str()] : Json(), false)); }
    return Yes;
}
}

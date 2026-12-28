// Part of Onylith, but it follows the work of others and stays under their licence: see THIRD_PARTY.md
// Contains the literal tool instruction of that template, which comes from Qwen (Alibaba Cloud, Apache-2.0) and is also in Ornith's (MIT), by their model cards.
// The chat template of the Qwen family (as shipped with Ornith 1.5 9B), written out in C++, and its XML-like tool calls.
#pragma once
#include "text.h"

namespace chatml {
using chat::trim; using chat::py;
// Python's json.dumps(x, ensure_ascii=False)
inline std::string json(const Json& j) { switch (j.k) { case Json::Undef: case Json::Null: return "null"; case Json::Bool: return j.b ? "true" : "false"; case Json::Num: { auto n = chat::number(j.s); return n == "inf" ? "Infinity" : n == "-inf" ? "-Infinity" : n; }
    case Json::Str: { std::string r = "\""; for (unsigned char c : j.s) { if (c == '"' || c == '\\') { r += '\\'; r += c; } else if (c == '\n') r += "\\n"; else if (c == '\r') r += "\\r"; else if (c == '\t') r += "\\t"; else if (c == '\b') r += "\\b"; else if (c == '\f') r += "\\f"; else if (c < 32) { char t[8]; snprintf(t, 8, "\\u%04x", c); r += t; } else r += c; } return r + '"'; }
    case Json::Arr: { std::string r = "["; for (size_t i = 0; i < j.a.size(); i++) r += (i ? ", " : "") + json(j.a[i]); return r + "]"; } case Json::Obj: { std::string r = "{"; for (size_t i = 0; i < j.o.size(); i++) r += (i ? ", " : "") + json(Json(j.o[i].first)) + ": " + json(j.o[i].second); return r + "}"; } } return ""; }
inline bool has(const Json& o, const char* n) { return o[n].k != Json::Undef; }
inline std::string content(const Json& c, bool system) {
    if (c.str()) return c.s; if (c.none()) return ""; if (!c.list()) throw std::runtime_error("Unexpected content type."); std::string r;
    for (auto& i : c.a) { const std::string& t = i["type"].s; if (has(i, "image") || has(i, "image_url") || t == "image") { if (system) throw std::runtime_error("System message cannot contain images."); r += "<|vision_start|><|image_pad|><|vision_end|>"; } else if (has(i, "video") || t == "video") { if (system) throw std::runtime_error("System message cannot contain videos."); r += "<|vision_start|><|video_pad|><|vision_end|>"; } else if (has(i, "text")) r += py(i["text"]); else throw std::runtime_error("Unexpected item type in content."); }
    return r;
}
static const char* CALLS = "\n</tools>\n\nIf you choose to call a function ONLY reply in the following format with NO suffix:\n\n<tool_call>\n<function=example_function_name>\n<parameter=example_parameter_1>\nvalue_1\n</parameter>\n<parameter=example_parameter_2>\nThis is the value for the second parameter\nthat can span\nmultiple lines\n</parameter>\n</function>\n</tool_call>\n\n<IMPORTANT>\nReminder:\n- Function calls MUST follow the specified format: an inner <function=...></function> block must be nested within <tool_call></tool_call> XML tags\n- Required parameters MUST be specified\n- You may provide optional reasoning for your function call in natural language BEFORE the function call, but NOT after\n- If there is no function call available, answer the question like normal with your current knowledge and do not tell the user about function calls\n</IMPORTANT>";
inline std::string render(const Json& messages, const Json& tools, bool think, bool generation = true) {
    const auto& M = messages.a; if (M.empty()) throw std::runtime_error("No messages provided."); std::string r; const bool sys = M[0]["role"].s == "system"; auto left = [](std::string s) { s.erase(0, std::min(s.find_first_not_of('\n'), s.size())); return s; };
    if (tools.list() && !tools.a.empty()) { r = "<|im_start|>system\n# Tools\n\nYou have access to the following functions:\n\n<tools>"; for (auto& t : tools.a) r += "\n" + json(t); r += CALLS; if (sys) { auto c = trim(content(M[0]["content"], true)); if (!c.empty()) r += "\n\n" + c; } r += "<|im_end|>\n"; }
    else if (sys) r = "<|im_start|>system\n" + trim(content(M[0]["content"], true)) + "<|im_end|>\n";
    bool asked = false; for (auto& m : M) if (m["role"].s == "user") { auto c = trim(content(m["content"], false)); asked |= !(c.starts_with("<tool_response>") && c.ends_with("</tool_response>")); } if (!asked) throw std::runtime_error("No user query found in messages.");
    for (size_t i = 0; i < M.size(); i++) { const Json& m = M[i]; const std::string& role = m["role"].s; std::string c = trim(content(m["content"], false));
        if (role == "system") { if (i) throw std::runtime_error("System message must be at the beginning."); }
        else if (role == "user") r += "<|im_start|>user\n" + c + "<|im_end|>\n";
        else if (role == "assistant") { std::string th; if (m["reasoning_content"].str()) th = m["reasoning_content"].s; else if (size_t p = c.find("</think>"); p != std::string::npos) { th = c.substr(0, p); while (!th.empty() && th.back() == '\n') th.pop_back(); if (size_t q = th.rfind("<think>"); q != std::string::npos) th.erase(0, q + 7); th = left(th); c = left(c.substr(c.rfind("</think>") + 8)); }
            r += "<|im_start|>assistant\n<think>\n" + trim(th) + "\n</think>\n\n" + c; bool first = true;
            if (m["tool_calls"].list()) for (auto& k : m["tool_calls"].a) { const Json& f = has(k, "function") ? k["function"] : k; r += std::string(first ? trim(c).empty() ? "" : "\n\n" : "\n") + "<tool_call>\n<function=" + py(f["name"]) + ">\n"; first = false; const Json& g = f["arguments"]; if (!g.map() && g.k != Json::Undef) throw std::runtime_error("tool call arguments must be a JSON object"); for (auto& p : g.o) r += "<parameter=" + p.first + ">\n" + (p.second.map() || p.second.list() ? json(p.second) : py(p.second)) + "\n</parameter>\n"; r += "</function>\n</tool_call>"; }
            r += "<|im_end|>\n"; }
        else if (role == "tool") { if (i && M[i - 1]["role"].s != "tool") r += "<|im_start|>user"; r += "\n<tool_response>\n" + c + "\n</tool_response>"; if (i + 1 == M.size() || M[i + 1]["role"].s != "tool") r += "<|im_end|>\n"; }
        else throw std::runtime_error("Unexpected message role."); }
    if (generation) r += std::string("<|im_start|>assistant\n") + (think ? "<think>\n" : "<think>\n\n</think>\n\n"); return r;
}
// Text between <tool_call> and </tool_call> back to a call. Values are plain text; the tool's own description says which ones are not strings.
inline bool parse(const std::string& t, const Json& tools, chat::Call& c) {
    size_t p = t.find("<function="); if (p == std::string::npos) return false; size_t e = t.find('>', p); if (e == std::string::npos) return false; c.name = trim(t.substr(p + 10, e - p - 10)); c.args = Json::obj(); if (c.name.empty()) return false; p = e + 1; const size_t end = t.rfind("</function>"); if (end == std::string::npos || end < p) return false;
    const Json* props = chat::parameters(tools, c.name);
    while ((p = t.find("<parameter=", p)) != std::string::npos && p < end) { e = t.find('>', p); if (e == std::string::npos) return false; const std::string k = trim(t.substr(p + 11, e - p - 11)); size_t next = t.find("\n<parameter=", e), q = t.rfind("</parameter>", next == std::string::npos ? end : next); if (q == std::string::npos || q < e) return false;      // the last closing tag before the next parameter: a value may itself contain one
        std::string v = t.substr(e + 1, q - e - 1); if (!v.empty() && v[0] == '\n') v.erase(0, 1); if (!v.empty() && v.back() == '\n') v.pop_back(); c.args.set(k, chat::typed(v, props ? (*props)[k.c_str()] : Json(), false)); p = q + 12; }
    return true;
}
}

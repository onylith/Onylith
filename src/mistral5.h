// Part of Onylith, but it follows the work of others and stays under their licence: see THIRD_PARTY.md
// Changed from the original: a port to C++ (MIT, Copyright (c) 2023-2026 The ggml authors; licences/MIT-ggml.txt).
// The chat template of Mistral 5 (as written out in llama.cpp's models/templates/mistralai-NemoChonk.jinja, MIT), in C++, and its tool calls: [TOOL_CALLS]name[ARGS]{...}
#pragma once
#include "chatml.h"

namespace mistral5 {
using chatml::json;
[[noreturn]] inline void bad(const std::string& s) { throw std::runtime_error(s); }
struct State { bool text = false; std::string sep; };
inline std::string content(const Json& m, State& st) {
    const Json& c = m["content"]; st.sep = st.text ? "\n\n" : ""; std::string r; if (c.str() && !c.s.empty()) { r = st.sep + c.s; st.text = true; } else if (c.truthy()) { if (!c.list()) bad("Unsupported content for " + m["role"].s);
        for (auto& p : c.a) { if (p["type"].s != "text") bad("Unsupported content for " + m["role"].s); if (p["text"].truthy()) { r += st.sep + p["text"].s; st.sep = ""; st.text = true; } } }
    return r;
}
// effort: low, high or max. Arguments of calls may be text or an object.
inline std::string render(const Json& messages, const Json& tools, const std::string& effort) {
    const auto& M = messages.a; std::string r = "<s>"; bool firstUser = true; State st; std::vector<Json> calls, results; if (effort != "low" && effort != "high" && effort != "max") bad("reasoning_effort must be low, high or max");
    for (size_t i = 0; i < M.size(); i++) { const Json& m = M[i]; const std::string& role = m["role"].s; const bool first = !i || M[i - 1]["role"].s != role, last = i + 1 == M.size() || M[i + 1]["role"].s != role; if (first || role == "system") st.text = false;
        if (role == "system") r += "[SYSTEM_PROMPT]" + content(m, st) + "[/SYSTEM_PROMPT]";
        else if (role == "user") {
            if (firstUser) { firstUser = false; if (tools.truthy()) { r += "[AVAILABLE_TOOLS]["; for (size_t k = 0; k < tools.a.size(); k++) { const Json& f = tools.a[k]["function"]; Json s = Json::obj().set("name", f["name"]).set("description", f["description"].truthy() ? f["description"] : Json("")).set("parameters", f["parameters"].truthy() ? f["parameters"] : Json::obj()); r += (k ? ", " : "") + json(Json::obj().set("type", "function").set("function", s)); } r += "][/AVAILABLE_TOOLS]"; }
                r += "[MODEL_SETTINGS]" + json(Json::obj().set("reasoning_effort", effort)) + "[/MODEL_SETTINGS]"; }
            if (first) r += "[INST]"; r += content(m, st); if (last) r += "[/INST]"; }
        else if (role == "assistant") { if (m["reasoning_content"].truthy()) { r += "[THINK]" + m["reasoning_content"].s + "[/THINK]"; st.text = false; } r += content(m, st); if (first) calls.clear(); for (auto& c : m["tool_calls"].a) calls.push_back(c);
            if (last) { for (auto& c : calls) { const Json& a = c["function"]["arguments"]; r += "[TOOL_CALLS]" + c["function"]["name"].s + "[ARGS]" + (!a.truthy() ? "{}" : a.str() ? a.s : json(a)); } if (!m["prefix"].truthy()) r += "</s>"; } }
        else if (role == "tool") { results.push_back(m); if (last) { auto put = [&](const Json& x) { State s; r += "[TOOL_RESULTS]" + content(x, s) + "[/TOOL_RESULTS]"; }; auto same = [](const Json& a, const Json& b) { return a.str() && b.str() && a.s == b.s; };
            for (auto& c : calls) if (c["id"].truthy()) for (auto& x : results) if (same(x["tool_call_id"], c["id"])) put(x); for (auto& x : results) { bool known = false; for (auto& c : calls) known |= same(x["tool_call_id"], c["id"]); if (!x["tool_call_id"].truthy() || !known) put(x); } results.clear(); calls.clear(); } }
        else bad("Unsupported role: " + role); }
    return r;
}
// The text behind [TOOL_CALLS] back to a call: name[ARGS]{...}
inline bool parse(const std::string& t, chat::Call& c) { const size_t p = t.find("[ARGS]"); if (p == t.npos) return false; c.name = chat::trim(t.substr(0, p)); if (c.name.empty()) return false; const std::string a = chat::trim(t.substr(p + 6)); try { c.args = a.empty() ? Json::obj() : Json::parse(a); } catch (std::exception&) { return false; } return c.args.map(); }
}

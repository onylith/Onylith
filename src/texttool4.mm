// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// tool4 TOKENIZER.bin: one JSON request per line, one JSON answer per line
#include "chatml4.h"
#include <iostream>
int main(int c, char** v) { std::unique_ptr<Tokenizer> t; if (c > 1) t.reset(new Tokenizer(v[1])); std::string l; while (std::getline(std::cin, l)) { std::string out; try { Json j = Json::parse(l); const std::string& k = j["cmd"].s;
    auto ids = [](const std::vector<uint32_t>& x) { std::string r = "["; for (size_t i = 0; i < x.size(); i++) r += (i ? "," : "") + std::to_string(x[i]); return r + "]"; };
    if (k == "tok") out = ids(t->encode(j["text"].s)); else if (k == "plain") { std::vector<uint32_t> r; t->plain(j["text"].s, r); out = ids(r); }
    else if (k == "call") { chat::Call x; out = chatml4::parse(j["text"].s, j["tools"], x) ? Json::obj().set("name", x.name).set("args", x.args).dump() : "null"; }
    else { try { auto p = chatml4::pieces(j["messages"], j["tools"], j["think"], j["effort"], j["gen"].truthy(), j["preserve"]); Json a = Json::arr(); for (auto& x : p) a.push(Json::arr().push(x.text).push(x.control)); out = Json::obj().set("text", chatml4::render(j["messages"], j["tools"], j["think"], j["effort"], j["gen"].truthy(), j["preserve"])).set("pieces", a).set("ids", t ? Json(ids(chatml4::tokens(*t, p))) : Json()).dump(); } catch (std::runtime_error& e) { out = Json::obj().set("refused", e.what()).dump(); } }
    } catch (std::exception& e) { out = Json::obj().set("error", e.what()).dump(); } puts(out.c_str()); } }

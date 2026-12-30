// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// texttool5 tok|detok|hidden|template|flat|call|maybe TOKENIZER.bin: one JSON value per line, one JSON answer per line
#include "minicpm.h"
#include <iostream>
int main(int c, char** v) { if (c < 3) return 1; Tokenizer t(v[2]); std::string l, cmd = v[1]; while (std::getline(std::cin, l)) { std::string out; try { Json j = Json::parse(l);
    if (cmd == "tok") { auto i = t.encode(j.s); out = "["; for (size_t k = 0; k < i.size(); k++) out += (k ? "," : "") + std::to_string(i[k]); out += "]"; }
    else if (cmd == "detok") { std::vector<uint32_t> i; for (auto& x : j.a) i.push_back((uint32_t)x.num(0)); out = Json(t.decode(i)).dump(); }
    else if (cmd == "hidden") { Json a = Json::arr(); for (uint32_t i = 0; i < t.size(); i++) if (t.isSpecial[i]) a.push((int)i); out = a.dump(); }      // tokens the reader never sees
    else if (cmd == "template" || cmd == "flat") { try { if (cmd == "flat") { Json l = Json::arr(); for (Json m : j["messages"].a) { minicpm::flatten(m); l.push(m); } j.set("messages", l); } out = Json(minicpm::render(j["messages"], j["tools"], j["think"].k != Json::Bool || j["think"].b, j["gen"].truthy())).dump(); } catch (std::runtime_error&) { out = "null"; } }
    else if (cmd == "maybe") out = minicpm::maybe(j.s) ? "true" : "false";
    else { chat::Call k; auto r = minicpm::parse(j["text"].s, j["tools"], k, j["last"].truthy()); out = r == minicpm::Open ? "\"open\"" : r == minicpm::No ? "null" : Json::obj().set("name", k.name).set("args", k.args).dump(); }
    } catch (std::exception& e) { out = Json::obj().set("error", e.what()).dump(); } puts(out.c_str()); } }

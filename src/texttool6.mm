// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// texttool6 tok|detok|template|call TOKENIZER.bin: one JSON value per line, one JSON answer per line
#include "mistral5.h"
#include <iostream>
int main(int c, char** v) { if (c < 3) return 1; Tokenizer t(v[2]); std::string l, cmd = v[1]; while (std::getline(std::cin, l)) { std::string out; try { Json j = Json::parse(l);
    if (cmd == "tok") { auto i = t.encode(j.s); out = "["; for (size_t k = 0; k < i.size(); k++) out += (k ? "," : "") + std::to_string(i[k]); out += "]"; }
    else if (cmd == "detok") { std::vector<uint32_t> i; for (auto& x : j.a) i.push_back((uint32_t)x.num(0)); out = Json(t.decode(i)).dump(); }
    else if (cmd == "template") { try { out = Json(mistral5::render(j["messages"], j["tools"], j["effort"].s)).dump(); } catch (std::runtime_error&) { out = "null"; } }
    else { chat::Call k; out = mistral5::parse(j.s, k) ? Json::obj().set("name", k.name).set("args", k.args).dump() : "null"; }
    } catch (std::exception& e) { out = Json::obj().set("error", e.what()).dump(); } puts(out.c_str()); } }

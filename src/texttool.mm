// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Test helper: reads one JSON value per line, writes one JSON value per line.  texttool tok|template|call TOKENIZER.bin
#include "chatml.h"
#include <iostream>
int main(int c, char** v) { if (c < 3) return 1; Tokenizer t(v[2]); std::string l, cmd = v[1]; while (std::getline(std::cin, l)) { try { Json j = Json::parse(l);
    if (cmd == "tok") { auto i = t.encode(j.s); std::string r = "["; for (size_t k = 0; k < i.size(); k++) r += (k ? "," : "") + std::to_string(i[k]); puts((r + "]").c_str()); }
    else if (cmd == "detok") { std::vector<uint32_t> i; for (auto& x : j.a) i.push_back((uint32_t)x.num(0)); puts(Json(t.decode(i)).dump().c_str()); }
    else if (cmd == "chatml") { std::string x; try { x = Json(chatml::render(j["messages"], j["tools"], j["think"].truthy(), j["gen"].truthy())).dump(); } catch (std::runtime_error&) { x = "null"; } puts(x.c_str()); }
    else if (cmd == "xmlcall") { chat::Call k; bool ok = chatml::parse(j["text"].s, j["tools"], k); puts(ok ? Json::obj().set("name", k.name).set("args", k.args).dump().c_str() : "null"); }
    else if (cmd == "template") puts(Json(chat::render(j["messages"], j["tools"], j["think"].truthy(), j["preserve"].truthy(), j["gen"].truthy())).dump().c_str());
    else { chat::Call k; bool ok = chat::CallParser(j.s).parse(k); puts(ok ? Json::obj().set("name", k.name).set("args", k.args).dump().c_str() : "null"); } } catch (std::exception& e) { puts((std::string("{\"error\":") + Json(e.what()).dump() + "}").c_str()); } } }

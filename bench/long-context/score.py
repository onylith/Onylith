# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""score.py NAME...: judges the saved answers (out-NAME.json) with the patterns of items.py; A-D is the main figure, E apart."""
import json,re,sys
from items import Q
key={i:(m,n) for i,_,m,n in Q}
def right(i,a): a=a.replace("**",""); m,n=key[i]; return all(re.search(x,a,re.I|re.S) for x in m) and not any(re.search(x,a,re.I) for x in n)
for name in sys.argv[1:]:
    d=json.load(open(f"out-{name}.json")); o={x["id"]:right(x["id"],x["a"]) for x in d["answers"]}; print(name,d["tokens"],"tokens |",*(f"{k} {sum(v for i,v in o.items() if i[0]==k)}/6" for k in "ABCDE"),"| A-D",sum(v for i,v in o.items() if i[0]!="E"),"of 24 | cut off",sum(x.get("end")=="length" for x in d["answers"]))
    for x in d["answers"]:
        if not o[x["id"]]: print("   WRONG",x["id"],x["q"],"->",x["a"])

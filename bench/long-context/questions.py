# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""questions.py NAME CHARACTERS [think]: one text of that length with the made-up facts of items.py spread evenly, read once; then 30 questions, each on its own right after the text (T=0). Server: 127.0.0.1:18080."""
import http.client,json,random,re,sys,time
from items import FACTS,Q
name,size,think=sys.argv[1],int(sys.argv[2]),"think" in sys.argv[3:]; random.seed(11); w=open("wiki.txt").read(); assert size<len(w); w=w[:size]; step=size/len(FACTS); place=[int(step*(i+random.uniform(.1,.9))) for i in range(len(FACTS))]
for p,f in sorted(zip(place,FACTS),reverse=True): k=w.find("\n",p); k=len(w) if k<0 else k; w=w[:k]+"\n "+f+" \n"+w[k:]
at=[w.index(f) for f in FACTS]; assert at==sorted(at) and all(w.count(f)==1 for f in FACTS)
def ask(msgs,limit):
    c=http.client.HTTPConnection("127.0.0.1",18080,timeout=3000); t0=time.time(); c.request("POST","/v1/chat/completions",json.dumps({"messages":msgs,"max_tokens":limit,"temperature":0,"chat_template_kwargs":{"enable_thinking":think,**({"thinking_budget":1500} if think else {})}}),{"Content-Type":"application/json"}); r=c.getresponse(); j=json.loads(r.read())
    if r.status!=200: sys.exit(f"HTTP {r.status}: {j}")
    m=j["choices"][0]["message"]; return m.get("content") or "",m.get("reasoning_content") or "",j["usage"]["prompt_tokens"],j["timings"].get("cache_n",0),time.time()-t0,j["choices"][0].get("finish_reason")
def right(a,must,no): a=a.replace("**",""); return all(re.search(x,a,re.I|re.S) for x in must) and not any(re.search(x,a,re.I) for x in no)
q={"role":"user","content":w+"\n\nThis was the text. Questions about it follow. Answer now only with: read."}; a,_,n,_,s,_=ask([q],600 if think else 8); print(f"{name}: {n} tokens read in {s:.0f} s",flush=True); base=[q,{"role":"assistant","content":a}]; out=[]
for i,t,must,no in Q:
    a,h,p,kept,s,end=ask(base+[{"role":"user","content":t+"\nAnswer in one short sentence, only with what the text says. When something changed in the course of the text, the latest state counts. If the text does not say it, answer exactly: NOT IN THE TEXT."}],1700 if think else 80); ok=right(a,must,no)
    if kept<n*.9: sys.exit(f"STOP: the text was read again ({kept} of {p} kept)")
    out.append(dict(id=i,ok=ok,q=t,a=a,thought=h,s=s,end=end)); json.dump(out,open(f"part-{name}.json","w"),indent=1); print(f"  {i} {'ok   ' if ok else 'WRONG'} {s:5.1f} s | {a.strip()[:170]!r}",flush=True)
print(name,n,"tokens:",*(f"{k} {sum(o['ok'] for o in out if o['id'][0]==k)}/6" for k in "ABCDE"),"| total",sum(o["ok"] for o in out),"of",len(out),flush=True); json.dump(dict(name=name,tokens=n,think=think,depth=[round(x/len(w),4) for x in at],answers=out),open(f"out-{name}.json","w"),indent=1); print("DONE",name,flush=True)

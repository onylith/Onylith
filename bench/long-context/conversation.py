# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""conversation.py: one conversation with Qwen4 that grows to about 463,000 tokens; at every stop three short questions, at the end ten hidden codes. Needs wiki.txt (see README.md) and the server on 127.0.0.1:18080."""
import http.client,json,time,random,sys
random.seed(7); w=open("wiki.txt").read(); stops=[32000,131000,262000,393000,474000]
places="archive harbour library museum station bakery garden theatre hospital bridge".split(); A="silver golden crimson violet amber copper scarlet indigo".split(); B="anchor willow compass meadow falcon lantern orchard glacier".split(); depth=[2,9,17,26,38,49,60,72,85,96]; code={}
w=w[:int(474000*4.28)]
for p,x in sorted(zip(depth,places),reverse=True): code[x]=f"{random.choice(A)}-{random.choice(B)}-{random.randint(10,99)}"; k=len(w)*p//100; w=w[:k]+f"\nNote for the reader: the access code of the {x} is {code[x]}.\n"+w[k:]
def ask(msgs,limit):
    c=http.client.HTTPConnection("127.0.0.1",18080,timeout=3000); t0=time.time(); c.request("POST","/v1/chat/completions",json.dumps({"messages":msgs,"stream":True,"max_tokens":limit,"temperature":0,"stream_options":{"include_usage":True},"chat_template_kwargs":{"enable_thinking":False}}),{"Content-Type":"application/json"}); r=c.getresponse(); text="";first=last=0;u={};tm={}
    if r.status!=200: print("HTTP",r.status,r.read()[:300],flush=True); sys.exit(1)
    for l in r:
        if l.startswith(b"data: {"):
            j=json.loads(l[6:]); u=j.get("usage") or u; tm=j.get("timings") or tm
            for k in j["choices"]:
                if k["delta"].get("content"): last=time.time()-t0; first=first or last; text+=k["delta"]["content"]
    n=u.get("completion_tokens",0); return text,dict(first=first,n=n,tps=(n-1)/(last-first) if last>first else 0,prompt=u["prompt_tokens"],kept=tm.get("cache_n"),t=tm)
U=lambda t:{"role":"user","content":t}; S=lambda t:{"role":"assistant","content":t}; hist=[]; at=0; out=[]
Q=(("code","Write a Python function that merges two sorted lists, with a docstring and three asserts."),("story","Write a short story about a lighthouse keeper."),("dutch","Schrijf een productomschrijving in het Nederlands voor een houten snijplank met naam erin gelaserd."))
for s in stops:
    e=len(w)*s//stops[-1]; q=U(w[at:e]+"\n\nThis is a part of a long text. Answer only with: read."); at=e; a,i=ask(hist+[q],8); new=i["prompt"]-i["kept"]; hist+=[q,S(a)]
    print(f"{i['prompt']} tokens in the conversation; read {new} new in {i['first']:.1f} s = {new/i['first']:.0f} t/s",flush=True); out.append(["read",i]); T=M=0
    for name,t in Q:
        b,i=ask(hist+[U(t)],200); T+=i["n"]-1; M+=(i["n"]-1)/i["tps"]; out.append([name,i,b]); print(f"   {name:6} first word {i['first']:.1f} s, wrote {i['n']} at {i['tps']:.1f} t/s",flush=True)
    print(f"   together {T/M:.1f} t/s",flush=True)
a,i=ask(hist+[U("What are the access codes of these ten places: "+", ".join(places)+"? One line per place, as `place: code`.")],200); print(f"{sum(code[p] in a for p in places)} of 10 codes right, first word {i['first']:.1f} s",flush=True); out.append(["codes",i,a,code]); json.dump(out,open("conversation.json","w"),indent=1); print("ALL-DONE",flush=True)

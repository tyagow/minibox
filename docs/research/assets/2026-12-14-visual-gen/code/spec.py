import json, sys, time, urllib.request
SP = sys.argv[1]
SCHEMA = """Return ONLY JSON, no prose. Schema:
{"kind":"status"|"compare"|"flow","title":"<=6 words PT-BR","big":"main number or short verdict, <=8 chars","items":[{"label":"<=4 words","value":"<=10 chars","tone":"good"|"bad"|"neutral"}],"steps":["<=4 words each"],"next":"<=8 words"}
Rules: status -> 2-4 items; compare -> exactly 2 items (the options) and big = recommended option; flow -> 3-6 steps, items may be empty."""
out = {}
for s in json.load(open(f"{SP}/exp/samples.json")):
    body = {"model":"OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q4_K_M","temperature":0.2,"max_tokens":600,
            "reasoning_effort":"low",
            "messages":[{"role":"system","content":"You turn an AI agent report into a visual card spec. "+SCHEMA},
                        {"role":"user","content":s["text"]}]}
    t=time.time()
    req=urllib.request.Request("http://127.0.0.1:8000/v1/chat/completions",data=json.dumps(body).encode(),headers={"Content-Type":"application/json"})
    r=json.load(urllib.request.urlopen(req,timeout=300))
    dt=time.time()-t
    txt=r["choices"][0]["message"]["content"].strip()
    txt=txt[txt.find("{"):txt.rfind("}")+1]
    try: spec=json.loads(txt); ok=True
    except Exception as e: spec={"raw":txt}; ok=False
    out[s["id"]]={"seconds":round(dt,1),"valid_json":ok,"usage":r.get("usage"),"spec":spec}
    print(s["id"], round(dt,1), "s", ok, json.dumps(spec,ensure_ascii=False))
json.dump(out,open(f"{SP}/exp/specs.json","w"),ensure_ascii=False,indent=1)

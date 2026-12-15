import json, sys, time, urllib.request
SP, url, model = sys.argv[1], sys.argv[2], sys.argv[3]
samples = json.load(open(f"{SP}/exp/samples.json"))
for s in samples:
    body={"model":model,"temperature":0.3,"max_tokens":3500,"reasoning_effort":"low","messages":[
      {"role":"system","content":"Write ONE self-contained animated SVG (720x420, dark background, SMIL or CSS animation, 3-4 s, no external fonts or images) that explains the report at a glance in Portuguese. Use only facts from the text. Output only the SVG."},
      {"role":"user","content":s["text"]}]}
    t=time.time()
    r=json.load(urllib.request.urlopen(urllib.request.Request(url,data=json.dumps(body).encode(),headers={"Content-Type":"application/json"}),timeout=600))
    txt=r["choices"][0]["message"]["content"]; a=txt.find("<svg"); b=txt.rfind("</svg>")
    svg=txt[a:b+6] if a>=0 and b>a else ""
    tag=sys.argv[4]
    open(f"{SP}/exp/out/svg_{tag}_{s['id']}.svg","w").write(svg)
    print(tag, s["id"], round(time.time()-t,1),"s", len(svg),"chars", "ok" if svg else "NO SVG", r.get("usage",{}).get("completion_tokens"))

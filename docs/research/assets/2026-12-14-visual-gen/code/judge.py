# Local VLM judge: extracts 4 frames from a video, asks the local Qwen4 (vision) to score them
# against a checklist derived from the source text. usage: judge.py <video.mp4> [checklist.json]
import base64, json, subprocess, sys, tempfile, time, urllib.request, os
video = sys.argv[1]
checks = json.load(open(sys.argv[2])) if len(sys.argv) > 2 else [
  "A white rocket is visible and it lifts off (moves up) during the clip",
  "A circular progress ring is mostly GREEN (about 95%) with only a SMALL red slice",
  "The ring does NOT end fully red or mostly red",
  "A radar dish is visible with an orange or red warning light",
  "No garbled text or random letters appear",
  "Clean, premium, calm motion-graphics look (no glitches, no melting shapes)"]
d = tempfile.mkdtemp()
dur = float(subprocess.run(["ffprobe","-v","error","-show_entries","format=duration","-of","csv=p=0",video],capture_output=True,text=True).stdout.strip())
imgs=[]
for i,t in enumerate([0.1*dur,0.4*dur,0.7*dur,0.97*dur]):
    p=f"{d}/f{i}.jpg"; subprocess.run(["ffmpeg","-loglevel","error","-y","-ss",str(t),"-i",video,"-frames:v","1","-vf","scale=640:-2",p])
    imgs.append(base64.b64encode(open(p,"rb").read()).decode())
content=[{"type":"text","text":"These are 4 frames in time order from a 5-second explainer clip. Score each check from 0 to 10 and explain in one short line. Return ONLY JSON: {\"scores\":[{\"check\":...,\"score\":n,\"why\":...}],\"overall\":n}. Checks:\n- "+"\n- ".join(checks)}]
content+= [{"type":"image_url","image_url":{"url":"data:image/jpeg;base64,"+b}} for b in imgs]
body={"model":"OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q4_K_M","temperature":0,"max_tokens":4000,"reasoning_effort":"low","messages":[{"role":"user","content":content}]}
t=time.time()
r=json.load(urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:8000/v1/chat/completions",data=json.dumps(body).encode(),headers={"Content-Type":"application/json"}),timeout=600))
m=r["choices"][0]["message"]; txt=m.get("content") or m.get("reasoning_content") or ""; txt=txt[txt.find("{"):txt.rfind("}")+1]
res=json.loads(txt); res["seconds"]=round(time.time()-t,1); res["video"]=os.path.basename(video)
print(json.dumps(res,ensure_ascii=False,indent=1))

import json,base64,wave,re,sys,urllib.request,urllib.error,time,pathlib
sys.path.insert(0,'E:/wt/xmas'); from say import K
def speak(f,text,style,voice):
    body={'model':'gemini-3.8-flash-tts','input':[{'type':'user_input','content':[{'type':'text','text':text,'annotations':[{'type':'speech_metadata','style':style}]}]}],'response_modalities':['audio'],'generation_config':{'speech_config':[{'voice':voice}]}}
    req=urllib.request.Request('https://generativelanguage.googleapis.com/v1beta/interactions',data=json.dumps(body).encode(),headers={'Content-Type':'application/json','x-goog-api-key':K})
    for i in range(5):
        try: r=json.load(urllib.request.urlopen(req,timeout=90)); break
        except urllib.error.HTTPError as e:
            m=e.read().decode('utf-8','replace')
            if e.code not in (429,500,503): return print(f,e.code,re.sub(r'\s+',' ',m)[:300])
            time.sleep(8*(i+1))
    else: return print(f,'gave up')
    for s in r.get('steps',[]):
        for c in s.get('content') or []:
            if c.get('type')=='audio':
                d=base64.b64decode(c['data']); f=pathlib.Path(f); f.parent.mkdir(exist_ok=True,parents=True)
                if d[:4]==b'RIFF': f.write_bytes(d)
                else:
                    w=wave.open(str(f),'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(int((re.search(r'rate=(\d+)',c.get('mime_type','')) or [0,24000])[1])); w.writeframes(d); w.close()
                w=wave.open(str(f)); print(f.name,round(w.getnframes()/w.getframerate(),2),'s'); return True
    print(f,'no audio',json.dumps(r)[:200])

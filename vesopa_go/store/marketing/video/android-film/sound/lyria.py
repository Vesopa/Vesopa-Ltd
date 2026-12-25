import json,base64,sys,urllib.request,urllib.error,concurrent.futures as cf,re,pathlib
sys.path.insert(0,'E:/wt/xmas'); from say import K
BASE="Instrumental only: no vocals, no choir, no humming, no speech. Clean studio recording, no vinyl noise, no crowd, no room ambience, no risers or loud noise sweeps. It lies under a calm narrator, so the middle stays open and nothing competes with a voice. "
GO=BASE+"A 72-second score for a premium technology product film: minimal, modern, confident and warm, with a lot of space. 112 BPM, E major. Felt piano, warm analogue synth pulse, muted plucked guitar, round sub bass, finger snaps and very light crisp percussion. [0:00 - 0:05] One warm held chord and three single piano notes. [0:05 - 0:19] A gentle pulse begins, a simple memorable plucked motif. [0:19 - 0:45] Light groove with snaps and bass, optimistic. [0:45 - 0:51] Pulls back to pulse and piano. [0:51 - 1:07] Opens up, uplifting, fuller but still elegant. [1:07 - 1:12] Resolves on one warm final chord that rings out to silence."
XM=BASE+"A 76-second score for a premium technology company's Christmas film: elegant, modern, heartfelt and warm, minimal, with a lot of space. 120 BPM, E major. Felt piano, celesta, soft real strings, tiny sleigh bells, warm synth pulse, round bass, very light brushed percussion. An original melody that feels like Christmas; do not quote any existing song. [0:00 - 0:10] Celesta and felt piano alone, tender, unhurried. [0:10 - 0:40] A gentle pulse and light sleigh bells join, hopeful, changing a little every six seconds. [0:40 - 0:46] Pulls back to piano and strings. [0:46 - 1:10] Opens up, joyful and warm, strings lift, still elegant. [1:10 - 1:16] Resolves on one warm final chord with a last celesta note that rings out to silence."
def make(a):
    n,p=a; body={'model':'lyria-4','input':p,'response_format':{'type':'audio','mime_type':'audio/wav'}}
    try: r=json.load(urllib.request.urlopen(urllib.request.Request('https://generativelanguage.googleapis.com/v1beta/interactions',data=json.dumps(body).encode(),headers={'Content-Type':'application/json','x-goog-api-key':K,'Api-Revision':'2026-05-20'}),timeout=300))
    except urllib.error.HTTPError as e: return print(n,e.code,re.sub(r'\s+',' ',e.read().decode('utf-8','replace'))[:400])
    for s in r.get('steps',[]):
        for c in s.get('content') or []:
            if c.get('type')=='audio': d=base64.b64decode(c['data']); pathlib.Path(f'music/{n}.wav').write_bytes(d); print(n,len(d)//1024,'KB'); return
    print(n,'none',json.dumps(r)[:300])
with cf.ThreadPoolExecutor(4) as ex: list(ex.map(make,[('go1',GO),('go2',GO),('xm1',XM),('xm2',XM)]))

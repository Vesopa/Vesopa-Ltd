import sys,json; from amix import *
T=json.load(open(H+'timing/timing.json')); SRT=open('E:/wt/g-merge/vesopa_go/store/marketing/video/android-film/vesopa-go-android.srt',encoding='utf-8').read()
S=[int(a)*60+float(b.replace(',','.')) for a,b in re.findall(r'00:(\d\d):(\d\d,\d+) -->',SRT)]; TOT=72.2; N=int(TOT*R)
pick=json.load(open('pick.json')) if len(sys.argv)<2 else {}; V=np.zeros((N,2)); lines=[]
T['devices']['phrases']=[[' '.join(p[0] for p in T['devices']['phrases']),0.,5.]]; names=list(T); start={n:S[i]-T[n]['at'] for i,n in enumerate(names)}
for i,n in enumerate(names):
    tx=[p[0] for p in T[n]['phrases']]; tx[0]='This is Vesopa Go.' if n=='logo' else tx[0]; best=None
    for k in ((pick['g-'+n],) if 'g-'+n in pick else (1,2)):
        ps,ok=phrases(f'g-{n}.{k}',tx); ps=[squeeze(p,.24) for p in ps]; need=sum(len(p)/R for p in ps); c=(ok<.9,need)
        if pick.get('g-'+n)==k or best is None or (c<best[0] and 'g-'+n not in pick): best=(c,k,ps,ok)
        if pick.get('g-'+n)==k: break
    _,k,ps,ok=best; end=(S[i+1]-.18 if i+1<len(S) else TOT-1.2); t=-9.
    for j,p in enumerate(ps):
        want=S[i]+T[n]['phrases'][j][1]; at=max(want,t+.10); rest=sum(len(q)/R+.10 for q in ps[j:])-.10; lim=(S[i]+T[n]['phrases'][j+1][1]-.08) if j+1<len(ps) else end
        q=max(1.,min(1.13,(len(p)/R)/max(.3,lim-at),1.13)) if len(p)/R>lim-at else 1.; p=quicker(p,q); put(V,p,at); t=at+len(p)/R; lines.append((round(at,2),round(t,2),round(at-want,2),round(q,2),tx[j]))
    for p,x_ in zip(ps,tx):
        a_,b_=[20*np.log10(np.sqrt((s_**2).mean())+1e-7) for s_ in (p[:int(.012*R)],p[-int(.12*R):-int(.06*R)])]
        if max(a_,b_)>-32: print('  !! cut in a sound',n,x_,round(a_),round(b_))
    print(n,'take',k,'heard %.2f'%ok)
for l in lines: print(*l)
M=read(H+'music/go2.wav')[:N]; M=np.vstack([M,np.zeros((max(0,N-len(M)),2))]); V=V*db(-17-lufs(V)); V=space(V,.05,.5)
M=duck(M*db(-19.5-lufs(M)),V,7.5); M[-int(.5*R):]*=np.linspace(1,0,int(.5*R))[:,None]
fx=np.zeros((N,2)); s=start; ph=lambda n,j:S[names.index(n)]+T[n]['phrases'][j][1]
for j in range(5): put(fx,pop([659.3,740,830.6,987.8,1108.7][j]),ph('arc',j)+.06,.10,-.5+.25*j)
put(fx,tap(),ph('d_sale',1)-.05+.605,.42); put(fx,tap(),s['d_pay']+T['d_pay']['dur']-1.45+.605,.42); put(fx,pop(1318.5),s['d_qr']+2.2,.13)
put(fx,bell([987.8,1318.5,1661.2]),s['d_paid']+.12,.16)
for j in range(4): put(fx,pop([830.6,987.8,1108.7,1318.5][j]),ph('benefits',j)+.06,.08)
fx=space(fx,.35); X=finish(V+M+fx); X[-int(.25*R):]*=np.linspace(1,0,int(.25*R))[:,None]
print('voice',round(lufs(V),1),'music',round(lufs(M),1),'whole',round(lufs(X),1),'peak',round(20*np.log10(np.abs(X).max()),1))
w=wave.open(H+'look/go-mix.wav','wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(R); w.writeframes((X*32767).astype(np.int16).tobytes()); w.close()
subprocess.run([FF,'-v','error','-y','-i','E:/wt/g-merge/vesopa_go/store/marketing/video/android-film/vesopa-go-android.mp4','-i',H+'look/go-mix.wav','-map','0:v','-map','1:a','-c:v','copy','-c:a','aac','-b:a','192k','-shortest','-movflags','+faststart',H+'look/vesopa-go-film.mp4'],check=True)
# captions from where the words really are, a scene at a time
def ts(s): return '%02d:%02d:%06.3f'%(0,int(s//60),s%60)
out='WEBVTT\n'; i=0
for n in names:
    k=len(T[n]['phrases']); L=lines[i:i+k]; i+=k; out+='\n%s --> %s\n%s\n'%(ts(L[0][0]),ts(L[-1][1]+.25),' '.join(l[4] for l in L).replace('go dot vesopa dot com','go.vesopa.com'))
open(H+'look/vesopa-go-film.vtt','w',encoding='utf-8',newline='\n').write(out)

import sys,json; from amix import *
O=10.15; END=6.4; TOT=O+60+END; N=int(TOT*R)
P={'open':[(1.65,'Merry Christmas.'),(5.6,'Nadolig Llawen.'),(8.3,'This was our year.')],
'r1':[(.35,"On the till, it's a couple of taps."),(2.95,"And it's on the bill.")],
'r2':[(.35,'Customers see every item.'),(2.15,'One tap,'),(2.9,'and their points are there.')],
'r3':[(.3,'The till sends the total.'),(1.85,'They tap their card.'),(3.22,'Paid.')],
'r4':[(.3,'In the kitchen,'),(1.45,'one touch,'),(2.3,"and the order's done.")],
'r5':[(.35,'This is Vesopa Go.'),(2.35,'Your whole till, in your hand.')],
'r6':[(.3,'Coming next, the Vesopa Reader.'),(2.95,"One tap, and you know who's at the bar.")],
'r7':[(.25,'Want another song?'),(1.5,'Just touch it.')],
'r8':[(.35,'No card machine?'),(1.8,'They pay on your phone.'),(3.62,'Done.')],
'r9':[(.35,'Hungry?'),(1.25,'Order for yourself.'),(3.0,'And skip the queue.')],
'r10':[(.45,'And your members get an app of their own.')],
'end':[(.6,'From all of us at Vesopa.'),(2.7,'Merry Christmas.')]}
at0=lambda n: 0. if n=='open' else O+60 if n=='end' else O+6*(int(n[1:])-1)
length=lambda n: O if n=='open' else END if n=='end' else 6.
pick=json.load(open('xpick.json')); V={}; words={}
for n,ph in P.items():
    b=np.zeros((int(length(n)*R),2)); tx=[t for _,t in ph]; c=[]
    for k in ([pick[n]] if n in pick else (1,2)):
        ps,ok=phrases(f'x-{n}.{k}',tx) if n!='open' else phrases(f'x-{n}.{k}',['Merry Christmas.','Nadolig Llawen.','This was our year.']); ps=[squeeze(p,.3) for p in ps]; c.append((ok<.8,sum(map(len,ps)),k,ps,ok))
    _,_,k,ps,ok=min(c,key=lambda z:z[:2]); t=-9; words[n]=[]
    for j,((w,tt),p) in enumerate(zip(ph,ps)):
        lim=ph[j+1][0]-.06 if j+1<len(ph) else length(n)-.5; s=max(w,t+.08); q=1.
        if s+len(p)/R>lim: q=min(1.1,(len(p)/R)/max(.3,lim-s)); p=quicker(p,q)
        put(b,p,s); t=s+len(p)/R; e=[round(20*np.log10(np.sqrt((z**2).mean())+1e-7)) for z in (p[:int(.012*R)],p[-int(.12*R):-int(.06*R)])]; words[n].append([round(s,2),round(t,2),tt]); print(n,k,round(s,2),round(t,2),'late %.2f'%(s-w),'x%.2f'%q,e,'heard %.2f'%ok,tt)
    V[n]=b
json.dump(words,open('xwords.json','w'))
F=json.load(open('taps.json')); fx={n:np.zeros((int(length(n)*R),2)) for n in P}
for n,d in F.items():
    for f in d['down']: put(fx[n],tap(),f/24,.42)
A,B,C_,D_=784.0,1046.5,1318.5,1568.0
put(fx['r2'],bell([A,B]),58/24,.13); put(fx['r3'],bell([A,B,C_]),73/24,.15); put(fx['r6'],bell([A,B]),78/24,.13); put(fx['r8'],pop(B),56/24,.13); put(fx['r8'],bell([A,B,C_]),85/24,.15); put(fx['r4'],bell([B],dec=6),46/24,.11)
put(fx['open'],bell([523.3,784.0,1046.5,1318.5],.14,2.6),.25,.13); put(fx['end'],bell([523.3,784.0,1046.5,1318.5,1568.0],.12,2.2),2.55,.10)
for n in fx: fx[n]=space(fx[n],.35)
v=np.zeros((N,2)); e=np.zeros((N,2))
for n in P: put(v,V[n],at0(n)); put(e,fx[n],at0(n))
def warm(f,d): t=np.arange(int(d*R))/R; return sum(a*np.sin(2*np.pi*f*k*t+q) for k,a,q in ((1,1,0),(1.003,.7,1.1),(.997,.7,2.3),(2,.16,.4),(3,.04,1.9)))*np.clip(np.minimum(t/1.6,(d-t)/2.2),0,1)**1.5
lead=np.zeros((N,2))
for k,f in enumerate((65.41,130.81,196.0,261.63,329.63)): put(lead,warm(f,7.),.15,(.05,.035,.022,.016,.011)[k],(-.3,.3,-.5,.5,0)[k])
for t_,f in ((.25,659.3),(.95,1046.5),(2.35,784.0),(3.05,1318.5),(3.75,1046.5)): put(lead,bell([f],dec=2.4),t_,.035,.3 if f<900 else -.3)
g=db(-17-lufs(v)); M=read(H+'music/xm3.wav')[:N]; M=np.vstack([M,np.zeros((max(0,N-len(M)),2))]); v=space(v*g,.06,.6); m=duck(M*db(-19-lufs(M))+space(lead,.4,1.6)*1.5,v,7.5); m[-int(1.2*R):]*=np.linspace(1,0,int(1.2*R))[:,None]
whole=v+e+m; G=db(-15.5-lufs(whole)); X=finish(whole,-15.5); print('voice',round(lufs(v),1),'music',round(lufs(m),1),'whole',round(lufs(X),1),'sum of the parts peaks',round(20*np.log10(np.abs(whole*G).max()),1))
def wav(x,f): w=wave.open(f,'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(R); w.writeframes((np.clip(x,-1,1)*32767).astype(np.int16).tobytes()); w.close()
import os; os.makedirs('xout',exist_ok=True); wav(X,'xout/whole.wav')
lim=lambda x: ff(x*G,f'alimiter=limit={db(-2)}:attack=5:release=120:level=disabled'); parts=lim(v+e); wav(lim(m),'xout/score.wav')
for n in P: a=int(at0(n)*R); x=parts[a:a+int(length(n)*R)].copy(); i=int(.004*R); x[:i]*=np.linspace(0,1,i)[:,None]; o=int(.05*R); x[-o:]*=np.linspace(1,0,o)[:,None]; wav(x,f'xout/{n}.wav')
# the last ten seconds: a soft wooden tick, then a warm low bell and glass, no noise
b=np.zeros((int(13.4*R),2))
for s in range(10): put(b,tone(1250 if s%2==0 else 940,.12,48,((1,1),(2.71,.3)),.0008),s,.20+.02*s)
put(b,tone(65.4,2.6,1.9,((1,1),(2,.35),(3,.12)),.004),10.,.42); put(b,bell([523.3,784.0,1046.5,1318.5,1568.0,2093.0],.05,2.0),10.0,.15); b=space(b,.3); wav(b*.95/max(.95,np.abs(b).max()),'xout/last.wav')
b=np.zeros((2*R,2)); put(b,tone(1250,.12,48,((1,1),(2.71,.3)),.0008),0,.3); put(b,tone(940,.12,48,((1,1),(2.71,.3)),.0008),1,.27); wav(b,'xout/tick.wav')

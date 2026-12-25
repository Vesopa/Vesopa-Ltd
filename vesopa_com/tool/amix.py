"""The sound of our films: a close voice in front, composed music that makes room for it, a few small clean sounds. No room noise."""
import json,re,wave,subprocess,difflib,numpy as np,imageio_ffmpeg
FF=imageio_ffmpeg.get_ffmpeg_exe(); R=48000; db=lambda v:10**(v/20); H='E:/wt/xmas/'
def ff(x,af,ch=2):
    p=subprocess.run([FF,'-v','error','-f','f32le','-ar',str(R),'-ac',str(ch),'-i','-','-af',af,'-f','f32le','-ar',str(R),'-ac',str(ch),'-'],input=np.asarray(x,np.float32).tobytes(),capture_output=True); assert p.returncode==0,p.stderr[-300:]
    return np.frombuffer(p.stdout,np.float32).reshape(-1,ch).copy()
def read(f,af='anull',ch=2):
    p=subprocess.run([FF,'-v','error','-i',f,'-vn','-af',af,'-ac',str(ch),'-ar',str(R),'-f','f32le','-'],capture_output=True); return np.frombuffer(p.stdout,np.float32).reshape(-1,ch).copy()
def lufs(x):
    e=subprocess.run([FF,'-hide_banner','-f','f32le','-ar',str(R),'-ac','2','-i','-','-af','ebur128=peak=true','-f','null','-'],input=x.astype(np.float32).tobytes(),capture_output=True).stderr.decode('utf-8','replace'); return float(re.findall(r'I:\s+(-?[\d.]+|-inf) LUFS',e)[-1])
def env(x,ms=10): n=int(ms*R/1000); y=np.abs(x).reshape(-1); return np.sqrt(np.convolve(y**2,np.ones(n)/n,'same')+1e-12)
def trim(x,th=.0016,pre=.05,post=.2):
    e=env(x); on=np.nonzero(e>th)[0]; a,b=max(0,on[0]-int(pre*R)),min(len(x),on[-1]+int(post*R)); y=x[a:b].copy(); i=int(.012*R); o=int(.15*R); y[:i]*=np.linspace(0,1,i); y[-o:]*=np.linspace(1,0,o); return y
def squeeze(x,most):                                    # no pause inside a phrase longer than `most`
    q=env(x,20)<.005; out=[]; i=0
    while i<len(x):
        j=i
        while j<len(x) and q[j]==q[i]: j+=1
        out.append((x[i:j],q[i])); i=j
    r=[]; m=int(most*R)
    for s,quiet in out:
        if quiet and len(s)>m: h=m//2; s=np.concatenate([s[:h],s[-(m-h):]])
        r.append(s)
    return np.concatenate(r)
VO='highpass=f=70,equalizer=f=220:t=q:w=1:g=1.2,equalizer=f=350:t=q:w=1.2:g=-1.5,equalizer=f=4500:t=q:w=1:g=1.5,acompressor=threshold=0.09:ratio=2.6:attack=8:release=160:makeup=1.6'
W=None
def rest(e,a,b):                                       # the middle of the longest rest between two words, not the gap inside a 't'
    z=e[a:max(b,a+2)]
    for th in (.0016,.003,.006,.02,9.):
        q=np.r_[0,(z<th).astype(int),0]; d=np.diff(q); r=max(zip(np.nonzero(d==1)[0],np.nonzero(d==-1)[0]),key=lambda p:p[1]-p[0],default=(0,0))
        if r[1]-r[0]>.09*R or th>1: return a+int((r[0]+r[1])/2)
def phrases(take,texts):
    """The take cut into its phrases, at the quietest point between their words."""
    global W; W=W or json.load(open(H+'words/words.json'))
    if take not in W:                                   # not timed word by word: cut at its longest pauses
        x=read(H+f'takes/{take}.wav',VO,1)[:,0]; e=env(x,20); q=np.r_[0,(e<.006).astype(int),0]; d=np.diff(q); g=sorted(((b-a,a,b) for a,b in zip(np.nonzero(d==1)[0],np.nonzero(d==-1)[0]) if a>.3*R and b<len(x)-.3*R),reverse=True)[:len(texts)-1]; c=[0]+sorted((a+b)//2 for _,a,b in g)+[len(x)]; return [trim(x[a:b]) for a,b in zip(c,c[1:])],1.
    w=W[take]; x=read(H+f'takes/{take}.wav',VO,1)[:,0]; n=lambda s:re.sub(r'[^a-z0-9]','',s.lower())
    got=''; at=[]
    for a in w: at.append(len(got)); got+=n(a[0])
    want=''.join(map(n,texts)); sm=difflib.SequenceMatcher(None,want,got,False); ok=sm.ratio(); cuts=[0]; pos=0; e=env(x,20)
    for t in texts[:-1]:
        pos+=len(n(t)); g=None
        for b in sm.get_matching_blocks():
            if b.a<=pos<=b.a+b.size and b.size: g=b.b+pos-b.a
        if g is None: g=int(pos*len(got)/len(want))
        k=min(range(1,len(w)),key=lambda i:abs(at[i]-g)); a=max(int((w[k-1][1]+.12)*R),cuts[-1]+1200); cuts.append(rest(e,a,int(max(w[k][2]-.1,w[k][1]+.1)*R)))
    cuts.append(len(x)); return [trim(x[a:b]) for a,b in zip(cuts,cuts[1:])],ok
def quicker(x,k): return ff(x[:,None],f'atempo={k:.4f}',1)[:,0] if k>1.004 else x
def put(b,x,t,g=1.,pan=0.):
    if x.ndim==1: x=np.stack([x*np.sqrt((1-pan)/2)*1.4142,x*np.sqrt((1+pan)/2)*1.4142],1)
    i=int(t*R); k=0 if i>=0 else -i; i=max(i,0); n=min(len(x)-k,len(b)-i)
    if n>0: b[i:i+n]+=x[k:k+n]*g
def tone(f,d,dec,h=((1,1),(2,.22),(3,.07)),att=.004): t=np.arange(int(d*R))/R; return sum(a*np.sin(2*np.pi*f*m*t) for m,a in h)*np.exp(-t*dec)*np.minimum(1,t/att)
def tap(): t=np.arange(int(.07*R))/R; return (np.sin(2*np.pi*(260+500*np.exp(-t*220))*t)*np.exp(-t*75)+.25*np.sin(2*np.pi*1900*t)*np.exp(-t*260))*np.minimum(1,t/.0008)*np.minimum(1,(t[-1]-t)/.01)
def pop(f=1318.5): return tone(f,.22,26,((1,1),(2,.12)),.003)
def bell(fs,gap=.09,dec=4.2):
    o=np.zeros(int((gap*len(fs)+1.5)*R)); 
    for k,f in enumerate(fs): s=tone(f,1.4,dec,((1,1),(2.0,.18),(3.01,.09),(4.2,.03))); o[int(k*gap*R):int(k*gap*R)+len(s)]+=s
    return o
def space(x,g=.16,t=1.1):                              # a small clean plate, made from the sound itself only
    r=np.random.default_rng(3); n=int(t*R); ir=np.stack([r.normal(size=n),r.normal(size=n)],1)*np.exp(-np.arange(n)/R*6.2)[:,None]; ir[:int(.012*R)]=0; ir/=np.sqrt((ir**2).sum(0)); N=len(x)+n; F=np.fft
    w=F.irfft(F.rfft(x,N,axis=0)*F.rfft(ir,N,axis=0),N,axis=0)[:len(x)]; return x+w*g
def duck(m,v,deep=8.,quick=.09,slow=.55):               # the music steps back under the voice and comes up again slowly
    e=env(v.mean(1),40)[::480]; on=(e>.012).astype(float); g=0.; out=[]
    look=int(.18*100); on=np.array([on[i:i+look].max() if i<len(on) else 0 for i in range(len(on))])
    for o in on: g+=(o-g)*(1-np.exp(-.01/(quick if o>g else slow))); out.append(g)
    G=np.interp(np.arange(len(m)),np.arange(len(out))*480,out); return m*(10**(-deep*G/20))[:,None]
def finish(x,goal=-15.):
    x=x*db(goal-lufs(x)); return ff(x,f'alimiter=limit={db(-1.4)}:attack=5:release=120:level=disabled')

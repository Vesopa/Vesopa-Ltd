import sys, pathlib, time
sys.path.insert(0,'C:/Users/Pontardawe/develop/Vesopa-Ltd/.claude/skills/vesopa-ops/scripts')
import vesopa_ssh as v
H=pathlib.Path(__file__).parent; A='/home/vesopasoftware/web/vesopaepos.com/private/nodeapp'; T='/home/vesopasoftware/tmp-blogs-'+time.strftime('%Y%m%d%H%M%S'); BK='/home/vesopasoftware/backups/blog_posts-'+time.strftime('%Y%m%d-%H%M%S')+'.json'
c=v.connect(); s=c.open_sftp(); s.mkdir(T)
have=set(s.listdir(A+'/public/uploads')); imgs=sorted((H/'img').glob('*.jpg')); new=[i for i in imgs if i.name not in have]; print(len(new),'new pictures,',len(imgs)-len(new),'already there and left alone')
for i in new: s.put(str(i),f'{A}/public/uploads/{i.name}')
for n in ('publish.js','posts.json'): s.put(str(H/n),f'{T}/{n}')
s.close()
v.run(c,f"chown vesopasoftware:vesopasoftware {A}/public/uploads/blog-*.jpg && chown -R vesopasoftware:vesopasoftware {T} && chmod 644 {A}/public/uploads/blog-*.jpg")
st=v.run(c,f"cd {A} && touch {BK} && chown vesopasoftware {BK} && chmod 600 {BK} && sudo -u vesopasoftware $(command -v node) {T}/publish.js {T}/posts.json {BK} {' '.join(a for a in sys.argv[1:] if a.replace('-','').isalnum())}")
v.run(c,f"rm -r {T}; ls -l {BK}"); c.close(); sys.exit(st)

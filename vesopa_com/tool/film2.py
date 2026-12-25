"""The film in one piece: opening, ten scenes with their words, closing card, and the finished sound."""
import cv2,numpy as np,subprocess,imageio_ffmpeg,os,glob
FF=imageio_ffmpeg.get_ffmpeg_exe(); OUT='E:/wt/xmas/look/vesopa-christmas-2026.mp4'
pr=subprocess.Popen([FF,'-v','error','-y','-f','rawvideo','-pix_fmt','bgr24','-s','1920x1080','-r','24','-i','-','-i','E:/wt/xmas/xout/whole.wav','-c:v','libx264','-preset','fast','-crf','21','-maxrate','5M','-bufsize','10M','-pix_fmt','yuv420p','-c:a','aac','-b:a','192k','-shortest','-movflags','+faststart',OUT],stdin=subprocess.PIPE)
last=None; w=lambda f: pr.stdin.write(f.tobytes())
op=[f'E:/wt/xmas/ov/open/{i:03d}.jpg' for i in range(244)]; first=None
def scene(n):
    c=cv2.VideoCapture(f'E:/wt/xmas/out/r{n}-1080.mp4'); o=None; a=None
    for i in range(144):
        ok,x=c.read(); f=f'E:/wt/xmas/ov/r{n}/{i:03d}.png'
        if os.path.exists(f): p=cv2.imread(f,-1); a=p[:,:,3]; o=cv2.multiply(p[:,:,:3],cv2.merge([a]*3),scale=1/255.); ia=cv2.merge([255-a]*3)
        y0=560; y=x[y0:].copy(); y=cv2.add(cv2.multiply(y,ia[y0:],scale=1/255.),o[y0:]) ; x[y0:]=y; yield x
def pre(p): return p
g=scene(1); first=[next(g) for _ in range(6)]
for i,f in enumerate(op):
    x=cv2.imread(f); w(x)
    last=x
for i,x in enumerate(first): k=(i+1)/7; w(cv2.addWeighted(last,1-k,x,k,0))
for x in g: w(x); last=x
for n in range(2,11):
    for x in scene(n): w(x); last=x
for i in range(154):
    x=cv2.imread(f'E:/wt/xmas/ov/end/{i:03d}.jpg')
    if i<10: x=cv2.addWeighted(last,1-(i+1)/11,x,(i+1)/11,0)
    if i>=144: x=(x*(1-(i-143)/10)).astype(np.uint8)
    w(x)
pr.stdin.close(); pr.wait(); print('film',os.path.getsize(OUT)//1024,'KB')
subprocess.run([FF,'-v','error','-y','-i',OUT,'-vf','scale=1280:-2:flags=lanczos','-c:v','libx264','-preset','medium','-crf','23','-pix_fmt','yuv420p','-c:a','copy','-movflags','+faststart','E:/wt/g-merge/vesopa_com/site/film/vesopa-christmas-2026.mp4'],check=True); print('all done')

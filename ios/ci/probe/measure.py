import sys,os,subprocess,io,base64,numpy as np
from PIL import Image
import imageio_ffmpeg
from skimage.metrics import peak_signal_noise_ratio as psnr, structural_similarity as ssim
F=imageio_ffmpeg.get_ffmpeg_exe();D=sys.argv[1]
def m(a,b): 
    a,b=np.asarray(a.convert('RGB')),np.asarray(b.convert('RGB')); return f"PSNR {psnr(a,b):.1f} SSIM {ssim(a,b,channel_axis=2):.3f}"
def sharp(a): g=np.asarray(a.convert('L')).astype(float); return f"{np.abs(np.diff(g,axis=1)).mean():.2f}"
def show(n,*ims):
    w=Image.new('RGB',(420*len(ims),420))
    for i,a in enumerate(ims):
        cx,cy=a.width//2-210,a.height//2-60; w.paste(a.crop((cx,cy,cx+420,cy+420)),(420*i,0))
    b=io.BytesIO();w.save(b,'JPEG',quality=92);print("SHOT",n,base64.b64encode(b.getvalue()).decode())
def fit169(im):
    h=im.width*9/16; return im.crop((0,(im.height-h)/2,im.width,(im.height+h)/2)) if h<=im.height else im
def insta(im,w,q=75):
    i=im.resize((w,round(im.height*w/im.width)),Image.LANCZOS);b=io.BytesIO();i.save(b,'JPEG',quality=q);return Image.open(io.BytesIO(b.getvalue())).convert('RGB')
for n in("src.jpg","small.jpg"):
    s=Image.open(f"{D}/{n}").convert('RGB')
    for t in("auto","169"):
        o=Image.open(f"{D}/out-{n}-{t}.jpg");o.load();r=(fit169(s) if t=="169" else s).resize(o.size,Image.LANCZOS)
        print("RESULT",n,t,o.size,m(o,r),"sharpness out/ref",sharp(o),sharp(r));show(f"{n[:3]}{t}",r,o.convert('RGB'))
        for w in(1080,1440):
            a,b=insta(fit169(s) if t=="169" else s,w),insta(o.convert('RGB'),w);ref=(fit169(s) if t=="169" else s).resize(a.size,Image.LANCZOS)
            print("RESULT  instagram-sim",w,"original:",m(a,ref),sharp(a),"| optimized:",m(b.resize(a.size),ref),sharp(b))
def frame(p,vf="null"):
    r=subprocess.run([F,"-v","error","-ss","1","-i",p,"-frames:v","1","-vf",vf,"-f","image2pipe","-c:v","png","-"],capture_output=True);return Image.open(io.BytesIO(r.stdout)).convert('RGB')
for n in("v4k","v1080","vsar","vhevc"):
    for t in("auto","169"):
        p=f"{D}/out-{n}.mov-{t}.mp4";o=frame(p);r=frame(f"{D}/{n}.mov",f"scale={o.width}:{o.height}:flags=lanczos")
        i=subprocess.run([F,"-i",p],capture_output=True,text=True).stderr;print("RESULT",n,t,o.size,m(o,r),"sharpness",sharp(o),sharp(r),[l.strip()[:200] for l in i.splitlines() if "Video:" in l])
        show(n+t,r,o)

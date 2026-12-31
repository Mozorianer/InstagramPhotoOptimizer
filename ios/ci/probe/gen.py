# deterministic test material: mosaic of real photos (native detail), text, circle
import sys,numpy as np
from PIL import Image,ImageDraw
from skimage import data
W,H,out=int(sys.argv[1]),int(sys.argv[2]),sys.argv[3]
im=Image.new('RGB',(W,H),(60,60,60))
ts=[Image.fromarray(a).convert('RGB') for a in(data.astronaut(),data.coffee(),data.chelsea(),data.rocket())] if hasattr(data,'rocket') else []
x=y=0;k=0
while y<H:
    x=0
    while x<W:
        t=ts[k%len(ts)];s=512/t.height;t=t.resize((round(t.width*s),512),Image.LANCZOS);im.paste(t,(x,y));x+=t.width;k+=1
    y+=512;k+=1
d=ImageDraw.Draw(im);r=H*0.2
d.ellipse((W/2-r,H/2-r,W/2+r,H/2+r),outline=(255,255,255),width=max(4,H//150))
yy,xx=np.mgrid[0:600,0:600];z=((np.cos((xx**2+yy**2)*np.pi/2400)+1)*127).astype('uint8');im.paste(Image.fromarray(z).convert('RGB'),(W-700,H-700))
im.save(out,quality=97,subsampling=0)

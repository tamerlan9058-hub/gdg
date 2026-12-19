"""Make paired renders at the same vertical field of view, centered on the optical axis."""
from pathlib import Path
import sys
from PIL import Image, ImageDraw, ImageFont, ImageStat

ROOT = Path(__file__).resolve().parent / "shots"
run = sys.argv[1] if len(sys.argv)>1 else 'final'
font = ImageFont.truetype("C:/Windows/Fonts/segoeuib.ttf", 20)
small = ImageFont.truetype("C:/Windows/Fonts/segoeui.ttf", 16)
labels = {'spawn':'Spawn', 'away':'Canyon', 'sun':'Sun', 'cliff':'Sandstone', 'spire':'Spire', 'peaks':'Spire field'}

def fit(image, w, h):
    x = (image.width - image.height*w/h)/2
    return image.resize((w,h), Image.Resampling.LANCZOS, (max(0,x),0,min(image.width,image.width-x),image.height))

for key,label in labels.items():
    rp = ROOT/f'r_{run}_{key}.jpg'
    if not rp.exists(): continue
    u, r = (Image.open(p).convert('RGB') for p in (ROOT/f'u_fixed_{key}.png',rp))
    w,h = r.size
    u=fit(u,w,h)
    chart=Image.new("RGB",(w*2+8,h+50),(23,26,31))
    d=ImageDraw.Draw(chart)
    for i,(img,name) in enumerate([(u,'Unity'),(r,'Roblox')]):
        x = i*(w+8)
        chart.paste(img,(x,50))
        d.text((x+16,10),name,font=font,fill=(255,249,235))
        d.text((x+w-16,25),label+'    /    70°',anchor="rm",font=small,fill=(196,201,204))
    chart.save(ROOT/f'compare_{run}_{key}.png')
    for y in (0.15,0.60,0.83):
        region = tuple(int(a) for a in (w*.1,h*y,w*.90,h*(y+.10)))
        print(key,y, *[tuple(round(v) for v in ImageStat.Stat(img.crop(region)).mean) for img in (u,r)])


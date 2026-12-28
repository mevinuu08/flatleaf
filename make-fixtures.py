"""Draws test photos of pages with known corners: python3 make-fixtures.py"""
import random, json, math
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageChops
F='/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'; FB='/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
OUT='app/src/test/resources/'
def page(kind):
    im=Image.new('RGB',(1240,1754),(250,249,245)); d=ImageDraw.Draw(im)
    d.text((110,110),{'letter':'Garden Club Minutes','table':'Repair Invoice','receipt':'CORNER SHOP'}[kind],font=ImageFont.truetype(FB,62),fill=(20,20,30))
    f=ImageFont.truetype(F,30); random.seed(kind)
    W='the meeting opened at noon with twelve members present and the notes from last month were read and agreed before we moved on to seed orders water costs and the spring open day'.split()
    y=250
    while y<1050:
        d.text((110,y),' '.join(random.choice(W) for _ in range(10))[:58],font=f,fill=(35,35,40)); y+=52
    if kind=='table':
        for r in range(8): d.line((110,1120+r*60,1130,1120+r*60),fill=(60,60,60),width=3)
        for c in range(5): d.line((110+c*255,1120,110+c*255,1540),fill=(60,60,60),width=3)
    else:
        d.rectangle((110,1120,520,1500),fill=(40,110,160)); d.ellipse((620,1150,900,1430),fill=(200,60,50))
        d.line([(700,1600),(760,1540),(800,1620),(860,1550),(960,1600)],fill=(20,40,140),width=6)
    return im
def solve(a,b):
    M=[]
    for (x,y),(u,v) in zip(a,b): M+= [[x,y,1,0,0,0,-u*x,-u*y,u],[0,0,0,x,y,1,-v*x,-v*y,v]]
    for c in range(8):
        p=max(range(c,8),key=lambda r:abs(M[r][c])); M[c],M[p]=M[p],M[c]
        M[c]=[k/M[c][c] for k in M[c]]
        for r in range(8):
            if r!=c: M[r]=[i-M[r][c]*j for i,j in zip(M[r],M[c])]
    return [r[8] for r in M]
def table(kind,W,H):
    random.seed(kind+'bg')
    if kind=='wood':
        im=Image.new('RGB',(W,H),(140,95,60)); d=ImageDraw.Draw(im)
        for _ in range(260):
            y=random.randrange(H); s=random.randint(-22,22); d.line((0,y,W,y+random.randint(-30,30)),fill=(140+s,95+s,60+s),width=random.randint(1,9))
        for y in range(0,H,410): d.line((0,y,W,y),fill=(70,45,30),width=6)
        return im
    if kind=='pale':  return Image.new('RGB',(W,H),(214,208,196))
    if kind=='tiles':
        im=Image.new('RGB',(W,H),(120,130,135)); d=ImageDraw.Draw(im)
        for k in range(-W,W*2,330): d.line((k,0,k+500,H),fill=(80,88,92),width=10); d.line((0,k,W,k-300),fill=(80,88,92),width=10)
        return im
    return Image.new('RGB',(W,H),(45,48,55))
truth={}
def shot(name,kind,bg,q,shadow,noise=9):
    W,H=1500,2000; p=page(kind); c=[(x*W,y*H) for x,y in q]
    h=solve(c,[(0,0),(1240,0),(1240,1754),(0,1754)])
    w=p.transform((W,H),Image.PERSPECTIVE,h,Image.BICUBIC)
    m=Image.new('L',p.size,255).transform((W,H),Image.PERSPECTIVE,h,Image.BICUBIC)
    im=table(bg,W,H)
    drop=Image.new('L',(W,H),0); drop.paste(110,(10,14),m); im=Image.composite(Image.new('RGB',(W,H),(20,18,16)),im,drop.filter(ImageFilter.GaussianBlur(14)))
    im.paste(w,(0,0),m)
    g=Image.new('L',(W,H)); g.putdata([int(255*(1-shadow*(0.5+0.5*math.tanh((x*0.8+y*0.5-1150)/170)))) for y in range(H) for x in range(W)])
    im=ImageChops.multiply(im,Image.merge('RGB',(g,g,g.point(lambda v:int(v*0.95)))))
    n=Image.effect_noise((W,H),noise*2); im=ImageChops.add(im,Image.merge('RGB',(n,n,n)),1,-128)
    im.filter(ImageFilter.GaussianBlur(0.8)).save(OUT+name+'.jpg',quality=85); truth[name]=q
shot('wood','letter','wood',[(.16,.12),(.85,.10),(.93,.88),(.07,.90)],.45)
shot('pale','table','pale',[(.12,.15),(.88,.12),(.90,.90),(.10,.86)],.25)
shot('tiles','letter','tiles',[(.22,.14),(.90,.20),(.80,.88),(.10,.80)],.35)
shot('dark','receipt','dark',[(.20,.08),(.80,.09),(.95,.93),(.05,.92)],.5)
shot('cutoff','table','wood',[(.10,.12),(.86,.10),(.95,1.10),(.02,1.10)],.3)
json.dump(truth,open(OUT+'truth.json','w'))
im=table('wood',1500,2000); n=Image.effect_noise((1500,2000),18); ImageChops.add(im,Image.merge('RGB',(n,n,n)),1,-128).save(OUT+'nopage.jpg',quality=85)

# Sinh asset kệ sách (PNG Gray+Alpha 8-bit, alpha chỉ 0/255, mức xám trong 12 mức cho phép)
import numpy as np, random
from PIL import Image, ImageDraw

PAL=[0x22,0x33,0x44,0x66,0x77,0x88,0xA0,0xAA,0xC8,0xE4,0xEE,0xF4]
BAYER=np.array([[0,8,2,10],[12,4,14,6],[3,11,1,9],[15,7,13,5]])
P=dict(
  W=405,H=507,
  FX0=29,FX1=364,FY0=12,FY1=501,   # mặt trước (gáy + bìa)
  DX=10,DY=6,                       # chiều sâu (xiên)
  SPINE_W=24,                       # gradient gáy (px)
  SPINE_LV=[0x22,0x33,0x44,0x66,0x77,0x88,0xA0,0xAA],
  FRAME=0x33, FRAME_T=3, FRAME_R=3,
  TOP=0xEE, TOP_LINE=0xF4, PAGE=0xC8, PAGE_STRIPE=0xA0, PAGE_EDGE=0x66,
  SH_TOP=0xAA, SH_GRAIN=0xA0, SH_BACK=0xC8, LIP=0x77, LIP_HI=0xE4, LIP_LO=0x44, SHADOW=0x77,
  COL_X=[40,492,944],              # TODO: thay bằng toạ độ cột thật từ Lua
)
def dens(x,y,d):  # Bayer: True nếu pixel bật
    return (BAYER[y%4][x%4]+0.5)/16.0 < d

class C:
    def __init__(s,w,h): s.w,s.h=w,h; s.g=np.zeros((h,w),np.uint8); s.a=np.zeros((h,w),np.uint8)
    def put(s,m,v): s.g[m]=v; s.a[m]=255
    def clear(s,m): s.a[m]=0; s.g[m]=0
    def save(s,p): Image.fromarray(np.dstack([s.g,s.a]),'LA').save(p,optimize=True)
def poly(w,h,pts):
    m=Image.new('L',(w,h),0); ImageDraw.Draw(m).polygon(pts,fill=255); return np.array(m)>0
def rect(w,h,x0,y0,x1,y1):
    m=np.zeros((h,w),bool); m[y0:y1+1,x0:x1+1]=True; return m
def outline_right(m): return m & ~np.roll(m,-1,axis=1)
def outline_bottom(m): return m & ~np.roll(m,-1,axis=0)
def outline_top(m): return m & ~np.roll(m,1,axis=0)
def outline_left(m): return m & ~np.roll(m,1,axis=1)
def round_left(m,x0,y0,y1,r):
    h,w=m.shape
    for cy,sgn in((y0,1),(y1,-1)):
        for dy in range(r):
            for dx in range(r):
                px,py=x0+dx, (y0+dy if sgn==1 else y1-dy)
                if (r-dx-0.5)**2+(r-dy-0.5)**2 > r*r: m[py,px]=False
    return m

def spine_gradient(c,m,x0):
    lv=P['SPINE_LV']; n=P['SPINE_W']
    ys,xs=np.nonzero(m)
    for y,x in zip(ys,xs):
        t=(x-x0)/(n-1)*(len(lv)-1); i=int(np.floor(t)); f=t-i
        i2=min(i+1,len(lv)-1)
        v=lv[i2] if dens(x,y,f) else lv[i]
        c.g[y,x]=v; c.a[y,x]=255

def inner_shadow(c,x0,x1,y0,y1,axis,length,dmax,val):
    for y in range(y0,y1+1):
        for x in range(x0,x1+1):
            k=(x-x0) if axis=='x' else (y-y0)
            d=dmax*(1-k/length)
            if d>0 and dens(x,y,d): c.g[y,x]=val; c.a[y,x]=255

def book(path,folder=False):
    W,H=P['W'],P['H']; c=C(W,H)
    fx0,fx1,fy1=P['FX0'],P['FX1'],P['FY1']; DX,DY=P['DX'],P['DY']
    fy0=24 if folder else P['FY0']
    # mặt phải (mép giấy)
    page=poly(W,H,[(fx1,fy0),(fx1+DX,fy0-DY),(fx1+DX,fy1-DY),(fx1,fy1)])
    c.put(page,P['PAGE'])
    st=page.copy(); rows=np.arange(H)[:,None]
    st&=((rows%4)<2); c.put(st,P['PAGE_STRIPE'])
    c.put(outline_right(page)|outline_bottom(page),P['PAGE_EDGE'])
    # mặt trên
    tx0=130 if folder else P['FX0']
    top=poly(W,H,[(tx0,fy0),(tx0+DX,fy0-DY),(fx1+DX,fy0-DY),(fx1,fy0)])
    c.put(top,P['TOP']); c.put(outline_top(top),P['TOP_LINE'])
    if not folder: c.put(outline_left(top),P['PAGE'])
    # tab thư mục
    if folder:
        tab=poly(W,H,[(fx0:=P['FX0'],12),(118,12),(130,24),(fx0,24)])
        c.put(tab,0x77); c.put(outline_top(tab),P['TOP_LINE']); c.put(outline_right(tab),P['FRAME'])
        c.put(outline_bottom(tab)&False,0)
    # mặt trước
    F=rect(W,H,P['FX0'],fy0,fx1,fy1)
    F=round_left(F,P['FX0'],fy0,fy1,6) if not folder else round_left(F,P['FX0'],fy0,fy1,6)
    c.put(F,P['FRAME'])
    wx0=55 if not folder else 38
    wy0=fy0+P['FRAME_T']; wx1=fx1-P['FRAME_R']; wy1=fy1-P['FRAME_T']
    if not folder:
        # gáy gradient mịn (palette-only + Bayer)
        sp=F & rect(W,H,P['FX0'],fy0,P['FX0']+P['SPINE_W']-1,fy1)
        spine_gradient(c,sp,P['FX0'])
        hx=P['FX0']+P['SPINE_W']      # rãnh bản lề
        c.put(F&rect(W,H,hx,fy0,hx,fy1),0x33)
        c.put(F&rect(W,H,hx+1,fy0,hx+1,fy1),0xEE)
        wx0=hx+2
    else:
        # lề trái thư mục: dải ngắn tối→sáng
        P2=dict(SPINE_W=8,SPINE_LV=[0x33,0x44,0x66,0x88])
        old=(P['SPINE_W'],P['SPINE_LV']); P['SPINE_W'],P['SPINE_LV']=P2['SPINE_W'],P2['SPINE_LV']
        spine_gradient(c,F&rect(W,H,P['FX0'],fy0+13,P['FX0']+7,fy1),P['FX0'])
        P['SPINE_W'],P['SPINE_LV']=old
    win=rect(W,H,wx0,wy0,wx1,wy1)
    c.clear(win)
    # bevel
    c.put(F&rect(W,H,P['FX0']+6,fy0,fx1,fy0),P['TOP_LINE'])
    c.put(F&rect(W,H,fx1,fy0+3,fx1,fy1),0x22)
    c.put(F&rect(W,H,P['FX0']+6,fy1,fx1,fy1),0x22)
    # bóng trong (đổ từ khung vào bìa) — dither chỉ ở bóng
    inner_shadow(c,wx0,wx0+9,wy0,wy1,'x',10,0.55,0x44)
    inner_shadow(c,wx0+10,wx1,wy0,wy0+5,'y',6,0.45,0x44)
    c.save(path); return c

def ribbon(path):
    w,h=32,66; c=C(w,h)
    sh=poly(w,h,[(3,3),(28,3),(28,64),(16,53),(3,64)])
    for y in range(h):
        for x in range(w):
            if sh[y,x] and dens(x,y,0.35): c.g[y,x]=0x44; c.a[y,x]=255
    body=poly(w,h,[(0,0),(25,0),(25,61),(13,50),(0,61)])
    c.put(body,0x44)
    c.put(body&rect(w,h,0,0,1,h),0x77)
    c.put(outline_right(body)|outline_bottom(body),0x22)
    c.put(body&rect(w,h,0,0,w,1),0x22)
    c.save(path)

def shelf_row(path,W=1404,Hh=62):
    c=C(W,Hh); rnd=random.Random(7)
    c.put(rect(W,Hh,0,0,W-1,29),P['SH_TOP'])
    c.put(rect(W,Hh,0,0,W-1,1),P['SH_BACK'])
    for gy in (9,20):                       # vân gỗ: đoạn ngắt quãng
        x=0
        while x<W:
            ln=rnd.randint(70,260); gap=rnd.randint(30,150)
            c.put(rect(W,Hh,x,gy,min(x+ln,W-1),gy),P['SH_GRAIN']); x+=ln+gap
    c.put(rect(W,Hh,0,30,W-1,30),P['LIP_HI'])
    for y0,y1,v in((31,34,0x88),(35,44,P['LIP']),(45,46,0x66)):
        c.put(rect(W,Hh,0,y0,W-1,y1),v)
    c.put(rect(W,Hh,0,47,W-1,47),P['LIP_LO'])
    for y in range(48,62):                  # bóng dưới kệ (dither)
        d=0.62*(1-(y-48)/14)**1.4
        for x in range(W):
            if dens(x,y,d): c.g[y,x]=P['SHADOW']; c.a[y,x]=255
    for cx in P['COL_X']:                   # bóng tiếp xúc trên mặt kệ, trước chân sách
        x0=cx+P['FX0']+2; x1=cx+P['FX1']+P['DX']
        c.put(rect(W,Hh,x0,12,x1,13),0x44); c.put(rect(W,Hh,x0,14,x1,15),0x66)
        for y in range(16,21):
            for x in range(x0,x1+1):
                if dens(x,y,0.55*(1-(y-16)/5)): c.g[y,x]=0x77; c.a[y,x]=255
        for y in range(12,23):              # bóng đổ sang phải
            for x in range(x1+1,x1+16):
                d=0.45*(1-(x-x1)/16)*(1-(y-12)/11)
                if d>0 and dens(x,y,d): c.g[y,x]=0x77; c.a[y,x]=255
    c.save(path)

if __name__=='__main__':
    o='/mnt/user-data/outputs/v3/'
    book(o+'book_overlay.png'); book(o+'folder_overlay.png',folder=True)
    ribbon(o+'book_ribbon.png'); shelf_row(o+'shelf_row.png')

import numpy as np
from PIL import Image
PAL={0x22,0x33,0x44,0x66,0x77,0x88,0xA0,0xAA,0xC8,0xE4,0xEE,0xF4}
o='/mnt/user-data/outputs/v3/'
exp={'book_overlay.png':(405,507),'folder_overlay.png':(405,507),'shelf_row.png':(1404,62),'book_ribbon.png':(32,66)}
ok=True
for f,sz in exp.items():
    im=Image.open(o+f); a=np.array(im)
    bad_alpha=set(np.unique(a[...,1]))-{0,255}
    bad_lv=set(np.unique(a[...,0][a[...,1]==255]))-PAL
    good= im.mode=='LA' and im.size==sz and not bad_alpha and not bad_lv
    ok&=good
    print(f,im.mode,im.size,'alpha_bad=',sorted(bad_alpha),'levels_bad=',[hex(x) for x in sorted(bad_lv)],'OK' if good else 'FAIL')
print('ALL_OK' if ok else 'FAIL')

# preview
src=Image.open('/mnt/user-data/uploads/device-tab8c-shelf-07.jpg').convert('RGB')
W,H=1404,1872
bg=Image.new('RGB',(W,H),(0xF2,)*3)
arr=np.array(bg).astype(float)
xx=np.linspace(-1,1,W)[None,:]; arr*= (1-0.05*xx**2)[...,None]
bg=Image.fromarray(arr.astype(np.uint8))
def LA(f): return Image.open(o+f).convert('LA')
def paste(base,la,xy):
    g,a=la.split(); base.paste(Image.merge('RGB',(g,g,g)),xy,a)
book,folder,rib,shelf=LA('book_overlay.png'),LA('folder_overlay.png'),LA('book_ribbon.png'),LA('shelf_row.png')
COLX=[40,492,944]; CT=[40,600,1160]
SRC_X=[79,531,983]; SRC_Y=[47,607,1167]
for r in range(3): paste(bg,shelf,(0,CT[r]+489))
for r in range(3):
    for c in range(3):
        cx,cy=COLX[c],CT[r]
        crop=src.crop((SRC_X[c],SRC_Y[r],SRC_X[c]+340,SRC_Y[r]+510)).resize((326,490),Image.LANCZOS)
        if r==0 and c==0:
            fill=Image.new('RGB',(326,477),(0xF4,)*3); bg.paste(fill,(cx+39,cy+24)); paste(bg,folder,(cx,cy))
        else:
            bg.paste(crop,(cx+39,cy+12)); paste(bg,book,(cx,cy))
            if (r,c) in ((1,1),(2,0)): paste(bg,rib,(cx+330,cy+15))
bg.save('/mnt/user-data/outputs/v3/preview-3d-03.jpg',quality=92)
bg.crop((0,430,1404,720)).resize((2106,435),Image.LANCZOS).save('/mnt/user-data/outputs/v3/preview-3d-03-zoom.jpg',quality=92)

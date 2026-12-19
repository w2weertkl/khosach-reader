#!/usr/bin/env python3
"""Bang sprite 3D v2 — nhan tung lop + so px that (Be Vietnam Pro).

Doc tham so + ham tu render_3d.py (cung thu muc). 1x = pixel that Tab8C;
moi vung phong to deu ghi ×N.
"""
import importlib.util
import os

from PIL import Image, ImageDraw, ImageFont

PREV = os.environ.get("PREV", "/tmp/opencode/kesach-preview")
OUT = os.environ.get("OUT", PREV)
FONT = os.environ.get("FONT", "/fonts/BeVietnamPro-Regular.ttf")

_spec = importlib.util.spec_from_file_location(
    "r3d", os.path.join(PREV, "render_3d.py"))
r = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(r)
P = r.P
K22, K33, K44, K66, K77 = r.K22, r.K33, r.K44, r.K66, r.K77
K88, KAA, KC8, KE4, KEE, KF4 = r.K88, r.KAA, r.KC8, r.KE4, r.KEE, r.KF4
fill = r.fill

W, H = 1800, 1380
img = Image.new("RGBA", (W, H), (KF4,) * 3 + (255,))
d = ImageDraw.Draw(img)

f_title = ImageFont.truetype(FONT, 30)
f_sub = ImageFont.truetype(FONT, 17)
f_lab = ImageFont.truetype(FONT, 18)
f_small = ImageFont.truetype(FONT, 15)
f_big = ImageFont.truetype(FONT, 26)


def text(x, y, lines, font=f_lab, fill_=(K33,) * 3, lead=22):
    if isinstance(lines, str):
        lines = [lines]
    for i, ln in enumerate(lines):
        d.text((x, y + i * lead), ln, font=font, fill=fill_)


def dashed_rect(box, color=(K88,) * 3, dash=4):
    x0, y0, x1, y1 = box
    for x in range(x0, x1, dash * 2):
        d.line([(x, y0), (min(x + dash, x1), y0)], fill=color)
        d.line([(x, y1), (min(x + dash, x1), y1)], fill=color)
    for y in range(y0, y1, dash * 2):
        d.line([(x0, y), (x0, min(y + dash, y1))], fill=color)
        d.line([(x1, y), (x1, min(y + dash, y1))], fill=color)


def arrow_v(x, y0, y1, label):
    d.line([(x, y0), (x, y1)], fill=(K66,) * 3)
    d.line([(x - 3, y0 + 3), (x, y0), (x + 3, y0 + 3)], fill=(K66,) * 3)
    d.line([(x - 3, y1 - 3), (x, y1), (x + 3, y1 - 3)], fill=(K66,) * 3)
    d.text((x + 6, (y0 + y1) // 2 - 9), label, font=f_small, fill=(K44,) * 3)


text(48, 18, "Sprite 3D v2 — kệ sách KOReader (Tab8C)", f_title, (K22,) * 3)
text(48, 60, ("Thang xám 8bpp · nguồn sáng cố định trên–trái · góc nhìn trên–phải · "
              "DX=10 px, DY=6 px · 1× = pixel thật trên máy; ×N = phóng to"),
     f_sub, (K44,) * 3)

# --------------------------------------------------------------------------
# A. sách ghép đủ lớp (1x)
# --------------------------------------------------------------------------
cov = Image.new("RGB", (326, 490), (KAA,) * 3)
cd = ImageDraw.Draw(cov)
cd.rectangle([0, 0, 325, 489], outline=(K88,) * 3, width=1)
cd.text((22, 22), "BÌA THẬT", font=ImageFont.truetype(FONT, 32),
        fill=(K44,) * 3)
cd.text((22, 62), "326 × 490 px", font=ImageFont.truetype(FONT, 20),
        fill=(K44,) * 3)
cd.text((22, 90), "(không sửa pixel)", font=ImageFont.truetype(FONT, 18),
        fill=(K77,) * 3)
cd.line([(20, 128), (306, 128)], fill=(K88,) * 3)
sp = r.book_sprite(cov)[0]
cs0 = P["cast"]
r.soft_shadow(img, (48 + cs0["dx"], 116 + cs0["dy"],
                    48 + 346 + cs0["dx"], 116 + 490 + cs0["dy"]),
              cs0["level"], cs0["alpha"], radius=cs0["radius"],
              edge=cs0["edge"], edge_alpha=cs0["edge_alpha"], dither=True)
img.alpha_composite(sp, (48, 110))
text(48, 624, "1. SÁCH — ghép đủ lớp, 1× (346 × 490)", f_lab, (K22,) * 3)

# --------------------------------------------------------------------------
# B. chú giải lớp — số px thật
# --------------------------------------------------------------------------
lx, ly = 470, 116
text(lx, ly, "Các lớp (1×):", f_lab, (K22,) * 3)
text(lx, ly + 30, "1) bìa thật 326×490 — blit nguyên", f_small)
text(lx, ly + 56, "2) bóng đổ +10 / +6, lõi α28%,", f_small)
text(lx, ly + 76, "   chỉ MÉP ngoài 2 px dither Bayer ÷2", f_small)
text(lx, ly + 104, "3) gáy 10 px, cạnh cứng:", f_small)
yy = ly + 130
for bw, lvl in P["spine"]:
    fill(img, lx + 6, yy + 2, 22, 9, lvl)
    text(lx + 36, yy, "%d px  0x%02X" % (bw, lvl), f_small, (K44,) * 3)
    yy += 17
text(lx, yy + 8, "4) mép giấy 10 px: 0xC8, sọc 2 px", f_small)
text(lx, yy + 28, "   0xA0 cách 2 px, mép ngoài 1 px 0x66", f_small)
text(lx, yy + 56, "5) bóng tiếp xúc 4 px 0x33, hẹp sát đáy", f_small)
text(lx, yy + 84, "6) mặt trên 6 px 0xEE + mép 1 px 0xF4", f_small)
fill(img, lx + 6, yy + 112, 80, 6, KEE)
fill(img, lx + 6, yy + 118, 80, 1, KF4)
text(lx, yy + 132, "7) bevel 1 px (thay viền đen): 0xF4 α70%", f_small)
text(lx, yy + 152, "   trên–trái, 0x22 α80% dưới–phải, bo 2 px", f_small)
text(lx, yy + 180, "8) gloss TẮT (cờ enabled=False, α8%)", f_small)

# --------------------------------------------------------------------------
# C. bóng đổ rời (1x)
# --------------------------------------------------------------------------
bx, by, bw, bh = 890, 116, 346, 490
cs = P["cast"]
r.soft_shadow(img, (bx + cs["dx"], by + cs["dy"],
                    bx + bw + cs["dx"], by + bh + cs["dy"]),
              cs["level"], cs["alpha"], radius=cs["radius"],
              edge=cs["edge"], edge_alpha=cs["edge_alpha"], dither=True)
dashed_rect((bx, by, bx + bw, by + bh))
d.line([(bx + bw + 2, by + bh // 2), (bx + bw + cs["dx"] + 2, by + bh // 2)],
       fill=(K44,) * 3)
d.text((bx + bw + 2, by + bh // 2 - 20), "+10", font=f_small, fill=(K44,) * 3)
text(890, 618, "2. BÓNG ĐỔ — 1× (nét đứt = vị trí sách)", f_lab, (K22,) * 3)
text(890, 646, "lệch phải +10, xuống +6 · lõi đặc α28%", f_small)
text(890, 666, "mép ngoài 2 px dither (Bayer 4×4 ÷2)", f_small)

# --------------------------------------------------------------------------
# D. bìa hồ sơ ".." (1x)
# --------------------------------------------------------------------------
fl, fg = r.folder_sprite()
img.alpha_composite(fl, (1310, 110))
text(1310, 596, "9. BÌA HỒ SƠ “..” — 1×", f_lab, (K22,) * 3)
text(1310, 622, "thân 316 × 442 + tab 14 px, vát 45° phải", f_small)
text(1310, 642, "cùng phép chiếu xiên · bevel + bóng", f_small)

# --------------------------------------------------------------------------
# E. gáy ×4
# --------------------------------------------------------------------------
gx, gy = 48, 760
gp = Image.new("RGBA", (10, 80), (0, 0, 0, 0))
sxx = 0
for bwi, lvl in P["spine"]:
    r.fill(gp, sxx, 0, bwi, 80, lvl)
    sxx += bwi
gp = gp.resize((40, 320), Image.NEAREST)
img.alpha_composite(gp, (gx, gy))
text(48, 724, "3. GÁY — 10 × 80 px, ×4", f_lab, (K22,) * 3)
text(102, gy + 4, "3 px 0x44", f_small)
text(102, gy + 48, "3 px 0x77", f_small)
text(102, gy + 92, "2 px 0xAA", f_small)
text(102, gy + 136, "1 px 0x33 (rãnh)", f_small)
text(102, gy + 180, "1 px 0xEE (bắt sáng)", f_small)
text(102, gy + 226, "→ dải phẳng, KHÔNG gradient", f_small, (K44,) * 3)

# --------------------------------------------------------------------------
# F. mép giấy ×4
# --------------------------------------------------------------------------
pe = P["page_edge"]
pg = Image.new("RGBA", (10, 80), (pe["fill"],) * 3 + (255,))
pd = ImageDraw.Draw(pg)
for yy2 in range(1, 80, pe["period"]):
    pd.rectangle([0, yy2, 9, yy2 + pe["on"] - 1],
                 fill=(pe["stripe"],) * 3 + (255,))
pd.line([(9, 0), (9, 79)], fill=(pe["outer"],) * 3 + (255,))
pg = pg.resize((40, 320), Image.NEAREST)
img.alpha_composite(pg, (470, gy))
text(470, 724, "4. MÉP GIẤY — 10 × 80 px, ×4", f_lab, (K22,) * 3)
text(524, gy + 4, "nền 0xC8", f_small)
text(524, gy + 48, "sọc 2 px 0xA0", f_small)
text(524, gy + 92, "cách 2 px", f_small)
text(524, gy + 136, "mép ngoài 1 px 0x66", f_small)
text(524, gy + 182, "→ khác hẳn gáy", f_small, (K44,) * 3)
text(524, gy + 204, "   (sáng + sọc vs tối + dải)", f_small, (K44,) * 3)

# --------------------------------------------------------------------------
# G. bóng tiếp xúc (1x + 4x)
# --------------------------------------------------------------------------
cxx, cyy = 890, 724
fill(img, cxx, cyy, 346, 70, KE4)
fill(img, cxx, cyy, 346, 26, KEE)
cg = P["contact"]
kw = int(346 * cg["width_frac"])
kx = cxx + (346 - kw) // 2
r.soft_shadow(img, (kx, cyy + 26, kx + kw, cyy + 26 + cg["h"] - 1),
              cg["level"], cg["alpha"], radius=0, edge=1,
              edge_alpha=0.35, dither=True)
text(890, 688, "5. BÓNG TIẾP XÚC — 4 px, 0x33", f_lab, (K22,) * 3)
z = img.crop((cxx + 125, cyy + 12, cxx + 195, cyy + 38))
z = z.resize((z.width * 4, z.height * 4), Image.NEAREST)
img.alpha_composite(z, (890, 812))
text(890, 930, "↑ ×4: 4 px, rộng 94% bìa, không dither", f_small, (K44,) * 3)
text(890, 950, "mép dưới 1 px dither", f_small, (K44,) * 3)

# --------------------------------------------------------------------------
# H. mặt trên ×4 + bevel ×4
# --------------------------------------------------------------------------
tx, ty = 1310, 816
text(1310, 780, "6. MẶT TRÊN — cao 6 px, ×4", f_lab, (K22,) * 3)
top = Image.new("RGBA", (100, 6), (KEE,) * 3 + (255,))
ImageDraw.Draw(top).line([(0, 5), (99, 5)], fill=(KF4,) * 3 + (255,))
ImageDraw.Draw(top).line([(0, 0), (99, 0)], fill=(KC8,) * 3 + (255,))
top = top.resize((400, 24), Image.NEAREST)
img.alpha_composite(top, (tx, ty))
text(1310, ty + 30, "0xEE · mép trước 0xF4 · mép sau 0xC8", f_small)

text(1310, 892, "7. BEVEL — 1 px, ×4", f_lab, (K22,) * 3)
bv = P["bevel"]
cv = Image.new("RGBA", (60, 60), (KAA,) * 3 + (255,))
bd = ImageDraw.Draw(cv)
bd.line([(2, 0), (57, 0)], fill=(bv["light"],) * 3 + (int(255 * bv["light_alpha"]),))
bd.line([(0, 2), (0, 57)], fill=(bv["light"],) * 3 + (int(255 * bv["light_alpha"]),))
bd.line([(2, 59), (57, 59)], fill=(bv["dark"],) * 3 + (int(255 * bv["dark_alpha"]),))
bd.line([(59, 2), (59, 57)], fill=(bv["dark"],) * 3 + (int(255 * bv["dark_alpha"]),))
cv = cv.resize((300, 300), Image.NEAREST)
img.alpha_composite(cv, (1310, 918))
text(1620, 924, "trên–trái 0xF4 α70%", f_small)
text(1620, 946, "dưới–phải 0x22 α80%", f_small)
text(1620, 968, "bo góc 2 px", f_small)
text(1620, 1002, "→ thay viền đen dày", f_small, (K44,) * 3)
text(1620, 1044, "8. GLOSS: TẮT", f_small)
text(1620, 1064, "(α8% khi bật cờ)", f_small)

# --------------------------------------------------------------------------
# ghi chu bat bien + bookmark (tuy chon)
# --------------------------------------------------------------------------
text(48, 1124, "Bất biến:", f_lab, (K22,) * 3)
text(48, 1152, "• Sprite vẽ MỘT LẦN, có alpha, cache theo (w,h) — không vẽ động.", f_small)
text(48, 1172, "• Ảnh bìa gốc KHÔNG bị sửa; chỉ chồng lớp quanh/trên nó.", f_small)
text(48, 1192, "• Mặt phẳng KHÔNG dither; chỉ mép bóng dither 2 px (Bayer 4×4 ÷2).", f_small)
bm = P["bookmark"]
bx2, by2 = 760, 1150
bmk = Image.new("RGBA", (bm["w"], bm["h"]), (0, 0, 0, 0))
ImageDraw.Draw(bmk).polygon(
    [(0, 0), (bm["w"], 0), (bm["w"], bm["h"] - 6),
     (bm["w"] // 2, bm["h"] - 11), (0, bm["h"] - 6)],
    fill=(bm["level"],) * 3 + (255,))
bmk = bmk.resize((bm["w"] * 3, bm["h"] * 3), Image.NEAREST)
img.alpha_composite(bmk, (bx2, by2))
text(bx2 + 52, by2 + 4, "Ruy-băng 12 × 28 px (×3)", f_small, (K22,) * 3)
text(bx2 + 52, by2 + 26, "góc trên phải · mặc định TẮT", f_small)
text(bx2 + 52, by2 + 46, "(cờ P['bookmark']['enabled'])", f_small)

# --------------------------------------------------------------------------
# I. kệ (1x)
# --------------------------------------------------------------------------
sy2 = 1290
text(48, 1254, ("10. KỆ — mặt trên 30 px 0xE4 (vân 0xD8) · lip 18 px 0x88 "
                "(line 0xF4 / 0x44) · bóng dưới 14 px"), f_small, (K22,) * 3)
lab = Image.new("RGBA", (W - 96, 78), (0, 0, 0, 0))
r.draw_shelf(lab, 0, W - 96)
img.alpha_composite(lab, (48, sy2))
arrow_v(1762, sy2, sy2 + 30, "30")
arrow_v(1762, sy2 + 30, sy2 + 48, "18")
arrow_v(1762, sy2 + 48, sy2 + 62, "14")

img.convert("RGB").save(os.path.join(OUT, "preview-3d-sprites-v2.jpg"),
                        quality=92, optimize=True)
print("WROTE preview-3d-sprites-v2.jpg", img.size)

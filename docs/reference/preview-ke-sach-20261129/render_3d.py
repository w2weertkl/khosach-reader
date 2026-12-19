#!/usr/bin/env python3
"""Sprite 3D ke sach KOReader — v2 (30/11).

Sua so voi v1 (preview-3d-01):
  * phep chieu xien that: mat TRUOC + mat TREN (hinh binh hanh) + mat PHAI
    (hinh binh hanh) — sach co do day, khong con "tem dan".
  * gay = dai phang CANH CUNG (3/3/2/1/1 px), khong gradient.
  * mep giay = mat phai 10 px 0xC8 + soc 2 px 0xA0, khac han gay.
  * vien den day -> bevel 1 px (sang tren-trai / toi duoi-phai).
  * mat phang KHONG dither; chi mep bong dung Bayer 4x4 phong 2x.
  * ke: mat tren 30 px 0xE4 + van 0xD8 + lip 18 px 0x88 + bong duoi 14 px.
  * o ".." = bia ho so co tab 14 px (khong con khung sach chong len).

Chay trong container debian:stable-slim + python3-pil (host khong co PIL).
"""
import importlib.util
import os

from PIL import Image, ImageChops, ImageDraw

PREV = os.environ.get("PREV", "/tmp/opencode/kesach-preview")
OUT = os.environ.get("OUT", PREV)
SHOT = os.path.join(PREV, "tab8c-shelf-07.png")
if not os.path.exists(SHOT):
    SHOT = os.path.join(PREV, "device-tab8c-shelf-07.jpg")

# nap tham so (cung thu muc)
_spec = importlib.util.spec_from_file_location(
    "p3d", os.path.join(os.path.dirname(os.path.abspath(__file__)),
                        "render_3d_params.py"))
p3d = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(p3d)
P = p3d.P
K22, K33, K44, K66, K77 = p3d.K22, p3d.K33, p3d.K44, p3d.K66, p3d.K77
K88, KAA, KC8, KE4, KEE, KF4 = p3d.K88, p3d.KAA, p3d.KC8, p3d.KE4, p3d.KEE, p3d.KF4


# --------------------------------------------------------------------------
# tien ich pixel
# --------------------------------------------------------------------------
def fill(img, x, y, w, h, level, alpha=1.0):
    """Hinh chu nhat dac (alpha that, KHONG dither)."""
    x, y, w, h = int(x), int(y), int(w), int(h)
    if w <= 0 or h <= 0:
        return
    lay = Image.new("RGBA", (w, h), (level, level, level, 255))
    if alpha < 0.999:
        lay.putalpha(int(255 * alpha))
    img.alpha_composite(lay, (x, y))


def _bayer_mask(w, h, coverage):
    """Bayer 4x4 phong 2x (o 2x2 px). Chi dung cho MEP BONG."""
    bs = P["dither"]["px"]
    mat = P["dither"]["matrix"]
    m = Image.new("L", (w, h), 0)
    px = m.load()
    thr = coverage * 16.0
    for y in range(h):
        row = mat[(y // bs) & 3]
        for x in range(w):
            if row[(x // bs) & 3] + 0.5 < thr:
                px[x, y] = 255
    return m


def _mask_rect(size, box, radius=0):
    m = Image.new("L", size, 0)
    d = ImageDraw.Draw(m)
    if radius:
        d.rounded_rectangle(box, radius=radius, fill=255)
    else:
        d.rectangle(box, fill=255)
    return m


def paint_mask(img, mask, level, alpha):
    lay = Image.new("RGBA", img.size, (level, level, level, 255))
    lay.putalpha(mask.point(lambda v: int(v * alpha)))
    img.alpha_composite(lay)


def soft_shadow(img, box, level, alpha, radius=0, edge=0, edge_alpha=0.0,
                dither=False):
    """Bong: loi dac alpha, vanh ngoai `edge` px co the dither 2x."""
    size = img.size
    core = _mask_rect(size, box, radius)
    if edge:
        outer = _mask_rect(size, (box[0] - edge, box[1] - edge,
                                  box[2] + edge, box[3] + edge),
                           radius + edge)
        ring = ImageChops.subtract(outer, core)
        if dither:
            dm = _bayer_mask(size[0], size[1], P["dither"]["edge_coverage"])
            ring = ImageChops.multiply(ring, dm)
        paint_mask(img, ring, level, edge_alpha)
    paint_mask(img, core, level, alpha)


def fit(im, max_w, max_h):
    r = min(max_w / im.width, max_h / im.height)
    return im.resize((max(1, int(round(im.width * r))),
                      max(1, int(round(im.height * r)))), Image.LANCZOS)


# --------------------------------------------------------------------------
# sprite sach
# --------------------------------------------------------------------------
def book_sprite(cover, bookmark=False):
    """RGBA sprite: mat tren + mep giay + bia + gay + bevel (+ ribbon)."""
    DX, DY = P["DX"], P["DY"]
    sp = sum(w for (w, _l) in P["spine"])
    fw, fh = sp + cover.width, cover.height
    w, h = fw + DX + 4, fh + DY + 4
    x0, y0 = 2, DY + 2
    x1, y1 = x0 + fw, y0 + fh
    lay = _book_sprite_no_bevel(cover)

    # 5) bevel 1 px thay vien den (alpha that)
    bv = P["bevel"]
    lay2 = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    dd = ImageDraw.Draw(lay2)
    for pts, col, al in (
            ([(x0 + bv["radius"], y0), (x1 - bv["radius"], y0)], bv["light"], bv["light_alpha"]),
            ([(x0, y0 + bv["radius"]), (x0, y1 - bv["radius"])], bv["light"], bv["light_alpha"]),
            ([(x0 + bv["radius"], y1), (x1 - bv["radius"], y1)], bv["dark"], bv["dark_alpha"]),
            ([(x1, y0 + bv["radius"]), (x1, y1 - bv["radius"])], bv["dark"], bv["dark_alpha"])):
        dd.line(pts, fill=(col,) * 3 + (int(255 * al),))
    lay.alpha_composite(lay2)

    # 6) gloss (mac dinh TAT)
    if P["gloss"]["enabled"]:
        gl = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        gd = ImageDraw.Draw(gl)
        for i in range(min(fw, fh) // 3):
            gd.line([(x0 + i, y0), (x0, y0 + i)],
                    fill=(KF4,) * 3 + (int(255 * P["gloss"]["alpha"]),))
        lay.alpha_composite(gl)

    # 7) ruy-bang bookmark (tuy chon)
    if bookmark and P["bookmark"]["enabled"]:
        bm = P["bookmark"]
        bx = x1 - bm["inset_right"]
        by = y0
        ph = bm["h"] - 6
        ImageDraw.Draw(lay).polygon(
            [(bx, by), (bx + bm["w"], by), (bx + bm["w"], by + ph),
             (bx + bm["w"] // 2, by + ph - 5), (bx, by + ph)],
            fill=(bm["level"],) * 3 + (255,))

    return lay, dict(x0=x0, y0=y0, x1=x1, y1=y1, fw=fw, fh=fh, w=w, h=h)


def _book_sprite_no_bevel(cover):
    """Phan sprite truoc bevel: gay (ngoai) + bia + mat tren + mep giay.

    Gay nam NGOAI mep trai bia (khong che mat chu tren bia), tong be rong
    mat truoc = 10 (gay) + cover.width. Mat phang truoc van la 1 hinh chu nhat.
    """
    DX, DY = P["DX"], P["DY"]
    sp = sum(w for (w, _l) in P["spine"])
    fw, fh = sp + cover.width, cover.height
    w, h = fw + DX + 4, fh + DY + 4
    x0, y0 = 2, DY + 2
    x1, y1 = x0 + fw, y0 + fh
    lay = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    tf = P["top_face"]
    ImageDraw.Draw(lay).polygon(
        [(x0, y0), (x0 + DX, y0 - DY), (x1 + DX, y0 - DY), (x1, y0)],
        fill=(tf["fill"],) * 3 + (255,))
    # mep sau cua mat tren (giap tuong) — 1 px de doc duoc chieu sau
    ImageDraw.Draw(lay).line([(x0 + DX, y0 - DY), (x1 + DX, y0 - DY)],
                             fill=(tf["back_line"],) * 3 + (255,))
    pe = P["page_edge"]
    quad = [(x1, y0), (x1 + DX, y0 - DY), (x1 + DX, y1 - DY), (x1, y1)]
    ImageDraw.Draw(lay).polygon(quad, fill=(pe["fill"],) * 3 + (255,))
    pm = Image.new("L", (w, h), 0)
    ImageDraw.Draw(pm).polygon(quad, fill=255)
    stripes = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    sd = ImageDraw.Draw(stripes)
    for yy in range(y0 - DY + 1, y1, pe["period"]):
        sd.rectangle([0, yy, w, yy + pe["on"] - 1],
                     fill=(pe["stripe"],) * 3 + (255,))
    stripes.putalpha(ImageChops.multiply(stripes.getchannel("A"), pm))
    lay.alpha_composite(stripes)
    ImageDraw.Draw(lay).line([(x1 + DX, y0 - DY), (x1 + DX, y1 - DY)],
                             fill=(pe["outer"],) * 3 + (255,),
                             width=pe["outer_w"])
    # bia that, khong bi che
    lay.paste(cover.convert("RGBA"), (x0 + sp, y0))
    # gay: dai phang canh cung ben trai bia
    sx = x0
    for bw, lvl in P["spine"]:
        fill(lay, sx, y0, bw, fh, lvl)
        sx += bw
    return lay


# --------------------------------------------------------------------------
# sprite thu muc ".." — bia ho so co tab
# --------------------------------------------------------------------------
def folder_sprite():
    DX, DY = P["DX"], P["DY"]
    cf = P["folder"]
    FW, FH = cf["w"], cf["h"]
    th, tw, ch = cf["tab_h"], cf["tab_w"], cf["chamfer"]
    w, h = FW + DX + 4, FH + th + DY + 4
    ox, oy = 2, DY + 2            # goc trai-tren cua TAB
    by = oy + th                  # mat tren than ho so

    front = [(ox, oy), (ox + tw - ch, oy), (ox + tw, by),
             (ox + FW, by), (ox + FW, oy + th + FH),
             (ox, oy + th + FH)]
    lay = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(lay)

    # mat tren: quet duong bao tren cua mat truoc theo (+DX,-DY)
    top_path = [(ox, oy), (ox + tw - ch, oy), (ox + tw, by),
                (ox + FW, by)]
    back = [(x + DX, y - DY) for (x, y) in top_path][::-1]
    d.polygon(top_path + back, fill=(cf["top"],) * 3 + (255,))
    d.line(top_path, fill=(KF4,) * 3 + (255,))   # mep truoc bat sang
    d.line(back, fill=(KC8,) * 3 + (255,))        # mep sau (giap tuong)

    # mat phai
    quad = [(ox + FW, by), (ox + FW + DX, by - DY),
            (ox + FW + DX, by + FH - DY), (ox + FW, by + FH)]
    d.polygon(quad, fill=(cf["right"],) * 3 + (255,))
    d.line([(ox + FW + DX, by - DY), (ox + FW + DX, by + FH - DY)],
           fill=(cf["outer"],) * 3 + (255,))

    # mat truoc
    d.polygon(front, fill=(cf["front"],) * 3 + (255,))

    # bevel (alpha that)
    bv = cf["bevel"]
    bl = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    bd = ImageDraw.Draw(bl)
    light = (bv["light"],) * 3 + (int(255 * bv["light_alpha"]),)
    dark = (bv["dark"],) * 3 + (int(255 * bv["dark_alpha"]),)
    bd.line([(ox, oy), (ox + tw - ch, oy)], fill=light)      # tab tren
    bd.line([(ox + tw - ch, oy), (ox + tw, by)], fill=light)  # vat 45
    bd.line([(ox, oy), (ox, by + FH)], fill=light)            # trai
    bd.line([(ox + tw, by), (ox + FW, by)], fill=light)       # than tren
    bd.line([(ox + FW, by), (ox + FW, by + FH)], fill=dark)   # phai
    bd.line([(ox, by + FH), (ox + FW, by + FH)], fill=dark)   # duoi
    lay.alpha_composite(bl)
    return lay, dict(x0=ox, y0=oy, w=w, h=h, fw=FW, fh=FH,
                     front_h=FH + th, axis=oy - DY)


# --------------------------------------------------------------------------
# ke
# --------------------------------------------------------------------------
def draw_shelf(img, sy, width):
    sd = P["shelf"]
    dep, lip, ch = sd["top_depth"], sd["lip"], sd["chamfer"]
    # mat tren
    fill(img, 0, sy, width, dep, sd["top"])
    fill(img, 0, sy, width, 1, KC8, 0.65)          # mep sau (giap tuong)
    for gy in sd["grain_rows"]:
        fill(img, 0, sy + gy, width, 1, sd["grain"], sd["grain_alpha"])
    # vat 45 do ngan o hai dau mat tren
    d = ImageDraw.Draw(img)
    cap = (sd["cap"],) * 3 + (255,)
    d.polygon([(0, sy), (ch, sy), (0, sy + ch)], fill=cap)
    d.polygon([(width, sy), (width - ch, sy), (width, sy + ch)], fill=cap)

    # lip truoc
    ly = sy + dep
    d.polygon([(0, ly + ch), (ch, ly), (width - ch, ly),
               (width, ly + ch), (width, ly + lip), (0, ly + lip)],
              fill=(sd["lip_fill"],) * 3 + (255,))
    d.line([(0, ly + ch), (ch, ly)], fill=(sd["lip_top_line"],) * 3 + (255,))
    d.line([(ch, ly), (width - ch, ly)],
           fill=(sd["lip_top_line"],) * 3 + (255,))
    d.line([(width - ch, ly), (width, ly + ch)],
           fill=(sd["lip_top_line"],) * 3 + (255,))
    d.line([(0, ly + lip - 1), (width, ly + lip - 1)],
           fill=(sd["lip_bot_line"],) * 3 + (255,))
    # cap vat 0x99
    d.line([(0, ly + ch), (ch, ly)], fill=(sd["cap"],) * 3 + (255,))
    d.line([(width - ch, ly), (width, ly + ch)],
           fill=(sd["cap"],) * 3 + (255,))

    # bong duoi ke: 14 px, mem; 2 px cuoi dither
    uy = ly + lip
    ua = sd["under_alpha"]
    for i in range(sd["under"]):
        a = ua * (1 - i / float(sd["under"])) ** 1.6
        if i >= sd["under"] - 2:
            m = _bayer_mask(width, 1, 0.5)
            lay = Image.new("RGBA", (width, 1), (sd["under_level"],) * 3 + (255,))
            lay.putalpha(m.point(lambda v: int(v * a)))
            img.alpha_composite(lay, (0, uy + i))
        else:
            fill(img, 0, uy + i, width, 1, sd["under_level"], a)


# --------------------------------------------------------------------------
# cat 9 bia tu anh may
# --------------------------------------------------------------------------
def crop_covers():
    im = Image.open(SHOT).convert("RGB")
    (CW, CH), (PX, PY) = P["cell"], P["pitch"]
    M = P["margin"]
    out = {}
    for r in range(3):
        for c in range(3):
            if (r, c) == (0, 0):        # o ".." -> bia ho so
                continue
            xl, xr = (25, 379) if (r, c) == (2, 0) else (31, 373)
            yt = {0: 0, 1: 5, 2: 10}[r]
            x0, y0 = M + c * PX, M + r * PY
            frame = im.crop((x0 + xl, y0 + yt, x0 + xr, y0 + CH))
            art = frame.crop((6, 6, frame.width - 6, frame.height - 6))
            art = fit(art, *P["cover_slot"])
            sw = int(round(art.width * P["cover_shrink"]))
            sh = int(round(art.height * P["cover_shrink"]))
            out[(r, c)] = art.resize((sw, sh), Image.LANCZOS)
            print("COVER", (r, c), art.size, "->", out[(r, c)].size)
    return out


# --------------------------------------------------------------------------
# ghep preview
# --------------------------------------------------------------------------
def compose(width=1404, height=1872):
    (CW, CH), (PX, PY) = P["cell"], P["pitch"]
    M = P["margin"]
    covers = crop_covers()
    img = Image.new("RGBA", (width, height), (P["bg"],) * 3 + (255,))
    cover_h = int(round(P["cover_slot"][1] * P["cover_shrink"]))
    base_off = P["headroom_top"] + cover_h  # = 502 voi o 405x507
    shelf_top_off = base_off - int(P["shelf"]["top_depth"] * P["base_frac"])
    info = []

    for r in range(3):
        ct = M + r * PY
        base_y = ct + base_off
        sy = ct + shelf_top_off
        draw_shelf(img, sy, width)

        items = []
        for c in range(3):
            cx = M + c * PX + CW // 2
            if (r, c) == (0, 0):
                lay, g = folder_sprite()
                # canh giua theo be rong than + do day mat phai
                x0 = cx - (g["fw"] + P["DX"]) // 2
                # day than ho so = base_y
                y0 = base_y - g["fh"] - P["folder"]["tab_h"]
                items.append(dict(lay=lay, x=x0 - 2, y=y0 - P["DY"] - 2,
                                  fx0=x0, fy0=y0, fw=g["fw"],
                                  fh=g["fh"] + P["folder"]["tab_h"],
                                  folder=True))
            else:
                cov = covers[(r, c)]
                lay, g = book_sprite(cov)
                sp = sum(w for (w, _l) in P["spine"])
                x0 = cx - (cov.width + sp + P["DX"]) // 2
                y0 = base_y - cov.height
                items.append(dict(lay=lay, x=x0 - 2, y=y0 - P["DY"] - 2,
                                  fx0=x0, fy0=y0, fw=g["fw"], fh=g["fh"],
                                  folder=False))
        # bong do (truoc sach)
        for it in items:
            cs = P["cast"]
            soft_shadow(img, (it["fx0"] + cs["dx"], it["fy0"] + cs["dy"],
                              it["fx0"] + it["fw"] + cs["dx"],
                              it["fy0"] + it["fh"] + cs["dy"]),
                        cs["level"], cs["alpha"], radius=cs["radius"],
                        edge=cs["edge"], edge_alpha=cs["edge_alpha"],
                        dither=True)
        # bong tiep xuc tren mat ke
        for it in items:
            cg = P["contact"]
            kw = int(it["fw"] * cg["width_frac"])
            kx = it["fx0"] + (it["fw"] - kw) // 2
            soft_shadow(img, (kx, base_y - 1, kx + kw, base_y + cg["h"] - 1),
                        cg["level"], cg["alpha"], radius=0,
                        edge=cg["bottom_dither"],
                        edge_alpha=cg["edge_alpha"], dither=True)
        # sach
        for it in items:
            img.alpha_composite(it["lay"], (it["x"], it["y"]))
        info.append(dict(r=r, sy=sy, base=base_y))
    return img, info


def main():
    img, info = compose()
    img.convert("RGB").save(os.path.join(OUT, "preview-3d-02.jpg"),
                            quality=90, optimize=True)

    # zoom 2x: day sach hang 2 + mat ke + lip
    z = img.crop((500, 1020, 920, 1160))
    z = z.resize((z.width * 2, z.height * 2), Image.LANCZOS)
    z.convert("RGB").save(os.path.join(OUT, "preview-3d-02-zoom.jpg"),
                          quality=92, optimize=True)

    # so mockup: cung chieu cao 1872
    mock = Image.open(os.path.join(PREV, "mockup.webp")).convert("RGB")
    mh = img.height
    mw = int(round(mock.width * mh / mock.height))
    mock = mock.resize((mw, mh), Image.LANCZOS)
    gap = 16
    vs = Image.new("RGB", (img.width + gap + mw, mh),
                   (P["bg"],) * 3)
    vs.paste(img.convert("RGB"), (0, 0))
    vs.paste(mock, (img.width + gap, 0))
    vs.save(os.path.join(OUT, "preview-3d-02-vs-mockup.jpg"),
            quality=90, optimize=True)
    print("WROTE preview-3d-02.jpg", img.size,
          "| zoom", z.size, "| vs", vs.size)
    print("INFO", info)


if __name__ == "__main__":
    main()

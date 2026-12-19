#!/usr/bin/env python3
"""Sinh 7 ảnh kỳ quan line-art cho mô-đun Lịch (QSL16).

- Nguồn SVG:  deploy/tools/svg-lich/wonder-<n>.svg   (giữ để sửa tay)
- Ảnh bundle: deploy/panels/lich/assets/img/wonder-<n>.png  (450x190, gray8)
- Chạy trong docker có cairosvg:
    docker run --rm -v "$PWD:/w" python:3.11-alpine sh -c \
      'pip install cairosvg pillow -q && python /w/deploy/tools/gen-lich-wonders.py'
"""
import os
import io
import hashlib
import cairosvg
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
DEPLOY = os.path.dirname(HERE)
SVG_DIR = os.path.join(HERE, "svg-lich")
PNG_DIR = os.path.join(DEPLOY, "panels", "lich", "assets", "img")
W, H = 450, 190
INK = "#222222"
MID = "#777777"
FAINT = "#aaaaaa"

# --- từng kỳ quan: trả về danh sách phần tử SVG ------------------------------
def giza():
    p = [f'<rect width="{W}" height="{H}" fill="#ffffff"/>']
    p.append(f'<line x1="14" y1="168" x2="{W-14}" y2="168" stroke="{INK}" stroke-width="3"/>')
    # 3 kim tự tháp
    p.append(f'<polygon points="70,168 175,42 280,168" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<polygon points="240,168 320,84 400,168" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<polygon points="352,168 402,116 448,168" fill="none" stroke="{INK}" stroke-width="3"/>')
    # vạch đá trên mặt phải
    for i, y in enumerate((120, 140, 158)):
        p.append(f'<line x1="{175+i*10}" y1="{y}" x2="{175+i*35}" y2="{168}" stroke="{FAINT}" stroke-width="2"/>')
    # mặt trời
    p.append(f'<circle cx="394" cy="44" r="16" fill="none" stroke="{INK}" stroke-width="3"/>')
    return p

def babylon():
    p = [f'<rect width="{W}" height="{H}" fill="#ffffff"/>']
    p.append(f'<line x1="14" y1="168" x2="{W-14}" y2="168" stroke="{INK}" stroke-width="3"/>')
    # ziggurat 3 tầng
    p.append(f'<rect x="120" y="132" width="210" height="36" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<rect x="150" y="96" width="150" height="36" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<rect x="185" y="62" width="80" height="34" fill="none" stroke="{INK}" stroke-width="3"/>')
    # cổng vòm
    p.append(f'<path d="M215 168 v-20 a10 10 0 0 1 20 0 v20" fill="none" stroke="{INK}" stroke-width="3"/>')
    # cây treo: dây + tán lá 2 bên
    for x0, y0 in ((120, 120), (92, 142), (330, 120), (358, 142)):
        p.append(f'<line x1="{x0}" y1="{y0}" x2="{x0-10}" y2="{y0+28}" stroke="{MID}" stroke-width="2"/>')
        p.append(f'<path d="M{x0-10} {y0+28} q-12 6 -18 -2 q10 -10 18 2" fill="none" stroke="{INK}" stroke-width="2"/>')
    # bậc thang dẫn lên
    for i in range(4):
        p.append(f'<line x1="{215+ i*2}" y1="{132-i*2}" x2="{235-i*2}" y2="{132-i*2}" stroke="{FAINT}" stroke-width="2"/>')
    return p

def zeus():
    p = [f'<rect width="{W}" height="{H}" fill="#ffffff"/>']
    p.append(f'<line x1="14" y1="168" x2="{W-14}" y2="168" stroke="{INK}" stroke-width="3"/>')
    # đền phía sau: 4 cột + mái
    p.append(f'<polygon points="70,34 225,34 148,10" fill="none" stroke="{MID}" stroke-width="2"/>')
    for x in (80, 130, 180, 230):
        p.append(f'<line x1="{x}" y1="34" x2="{x}" y2="160" stroke="{MID}" stroke-width="2"/>')
    # ngai
    p.append(f'<rect x="150" y="120" width="180" height="44" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<rect x="330" y="86" width="16" height="78" fill="none" stroke="{INK}" stroke-width="3"/>')
    # tượng ngồi: đầu + thân + tay + vương trượng
    p.append(f'<circle cx="245" cy="60" r="16" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<path d="M245 76 v44" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<path d="M245 92 l-30 20" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<path d="M245 92 l30 16" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<line x1="286" y1="40" x2="286" y2="112" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<circle cx="286" cy="36" r="6" fill="none" stroke="{INK}" stroke-width="2"/>')
    return p

def artemis():
    p = [f'<rect width="{W}" height="{H}" fill="#ffffff"/>']
    p.append(f'<line x1="14" y1="168" x2="{W-14}" y2="168" stroke="{INK}" stroke-width="3"/>')
    # bậc
    p.append(f'<rect x="60" y="150" width="330" height="18" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<line x1="52" y1="160" x2="398" y2="160" stroke="{FAINT}" stroke-width="2"/>')
    # cột
    for i in range(8):
        x = 78 + i * 40
        p.append(f'<line x1="{x}" y1="64" x2="{x}" y2="150" stroke="{INK}" stroke-width="3"/>')
        p.append(f'<line x1="{x-4}" y1="70" x2="{x+4}" y2="70" stroke="{INK}" stroke-width="2"/>')
    # dầm + mái
    p.append(f'<rect x="64" y="52" width="322" height="14" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<polygon points="52,52 398,52 225,14" fill="none" stroke="{INK}" stroke-width="3"/>')
    # trang trí tam giác
    p.append(f'<circle cx="225" cy="40" r="8" fill="none" stroke="{MID}" stroke-width="2"/>')
    return p

def mausoleum():
    p = [f'<rect width="{W}" height="{H}" fill="#ffffff"/>']
    p.append(f'<line x1="14" y1="168" x2="{W-14}" y2="168" stroke="{INK}" stroke-width="3"/>')
    # bậc nền
    p.append(f'<rect x="70" y="150" width="310" height="18" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<rect x="92" y="136" width="266" height="14" fill="none" stroke="{INK}" stroke-width="2"/>')
    # thân lăng: cột
    for i in range(7):
        x = 106 + i * 38
        p.append(f'<line x1="{x}" y1="80" x2="{x}" y2="136" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<rect x="96" y="68" width="258" height="12" fill="none" stroke="{INK}" stroke-width="3"/>')
    # mái kim tự tháp
    p.append(f'<polygon points="96,68 354,68 225,34" fill="none" stroke="{INK}" stroke-width="3"/>')
    # cỗ xe tứ mã (4 đầu ngựa + xe)
    p.append(f'<rect x="198" y="22" width="54" height="12" fill="none" stroke="{INK}" stroke-width="2"/>')
    for i in range(4):
        x = 204 + i * 14
        p.append(f'<path d="M{x} 22 l-2 -10 q2 -6 5 -3 l1 13" fill="none" stroke="{INK}" stroke-width="2"/>')
    return p

def rhodes():
    p = [f'<rect width="{W}" height="{H}" fill="#ffffff"/>']
    p.append(f'<line x1="14" y1="168" x2="{W-14}" y2="168" stroke="{INK}" stroke-width="3"/>')
    # bệ
    p.append(f'<rect x="160" y="150" width="130" height="18" fill="none" stroke="{INK}" stroke-width="3"/>')
    # 2 chân dang rộng
    p.append(f'<path d="M225 96 l-34 54" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<path d="M225 96 l34 54" stroke="{INK}" stroke-width="3"/>')
    # thân + đầu
    p.append(f'<line x1="225" y1="50" x2="225" y2="96" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<circle cx="225" cy="38" r="13" fill="none" stroke="{INK}" stroke-width="3"/>')
    # tay giơ đuốc
    p.append(f'<path d="M225 58 l34 -22" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<line x1="259" y1="36" x2="259" y2="20" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<path d="M253 20 q6 -12 12 0 q-6 -4 -12 0" fill="none" stroke="{INK}" stroke-width="2"/>')
    # tay kia cầm khiên
    p.append(f'<path d="M225 62 l-30 20" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<circle cx="190" cy="90" r="12" fill="none" stroke="{MID}" stroke-width="2"/>')
    # tia hào quang quanh đầu
    for dx, dy in ((-22, -18), (0, -26), (22, -18), (-26, 2), (26, 2)):
        p.append(f'<line x1="{225+dx}" y1="{38+dy}" x2="{225+dx*6//5}" y2="{38+dy*6//5}" stroke="{FAINT}" stroke-width="2"/>')
    # sóng biển
    p.append(f'<path d="M40 176 q14 -8 28 0 t28 0 t28 0" fill="none" stroke="{MID}" stroke-width="2"/>')
    p.append(f'<path d="M330 176 q14 -8 28 0 t28 0 t28 0" fill="none" stroke="{MID}" stroke-width="2"/>')
    return p

def alexandria():
    p = [f'<rect width="{W}" height="{H}" fill="#ffffff"/>']
    p.append(f'<line x1="14" y1="168" x2="{W-14}" y2="168" stroke="{INK}" stroke-width="3"/>')
    # 3 tầng hẹp dần
    p.append(f'<rect x="150" y="120" width="150" height="48" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<rect x="172" y="84" width="106" height="36" fill="none" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<rect x="194" y="52" width="62" height="32" fill="none" stroke="{INK}" stroke-width="3"/>')
    # cửa sổ
    for x in (165, 195, 225, 255, 285):
        p.append(f'<rect x="{x}" y="132" width="10" height="16" fill="none" stroke="{MID}" stroke-width="2"/>')
    # đỉnh + lửa
    p.append(f'<line x1="225" y1="52" x2="225" y2="34" stroke="{INK}" stroke-width="3"/>')
    p.append(f'<path d="M225 34 q-8 -12 0 -20 q8 8 0 20" fill="none" stroke="{INK}" stroke-width="2"/>')
    # tia sáng
    for dx, dy in ((-30, -10), (-20, -26), (20, -26), (30, -10)):
        p.append(f'<line x1="{225+dx}" y1="{30+dy}" x2="{225+dx*3//2}" y2="{30+dy*3//2}" stroke="{FAINT}" stroke-width="2"/>')
    # sóng + thuyền
    p.append(f'<path d="M40 176 q14 -8 28 0 t28 0 t28 0" fill="none" stroke="{MID}" stroke-width="2"/>')
    p.append(f'<path d="M330 176 q14 -8 28 0 t28 0 t28 0" fill="none" stroke="{MID}" stroke-width="2"/>')
    p.append(f'<path d="M60 160 l22 0 l-4 8 l-14 0 z" fill="none" stroke="{INK}" stroke-width="2"/>')
    p.append(f'<line x1="71" y1="160" x2="71" y2="146" stroke="{INK}" stroke-width="2"/>')
    p.append(f'<polygon points="71,146 84,158 71,158" fill="none" stroke="{INK}" stroke-width="2"/>')
    return p

WONDERS = [
    ("Giza", giza),
    ("Babylon", babylon),
    ("Zeus", zeus),
    ("Artemis", artemis),
    ("Mausoleum", mausoleum),
    ("Rhodes", rhodes),
    ("Alexandria", alexandria),
]

def build_svg(parts):
    body = "\n".join(parts)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" '
            f'viewBox="0 0 {W} {H}">\n{body}\n</svg>\n')

def main():
    os.makedirs(SVG_DIR, exist_ok=True)
    os.makedirs(PNG_DIR, exist_ok=True)
    shas = []
    for i, (name, fn) in enumerate(WONDERS, start=1):
        svg = build_svg(fn())
        svg_path = os.path.join(SVG_DIR, f"wonder-{i}.svg")
        with open(svg_path, "w", encoding="utf-8") as f:
            f.write(svg)
        png = cairosvg.svg2png(bytestring=svg.encode(), output_width=W, output_height=H)
        im = Image.open(io.BytesIO(png)).convert("L")
        out = os.path.join(PNG_DIR, f"wonder-{i}.png")
        im.save(out, format="PNG", optimize=True)
        h = hashlib.sha256(open(out, "rb").read()).hexdigest()
        shas.append(f"{h}  wonder-{i}.png")
        print(f"wonder-{i}.png  {W}x{H}  {name}  {h[:16]}")
    with open(os.path.join(SVG_DIR, "SHA256.txt"), "w", encoding="utf-8") as f:
        f.write("\n".join(shas) + "\n")

if __name__ == "__main__":
    main()

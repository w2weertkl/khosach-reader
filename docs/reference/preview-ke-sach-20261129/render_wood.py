#!/usr/bin/env python3
"""Render phuong an ke GO NAU (lay mau tu mockup) bang cach override THEME
cua 2-04-bookshelf.lua — dung y co che ["bookshelf_theme"] (khong sua code)."""
import importlib.util, json, os

PREV = os.environ.get("PREV", "/tmp/opencode/kesach-preview")
os.environ.setdefault("PREV", PREV)
os.environ.setdefault("BASE", "/data/reader")

spec = importlib.util.spec_from_file_location("r", os.path.join(PREV, "render.py"))
r = importlib.util.module_from_spec(spec)
spec.loader.exec_module(r)

# Mau lay truc tiep tu mockup.webp (mat ke sang / than ke / mep duoi / bong)
WOOD = dict(
    plank_bevel="#B49B7F",     # mat tren bat sang
    plank_fill_a="#A0866A",
    plank_fill_m="#967E63",    # than ke (mockup ~ #968064)
    plank_fill_b="#8A7359",
    plank_edge="#5D5443",      # mep duoi toi (mockup ~ #5D5443)
    shadow_near="#6E6E68",     # bong sat ke (mockup ~ #676864)
    shadow_far="#F4F3EF",
    contact_shadow="#6B5B47",  # vach cham giua bia va ke
    placeholder_bg="#F3F1EC",
    badge_bg="#000000",
    badge_fg="#FFFFFF",
)

def apply_theme(th):
    names = dict(plank_bevel="PLANK_BEVEL", plank_fill_a="PLANK_FILL_A",
                 plank_fill_m="PLANK_FILL_M", plank_fill_b="PLANK_FILL_B",
                 plank_edge="PLANK_EDGE", shadow_near="SHADOW_NEAR",
                 shadow_far="SHADOW_FAR", contact_shadow="CONTACT_SHADOW",
                 placeholder_bg="PLACEHOLDER_BG", badge_bg="BADGE_BG", badge_fg="BADGE_FG")
    for k, v in th.items():
        if k in names:
            setattr(r, names[k], v)

raw = json.load(open(os.path.join(PREV, "covers.json")))
for b in raw:
    b["path"] = os.path.join(PREV, "covers", b["file"])
B = lambda i, **kw: dict(raw[i - 1], **kw)

apply_theme(WOOD)

tab = [
    B(1, percent=0.42, status="reading"),
    B(13, complete=True, status="complete"),
    B(3, percent=0.07, status="reading"),
    dict(placeholder=True, title="Ninh Hàng Nhất", author="(thiếu bìa) · placeholder"),
    B(7, status="abandoned"),
    B(22, percent=0.86, status="reading"),
    B(9),
    dict(placeholder=True, title="Luận ngữ Tân thư", author="Phạm Lưu Vũ"),
    B(4, complete=True, status="complete"),
]
a54 = [
    B(2, percent=0.31, status="reading"),
    B(16, complete=True, status="complete"),
    B(18, percent=0.55, status="reading"),
    B(5),
    B(10, percent=0.12, status="reading"),
    dict(placeholder=True, title="Mật mã Tây Tạng", author="Hà Mã · thiếu bìa"),
    B(6, status="abandoned"),
    B(12, percent=0.93, status="reading"),
    B(24, status="reading", percent=0.02),
    B(8, complete=True, status="complete"),
    B(15),
    B(9, percent=0.68, status="reading"),
]
r.compose(r.DEVICES["tab8c"], tab, os.path.join(PREV, "preview-wood-tab8c.png"), [
    "PHƯƠNG ÁN KỆ GỖ NÂU — cùng code, chỉ đổi màu qua [\"bookshelf_theme\"] (host render, không phải ảnh máy).",
    "Màu lấy từ mockup: thân kệ #967E63 · mặt trên #B49B7F · mép #5D5443 · bóng #6E6E68→#F4F3EF · contact #6B5B47.",
])
r.strip(r.DEVICES["tab8c"], tab[3:6], os.path.join(PREV, "preview-wood-strip.png"), row=1)
r.compare(os.path.join(PREV, "mockup.webp"), os.path.join(PREV, "preview-wood-tab8c.png"),
          os.path.join(PREV, "preview-wood-vs-mockup.png"),
          t_left="MOCKUP", t_right="PHƯƠNG ÁN A (chỉ đổi màu qua theme, code giữ nguyên)")
print("THEME_JSON", json.dumps(WOOD, ensure_ascii=False))

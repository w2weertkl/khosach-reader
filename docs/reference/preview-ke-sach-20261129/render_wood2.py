#!/usr/bin/env python3
"""Phuong an B: ke GO NAU + day hon + bong 8 dai (mo phong neu SUA CODE:
SHELF_MARGIN_L 16->20, ke 15->20dp, bong 4->6dp chia 8 dai). Chi la preview."""
import importlib.util, json, os

PREV = os.environ.get("PREV", "/tmp/opencode/kesach-preview")
os.environ.setdefault("PREV", PREV)
spec = importlib.util.spec_from_file_location("r", os.path.join(PREV, "render.py"))
r = importlib.util.module_from_spec(spec)
spec.loader.exec_module(r)

WOOD = dict(
    plank_bevel="#B49B7F", plank_fill_a="#A0866A", plank_fill_m="#967E63",
    plank_fill_b="#8A7359", plank_edge="#5D5443", shadow_near="#6E6E68",
    shadow_far="#F4F3EF", contact_shadow="#6B5B47", placeholder_bg="#F3F1EC",
)
names = dict(plank_bevel="PLANK_BEVEL", plank_fill_a="PLANK_FILL_A", plank_fill_m="PLANK_FILL_M",
             plank_fill_b="PLANK_FILL_B", plank_edge="PLANK_EDGE", shadow_near="SHADOW_NEAR",
             shadow_far="SHADOW_FAR", contact_shadow="CONTACT_SHADOW", placeholder_bg="PLACEHOLDER_BG")
for k, v in WOOD.items():
    setattr(r, names[k], v)

# --- thay doi gia lap (can sua code that neu chot) ---
r.SHELF_MARGIN_L = 20
r.PLANK_TOTAL_L = 20
r.SHADOW_H_L = 6
r.BEVEL_H_L = 3
r.SHADOW_BANDS = 8

raw = json.load(open(os.path.join(PREV, "covers.json")))
for b in raw:
    b["path"] = os.path.join(PREV, "covers", b["file"])
B = lambda i, **kw: dict(raw[i - 1], **kw)
tab = [
    B(1, percent=0.42, status="reading"), B(13, complete=True, status="complete"),
    B(3, percent=0.07, status="reading"),
    dict(placeholder=True, title="Ninh Hàng Nhất", author="(thiếu bìa) · placeholder"),
    B(7, status="abandoned"), B(22, percent=0.86, status="reading"), B(9),
    dict(placeholder=True, title="Luận ngữ Tân thư", author="Phạm Lưu Vũ"),
    B(4, complete=True, status="complete"),
]
r.compose(r.DEVICES["tab8c"], tab, os.path.join(PREV, "preview-wood2-tab8c.png"), [
    "PHƯƠNG ÁN B — kệ gỗ dày 20dp, bóng 6dp chia 8 dải, margin 20dp (GIẢ LẬP: muốn thật phải sửa code + gate).",
    "So với phương án A (chỉ đổi màu): kệ dày gấp ~1,4 lần, bóng mượt hơn, hàng vẫn 3 (Tab8C) / 4 (A54).",
])
r.compare(os.path.join(PREV, "mockup.webp"), os.path.join(PREV, "preview-wood2-tab8c.png"),
          os.path.join(PREV, "preview-wood2-vs-mockup.png"),
          t_left="MOCKUP", t_right="PHƯƠNG ÁN B (giả lập: kệ 20dp + bóng 8 dải)")
print("OK")

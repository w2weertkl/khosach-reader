#!/usr/bin/env python3
"""Tham so tap trung cho sprite 3D ke sach KOReader — v2 (30/11).

Moi so nam o day; render_3d.py / render_3d_sprites.py chi doc P.
Don vi: pixel @ 1x Tab8C (1404x1872). Thang xam 8bpp.
"""

# --- Bang muc xam duoc phep (mat phang KHONG dither) -----------------------
K22, K33, K44, K66, K77 = 0x22, 0x33, 0x44, 0x66, 0x77
K88, KAA, KC8, KE4, KEE, KF4 = 0x88, 0xAA, 0xC8, 0xE4, 0xEE, 0xF4

BAYER4 = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))

P = dict(
    # --- phep chieu xien (dung chung sach + ke) ---------------------------
    DX=10,                 # lui vao trong: sang phai 10 px
    DY=6,                  # lui vao trong: len tren 6 px
    light_from="top-left", # nguon sang CO DINH
    view_from="top-right", # goc nhin CO DINH

    # --- o sach ------------------------------------------------------------
    cell=(405, 507),       # o luoi Tab8C 1x
    cover_slot=(340, 510), # cho bia truoc khi thu
    cover_shrink=0.96,     # -> ~326x490 (mo phong; Lua se thu 4%)
    headroom_top=12,       # chua cho mat tren sach
    gutter_right=10,       # = DX, mep giay
    base_frac=0.40,        # day bia o 40% do sau mat ke tinh tu mep sau

    # --- gay: dai phang CANH CUNG, khong gradient --------------------------
    spine=[(3, K44), (3, K77), (2, KAA), (1, K33), (1, KEE)],  # 10 px

    # --- mat tren sach -----------------------------------------------------
    top_face=dict(fill=KEE, front_line=KF4, line_w=1, back_line=KC8),

    # --- mep giay (mat phai) ----------------------------------------------
    page_edge=dict(w=10, fill=KC8, stripe=KAA, on=2, period=4,
                   outer=K66, outer_w=1),

    # --- bevel thay vien den -------------------------------------------------
    bevel=dict(light=KF4, light_alpha=0.70,
               dark=K22, dark_alpha=0.80, radius=2),

    # --- bong tiep xuc (tren mat ke) --------------------------------------
    contact=dict(h=4, level=K33, alpha=0.90, width_frac=0.94,
                 edge_alpha=0.30, bottom_dither=2),

    # --- bong do ------------------------------------------------------------
    cast=dict(dx=10, dy=6, level=K33, alpha=0.28,
              edge=2, edge_alpha=0.14, radius=3),

    # --- gloss (mac dinh TAT) ----------------------------------------------
    gloss=dict(enabled=False, alpha=0.08),

    # --- dither: chi cho mep bong, Bayer 4x4 phong 2x ----------------------
    dither=dict(px=2, matrix=BAYER4, edge_coverage=0.5),

    # --- ke (tu sau ra truoc) ----------------------------------------------
    shelf=dict(
        top_depth=30, top=KE4,
        grain=0xD8, grain_rows=(10, 21), grain_alpha=1.0,  # 0xD8: xem bao cao
        chamfer=8, cap=0x99,
        lip=18, lip_fill=K88, lip_top_line=KF4, lip_bot_line=K44,
        under=14, under_level=K33, under_alpha=0.34,
    ),

    # --- thu muc "..": bia ho so ------------------------------------------
    folder=dict(w=316, h=442, tab_h=14, tab_w=150, chamfer=14,
                front=KE4, top=KEE, right=KAA, outer=K66,
                bevel=dict(light=KF4, light_alpha=0.70,
                           dark=K22, dark_alpha=0.80, radius=2)),

    # --- ruy-bang bookmark (tuy chon, mac dinh TAT) -----------------------
    bookmark=dict(enabled=False, w=12, h=28, level=K33, inset_right=20),

    # --- nen ---------------------------------------------------------------
    bg=KF4,

    # --- o luoi Tab8C ------------------------------------------------------
    margin=47, pitch=(452, 554),
)

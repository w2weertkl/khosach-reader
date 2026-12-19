# HANDOVER — Nét nhanh / Dự đoán nét bút (Tab8C) — bàn giao 2026-11-27

> **Trạng thái: ĐÃ PHÁT HÀNH.** FULL `KhoSach-V3.3.51-penfast-20261127.apk` (bundle
> `V1.3.67-penfast-20261127`, sha `64bac917a375…`) · LITE `KhoSachLite-V2.0.26-penfast-20261127.apk`
> (bundle `V2.0.42-lite-penfast-20261127`, sha `16001311fd71…`). Ký `CN=Kho Sach`; backup
> `sftp:/home/admin/backup/koreader/`.
>
> **Kết quả:** viết chậm/vừa mực hiện ngay; prediction cho cảm giác bám bút; delay khi viết dồn dập
> **7/20 → 4–5/20**; **dữ liệu nét không mất** (log 47 nét = 47 `enter` + 47 `pen_up`; store đủ nét).
>
> **Máy đích:** Boox Tab8C, `adb -s 9E0C3DC4`. Chi tiết đo + số liệu:
> `docs/reference/KETQUA-PEN-FAST-20261127.md`. Bằng chứng gốc:
> `docs/reference/KHAOSAT-DELAY-NET-BUT-20261126.md` · API: `docs/reference/PROBE-EPD-TAB8C.md`.
>
> **Phiên sau mở đúng file này, chọn S1–S5.** Không làm theo `HANDOVER-DELAY-NET-BUT.md`
> (thứ tự P1–P4 cũ đã bị thay thế).

## 1. Chốt — 6 điều KHÔNG được phá

1. **Gate thiết bị**: `PenRefreshGate` chỉ cho `onyx` + model `tab8c`; Lua dùng
   `PenRefresh.is_tab8c()`. **Tuyệt đối không thêm `tab8c` vào `DeviceInfo.kt`** (sẽ bật
   `hasEinkSupport` toàn cục và gửi FULL refresh chồng EAC). Không mở rộng whitelist khi chưa test máy thật.
2. **Default-ON riêng Tab8C**: thiếu setting → Tab8C bật `pen_fast_refresh` + `viettrang_pen_prediction`;
   máy khác OFF, mục **"Nét nhanh" bị ẩn** (không grey-out, không lộ tên model). Setting đã lưu
   (kể cả `false`) thắng default.
3. **Settings key giữ nguyên** (đổi tên = mất cấu hình người dùng): `pen_fast_refresh` ·
   `pen_fast_refresh_impl` (`reflect` mặc định / `sdk` / `noop`) · `viettrang_pen_prediction`.
4. **Nhãn menu** (`main.lua`): `Nét nhanh (viết mượt hơn)` · `Dự đoán nét bút`.
   Không thêm `(Tab8C)`, "Thử nghiệm" hay tên model vào UI.
5. **Hành vi**:
   - `enter` đầu nét · `ping` mỗi điểm · `exit` ở **mọi** đường thoát; **linger 1.5s** sau `pen_up`
     (page/khoá máy/đóng sách/pause/focus/destroy thoát ngay).
   - Watchdog **3s** không có event → exit; lỗi bất kỳ → **Noop vĩnh viễn trong phiên**, không ném sang Lua.
   - **Palm guard 0.22s** sau khi nhấc bút; nuốt gesture ngón khi bút hạ; nét ngón chỉ bắt đầu từ `touch`
     (không auto-start từ `pan`).
   - **Save debounce 0.22s chỉ khi không vẽ**; flush khi đổi trang/khoá máy/đóng sách/tắt chế độ viết.
   - **Prediction ≤10px, chỉ hiển thị**, không ghi store; bỏ qua khi đoạn cuối <4px hoặc góc gấp >~72°;
     hợp đồng **LIVE=RAW** giữ nguyên.
6. **File cấm đụng** (trừ khi có plan riêng được duyệt):
   `DeviceInfo.kt` · `EPDFactory.kt` · `EPDInterface.kt` · `base/ffi/framebuffer_android.lua` ·
   `base/ffi/input_android.lua` (đường nhận bút native) · config EAC của app (`dumpsys oec_service`).
   Không sửa `deploy/keystore/`, `.env`, dữ liệu sách thật.

## 2. Điểm vào mã nguồn

| File | Vai trò / chỗ quan trọng |
|---|---|
| `koreader/platform/android/luajit-launcher/app/src/main/java/org/koreader/launcher/device/pen/PenRefreshManager.kt` | `configure/enter/ping/exitFromLua`; `LINGER_MS=1500`; `WATCHDOG_MS=3000`; degrade Noop; pause/focus/destroy |
| `.../device/pen/ReflectScribblePenRefreshController.kt` | `enter`: scheme 3 + turbo 100 + region; `ping` no-op; `exit`: scheme 1 + turbo 0 (reflection) |
| `.../device/pen/PenRefreshGate.kt` | whitelist `onyx` + `tab8c`, độc lập `DeviceInfo`; `describe()` cho log |
| `.../device/pen/PenRefreshController.kt` + `NoopPenRefreshController.kt` | interface + fallback an toàn |
| `.../LuaInterface.kt` · `MainActivity.kt` · `assets/android.lua` | bridge `penRefreshConfigure/Enter/Ping/Exit`; exit ở pause/focus/destroy; code `0` = pen-up → linger |
| `proto-viettrang/viettrang.koplugin/penrefresh.lua` | default-ON Tab8C, setting precedence, map exit code, `pcall` bridge |
| `proto-viettrang/viettrang.koplugin/main.lua` | menu, hook `_pen_refresh`, `SAVE_DEBOUNCE=0.22`, flush page/suspend/close, `invalidate_caches` |
| `proto-viettrang/viettrang.koplugin/inputadapter.lua` | `PALM_GUARD=0.22`, `_palm_guard_active`, log `pen-stroke`, callback `pen_event`/`pen_end` |
| `proto-viettrang/viettrang.koplugin/viewlayer.lua` | `predicted_point` (`PRED_MAX=10`, `PRED_MIN_SEG=4`, `PRED_TURN_COS=0.3`), `_screen_cache`, `invalidate_caches` |
| `deploy/stage-apk.sh` · `deploy/verify.sh` · `deploy/verify/verify-lite.lua` · `docs/apk-registry.md` | marker/bundle · gate · registry |

> Source viettrang là `proto-viettrang/viettrang.koplugin/`. `koreader/platform/android/deploy-bundle/...`
> chỉ là bản stage — **đừng sửa tay**, `stage-apk.sh` sẽ ghi đè.

## 3. Việc còn lại — S1–S5

**Thứ tự an toàn:** S1 trước (xác nhận bản phát hành trên máy thật) → S3 song song (không đổi hành vi)
→ S5 cuối. **S2 chỉ mở** khi S1 đạt và chủ dự án chốt cần hết delay; S2 không chặn phát hành.
**S4 ✅ xong 27/11** (423 PASS, đã nằm trong gate) — không còn việc gì trong S4.

| Section | Việc | Xong khi |
|---|---|---|
| **S1 Phát hành** ✅ | Cài FULL V3.3.51 lên **Samsung A54** (wireless adb `192.168.1.35:43307`); **bỏ Lenovo** — máy thường, không e-ink, không khác Samsung | registry khớp máy thật (bản + ngày cài); marker đúng; `Patching failed`=0; không ANR; sách `/sdcard/ebooks` + `.sdr` còn nguyên (datadir do người dùng tự xoá thì cài lại từ mặc định — xem §5) — **đã đạt 27/11** (còn test đọc 10' + nhìn menu bằng mắt) |
| **S2 Nghiên cứu** 🔶 | Spike **raw drawing firmware** trong `TestActivity` (plan `docs/reference/PLAN-S2-RAWDRAW-20261127.md`) | **spike A FAIL** (không có mực) → **spike C (onyxsdk-pen) 27/11: C1/C2/C3 PASS nhưng CHỈ khi `hidden_api_policy=1`** (policy stock chặn `getEpdToViewMatrix`). **Chờ chốt**: (1) chấp nhận bật policy, (2) chấp nhận "Lua không vẽ live", (3) ngân sách 1–2 phiên tích hợp — hay **đóng đợt chấp nhận 4–5/20** |
| **S3 Đo lường** | Camera **240fps** baseline/after trên V3.3.51: fast ON/OFF × prediction ON/OFF, 20 nét/lần; làm rõ `maxgap` nếu >300ms | pen-to-ink p50/p90 + phương pháp điền `KETQUA` §2.5; kết luận maxgap |
| **S4 Test** ✅ | Unit test host trong `proto-viettrang/verify-viettrang.lua`: `predicted_point`, cache + `invalidate_caches`, palm guard, save debounce, map exit code | **xong 27/11**: `verify-viettrang.lua` → **423 PASS, 0 FAIL**; `deploy/verify.sh --full` **đã tự chạy V-PROTOTYPE** (fail = gate fail) → exit 0 |
| **S5 Dọn dẹp** | Marker/tài liệu/APK; backup SFTP; checklist release | `check-docs.sh --hash` OK; `deploy/apk/` đúng 2 bộ; SFTP khớp sha; không còn file test |

- **S4 đã xong (27/11)**: test thêm **không đổi 1 dòng code plugin** (bundle giữ nguyên → không bump
  marker, không build APK mới). Syntax list 6→8 file (`+smoothing.lua`, `+penrefresh.lua`).
- **S4 — chỗ cần sửa nếu làm sâu hơn**: `now_sec()` là hàm local trong `inputadapter.lua`/`main.lua`.
  Test hiện mock được qua `os.time` (host không có `ffi/util` → rơi về `os.time`). Nếu sau này đổi sang
  `ffi/util.gettime`, phải tách **hàm thuần** (nhận `now`, `due`, `pen_active`) hoặc inject clock —
  refactor phải **behavior-identical**, không đổi 0.22s/1.5s/3s.
- **S2 — không đưa SDK vào APK phát hành** khi chưa duyệt: spike trong `TestActivity`/debug build,
  cờ riêng; phải chứng minh app vẫn nhận/lưu đủ nét (không phó mặc mực cho firmware) trước khi bàn giao.
- **S1 — địa chỉ máy Samsung**: wireless adb `adb connect 192.168.1.35:43307` (mất khi máy reset/đóng
  adb → connect lại từ màn Wireless debugging). Lenovo TB331FC **bỏ khỏi đợt** 27/11.

### Trạng thái chạy thật (cập nhật 27/11 16:10)

- **Samsung A54 `192.168.1.35:43307` — S1 ✅ cài mới `V3.3.51` lúc 16:02** (wireless adb):
  marker `V1.3.67-penfast-20261127` ✓ · `deploy bundle installed (copied=479, skipped=0)` ✓ ·
  `Patching failed` **0** · `Error when loading` **0** · không ANR/FATAL ✓ ·
  **`PenRefresh: disabled: pen_fast_refresh is off`** = mặc định **OFF** đúng máy thường ✓ ·
  gate menu `has_bridge() && is_tab8c()` = false với model `sm-a546e` → mục "Nét nhanh" **ẩn** ✓ ·
  **test mắt 27/11: trên máy không có mục "Nét nhanh"** ✓ ·
  `settings.reader.lua` **không có key** `pen_fast_refresh` → default OFF máy thường ✓ ·
  `/sdcard/ebooks` 12 file / 16M còn nguyên ✓. **Còn tay**: đọc 10' xem có ANR/không.
  *Lưu ý trạng thái máy*: trước khi cài, máy **chưa có app** — chủ dự án thường **gỡ app + xoá
  `/sdcard/koreader`** khi không dùng → registry là ảnh chụp ngày ghi, phải kiểm lại trước khi tin
  (đã thêm thành quy tắc `apk-registry` §5.5).
- **Lenovo TB331FC**: **bỏ khỏi đợt** (chỉ đạo 27/11 — máy thường, không e-ink, không khác Samsung).
- **Tab8C `9E0C3DC4`**: marker `V1.3.67-penfast-20261127` ✓ · `firstInstall = lastInstall` (cài mới) ✓ ·
  menu đúng 2 nhãn, `(Tab8C)`×0 trong UI ✓ · settings `pen_fast_refresh` / `viettrang_pen_prediction`
  = **true** ✓ · `Patching failed` **0** ✓ · log có `linger: fast mode kept for 1500ms` +
  `reflect enter scheme=true` ✓.
- **S5 phần backup**: sha **SFTP khớp host 2/2 APK** (`64bac917a375…` / `16001311fd71…`) ✓ ·
  `deploy/apk/` đúng 2 bộ ✓.
- **S3 phần log**: 2 nét thật lúc 13:51 đã ghi vào `KETQUA` §2.5 (paint_avg 14–15ms, maxgap 74–82ms,
  palm=0) — **chưa thay được camera 240fps**.
- **S2 — plan đã viết 27/11, CHỜ DUYỆT spike A**: `docs/reference/PLAN-S2-RAWDRAW-20261127.md`.
  Bằng chứng mới: bóc `framework.jar` (`PROBE` §5) → `View.startStroke/addStrokePoint/finishStroke/penUp`
  ở nhóm **`SDK` (gọi được)**; `RawInputReader`/`RawInputCallback`/`ViewUpdateHelper` ở nhóm **`BLOCKED`
  (không gọi được)** → đường duy nhất không cần dependency là **A: bơm điểm cho firmware vẽ**.
- **S2 — spike A đã làm 27/11 → FAIL**: `PLAN-S2-RAWDRAW-20261127.md` §9. Bơm điểm vào
  `View.startStroke/...` (scheme 3 + turbo 100 + PenState 1 + region): **0 lỗi hidden API**, `setEpdTurbo`
  chạm hardware (`HWEpdcManager: ET 100`) nhưng **không có mực** (nhìn trực tiếp 22 vòng + 1 vòng 30s;
  `screencap` trùng byte; 0 layer ink trong SurfaceFlinger). Đường A **dừng** → chờ chốt **C** hay đóng đợt.
  Máy Tab8C **đã cài lại APK release** `V3.3.51` (sha `64bac917a375…` khớp `deploy/apk`) ✓.
- **S2 — spike C đã làm 27/11 → C1 PASS nhưng cần hidden API** (plan §10): thêm `onyxsdk-pen` + cờ
  `penRawDrawProbe` → điểm về SDK (`raw BEGIN … pressure`) + **MotionEvent vẫn tới app** (C2/C3 PASS,
  dữ liệu không mất), **firmware vẽ mực + "viết rất mượt"** nhưng **chỉ khi `hidden_api_policy=1`**;
  policy stock chặn `ViewUpdateHelper.getEpdToViewMatrix()` → `pointMatrix: null` → không mực.
  **Đã revert policy=0 + cài lại release** `V3.3.51` (sha `64bac917a375…` khớp `deploy/apk`) ✓.
  ⚠️ **Cây source còn treo code spike** (tắt R8/multidex/dep onyx/manifest/TestActivity) → **chưa build
  được bản release y hệt** cho tới khi chủ dự án chốt tích hợp hay revert.
- **Chưa làm**: test đọc 10' Samsung (tay) · **chốt S2** (tích hợp hay đóng đợt) · S3 phần camera · S5 checklist cuối.

## 4. Lệnh chuẩn + quy trình phát hành

```bash
cd /data/reader
bash deploy/stage-apk.sh                 # FULL
LITE=1 bash deploy/stage-apk.sh          # LITE
bash deploy/verify.sh --full             # gate, phải exit 0
bash deploy/build-apk.sh full --sign     # build + ký CN=Kho Sach
bash deploy/build-apk.sh lite --sign     # LITE
bash deploy/check-docs.sh --hash         # sha khớp registry
```

- `build-apk.sh` tự stage; gọi `stage-apk.sh` riêng chỉ khi cần verify trước.
- Build ra `koreader/koreader-android-arm64-*.apk`; đổi tên thành `deploy/apk/KhoSach-<bản>.apk`
  và tạo `sha256sum <apk> > <apk>.sha256` cạnh file.
- **Đổi file trong bundle** → bump marker **4 chỗ**: `stage-apk.sh` (FULL/LITE), `verify-lite.lua`
  (2 chỗ), `STATE.md`; sau đó stage → `verify.sh --full` → build `--sign` → `check-docs.sh --hash`.
  Sửa docs/README thì không cần bump.
- Backup: `docker cp deploy/apk/<apk>{,.sha256} sftp:/home/admin/backup/koreader/`.
- Không commit/push, không `sudo`, không xoá dữ liệu thật khi chưa được xác nhận.

## 5. Cài máy (S1) + bẫy auto-freeze / EAC

```bash
adb devices -l                                   # chọn đúng serial
# Samsung wireless (nếu dùng): adb connect <ip>:<port>
adb -s <serial> uninstall org.koreader.launcher
adb -s <serial> install deploy/apk/KhoSach-V3.3.51-penfast-20261127.apk
# (đối với máy LITE: dùng KhoSachLite-V2.0.26-penfast-20261127.apk — nay chỉ còn tham khảo)
adb -s <serial> shell pm enable org.koreader.launcher        # nếu bị auto-freeze disable
adb -s <serial> shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow  # agent/headless
adb -s <serial> logcat -c
adb -s <serial> shell am start -n org.koreader.launcher/.MainActivity
```

1. **Luôn `uninstall` trước, không `install -r`** khi có code Kotlin/plugin mới — `install -r` giữ
   `filesDir` cũ → bundle cũ vẫn chạy, triệu chứng "sửa rồi mà không có tác dụng". Máy có dữ liệu thật:
   copy `/sdcard/koreader` ra host trước (`adb pull`) để có đường lùi.
2. Mở app và **giữ foreground** tới khi log có `deploy bundle installed`; đừng khoá màn hình giữa lúc
   giải nén. Nếu package bị Onyx **auto-freeze** (`enabled=3`, báo "Activity class does not exist",
   marker kẹt bản cũ): `pm enable` rồi mở lại, giữ foreground.
3. **EAC**: `uninstall` xoá config EAC của app; reboot **không** tạo lại. `EACAppConfig:org.koreader.launcher=0`
   là đã biết (baseline `docs/reference/baseline-tab8c-20261126/`) — **không** sửa `DeviceInfo`/EPD để "khôi phục".
4. **Lenovo (tham khảo — máy ngoài đợt)**: cài qua file manager luôn fail (ZUI/Tencent TMSDK); dùng
   `adb install`. Cảnh báo "Android cũ" là do `targetSdk 30`, không phải virus.
5. Kiểm sau cài:

```bash
adb -s <serial> shell cat /sdcard/koreader/deploy-version.txt      # phải đúng marker
adb -s <serial> logcat -d | grep -aE "deploy bundle installed|Patching failed|Error when loading|PenRefresh|pen-stroke"
adb -s <serial> logcat -d | grep -c "Patching failed"              # phải 0
adb -s <serial> shell dumpsys package org.koreader.launcher | grep -E "versionName|firstInstallTime|lastUpdateTime|enabled="
```

- `Patching failed` phải **0**; không ANR; mở 1 sách kiểm vị trí đọc/highlight/settings còn nguyên
  (`/sdcard/koreader` không bị xoá bởi `uninstall`).
- **Thói quen của chủ dự án**: thường **gỡ app + xoá tay `/sdcard/koreader`** khi không dùng → cài lại
  sẽ bắt đầu từ **settings mặc định** (app tự tạo lại datadir — đó là `PenRefresh: … is off` với settings
  **không có key**). Dữ liệu thực sự cần giữ = **sách + `.sdr` ở `/sdcard/ebooks`**. Phân biệt:
  `uninstall` **giữ** `/sdcard/koreader`; người dùng **tự xoá** thì mất → đừng phán "mất dữ liệu" khi chưa
  hỏi.
- Samsung A54 (không phải e-ink): test đọc 10' + dialog quyền; mục "Nét nhanh" phải **ẩn**.
- Lenovo TB331FC: **bỏ khỏi đợt 27/11** (máy thường như Samsung) — ghi lại đây để không ai cài lại oan.

## 6. Rollback

1. **Nhanh nhất, không cần build**: tắt `Nét nhanh` + `Dự đoán nét bút` trong menu (về hành vi cũ ngay).
2. **APK cũ** trên `sftp:/home/admin/backup/koreader/`:

| Bản | File | sha256 (đầu) | Ghi chú |
|---|---|---|---|
| FULL V3.3.50 | `KhoSach-V3.3.50-penfast-20261127.apk` | `bd846b164205…` | cùng code nét bút, menu cũ |
| FULL V3.3.49 | `KhoSach-V3.3.49-s2s3-20261126.apk` | `4e5466eb0d32…` | **rollback sạch** (trước fast refresh) |
| LITE V2.0.25 | `KhoSachLite-V2.0.25-penfast-20261127.apk` | `6ff523944bfa…` | cùng code nét bút, menu cũ |
| LITE V2.0.24 | `KhoSachLite-V2.0.24-s2s3-20261126.apk` | `b748001a176c…` | rollback sạch |

```bash
docker cp sftp:/home/admin/backup/koreader/<file>.apk /tmp/opencode/
docker cp sftp:/home/admin/backup/koreader/<file>.apk.sha256 /tmp/opencode/
cd /tmp/opencode && sha256sum -c <file>.apk.sha256
adb -s <serial> uninstall org.koreader.launcher
adb -s <serial> install /tmp/opencode/<file>.apk
adb -s <serial> shell pm enable org.koreader.launcher
```

- Sau rollback kiểm lại marker cũ + `Patching failed`=0; cập nhật `docs/apk-registry.md` §2.
- `/sdcard/koreader` (settings/vị trí/sidecar) được giữ; nếu sách có nét quan trọng, copy sidecar ra
  trước khi rollback — không có gì đảm bảo bản cũ hiểu mọi field mới.

## 7. Lịch sử 1 dòng/bản

| Bản | Thay đổi | Kết quả |
|---|---|---|
| V1.3.51 | scheme SCRIBBLE + turbo 100/0 theo nét | chậm tốt; nhanh còn trễ |
| V1.3.52 | `handwritingRepaint` mỗi frame | **tệ hơn → revert** |
| V1.3.53 | lỗi cú pháp plugin | phát hiện gate mù viettrang |
| V1.3.54 | sửa cú pháp + syntax-check viettrang | plugin load ổn |
| V1.3.55/56 | debounce lưu, chỉ khi không vẽ | hết khựng giữa nét |
| V1.3.57/58 | palm/ear rejection | hết loạn khi tì tay |
| V1.3.60–63 | log chẩn đoán + sửa `ffi/util.gettime` | đo đúng ms/paint |
| V1.3.64 | cache toạ độ màn | `paint_max` 30–66ms → ≤6ms |
| V1.3.65 | linger 1.5s + prediction | delay 7/20 → 4–5/20 |
| V1.3.66 | default-ON riêng Tab8C | phát hành V3.3.50 / V2.0.25 |
| V1.3.67 | đổi tên menu, ẩn mục trên máy khác | phát hành V3.3.51 / V2.0.26 |

## 8. Tài liệu đã đồng bộ + gate cuối

- `docs/reference/KETQUA-PEN-FAST-20261127.md`: đã thêm V1.3.66/V1.3.67, link bàn giao ở đầu;
  §2.5 có khung bảng camera 240fps chờ số của S3.
- `docs/INDEX.md`: handover = **"BÀN GIAO 27/11 … S1–S5"**; KETQUA = **"V1.3.51→V1.3.67"**.
- `STATE.md`: mục "Đợt khác" = trạng thái đã phát hành + link handover; có nhật ký **BÀN GIAO** phiên.
- `docs/apk-registry.md`: bảng phát hành + máy đang cài; **S1 đã cập nhật Samsung (Lenovo bỏ đợt) 27/11**.
- Bản phát hành cuối: `V3.3.51-penfast` (`64bac917a375…`) / `V2.0.26-lite-penfast` (`16001311fd71…`),
  đã backup `sftp:/home/admin/backup/koreader/`.

```text
$ bash deploy/verify.sh --full
verify: mode=--full marker=V1.3.67-penfast-20261127
V1_SYNTAX_OK
MY_AI_VERIFY_OK
VLCPLAYER_VERIFY_OK
V1DEFAULTS_VERIFY_OK
AMBIENT_VERIFY_OK
RESULT: 311 passed, 0 failed
WRITENOTE_VERIFY_OK (357 passed, 0 failed)
PASS FULL: đúng 479 file (got=479)
VERIFY_LITE: nhánh=FULL passed=46 failed=0
FULL_VERIFY_OK
VOICEINPUT_VERIFY_OK
SYNCBOX_VERIFY_OK
V-PROTOTYPE: 423 PASS, 0 FAIL
check-docs:
  OK   tham chiếu .md (44 tên, đều tồn tại)
  OK   manifest archive (30 file khớp sha256+size)
  OK   marker FULL trong stage-apk.sh: V1.3.67-penfast-20261127
  OK   marker LITE trong stage-apk.sh: V2.0.42-lite-penfast-20261127
  OK   bundle đang stage = FULL (V1.3.67-penfast-20261127)
  OK   marker trong STATE.md khớp stage-apk.sh
  OK   registry APK (2 file có mặt + .sha256)
CHECK_DOCS_OK
VERIFY_full_EXIT=0

$ bash deploy/check-docs.sh --hash
check-docs:
  OK   tham chiếu .md (44 tên, đều tồn tại)
  OK   manifest archive (30 file khớp sha256+size)
  OK   marker FULL trong stage-apk.sh: V1.3.67-penfast-20261127
  OK   marker LITE trong stage-apk.sh: V2.0.42-lite-penfast-20261127
  OK   bundle đang stage = FULL (V1.3.67-penfast-20261127)
  OK   marker trong STATE.md khớp stage-apk.sh
  OK   registry APK (2 file có mặt + .sha256)
  OK   sha256 KhoSachLite-V2.0.26-penfast-20261127.apk
  OK   sha256 KhoSach-V3.3.51-penfast-20261127.apk
CHECK_DOCS_OK
exit=0
```

**Kết thúc đợt:** không còn file xuất nào ngoài 2 APK trong `deploy/apk/` (đã có trên SFTP).
Phiên sau mở file này và chọn **S1–S5**.

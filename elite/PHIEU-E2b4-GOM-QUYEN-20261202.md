# PHIẾU GIAO VIỆC E2b.4 — GỠ QUYỀN ALL-FILES KHỔI ELITE + 2 SMOKE CÒN NỢ

> 2026-12-02 · Trạng thái: **ĐÃ THỰC THI 02/12 — PASS 6/6 gate** (xem `elite/E2b4-KETQUA-20261202.md`) · Plan gốc: `elite/KEHOACH-ELITE-20261201.md` §5.1 · Nguyên tắc: plan **§8**
> Phiếu **tự chứa** — session nhận việc đọc nó + 4 file tham chiếu là đủ.

## 0. Đọc bắt buộc

1. `elite/KEHOACH-ELITE-20261201.md` — §5.1 E2b.4 · **§6 quyết #3 (bỏ All-files)** · §8 nguyên tắc.
2. `elite/PHIEU-E2b3b-SAF-TREE-20261202.md` + `elite/E2b3b-KETQUA-20261202.md` — pha trước: SAF tree home
   sách **đã chạy được** (fd-trick PASS, patch `deploy/patches-elite/2-05-elite-saf.lua`, marker ELITE
   `V3.0.3-elite-20261202`). Bạn gỡ nốt **cửa chặn quyền** còn lại.
3. `AGENTS.md` — Verify · snapshot · **luật debug mới**: thao tác trên thiết bị mà adb không làm được →
   thử tối đa **3 cách** rồi **hỏi ngay** (nói rõ đang ở bước nào · cần làm gì · ở đâu).
4. `elite/E2b3a-KETQUA-20261202.md` — datadir sandbox (nối tiếp kiến trúc).

## 1. Mục tiêu + Definition of Done

**Mục tiêu**: Elite **không còn xin/đợi quyền "truy cập tất cả tệp"** — cài app là chạy thẳng, tree picker
SAF hiện ra, đọc sách bình thường. **FULL/LITE giữ nguyên 100%** (họ vẫn chờ quyền như cũ).

**Done khi TẤT CẢ gate PASS (output thật, §8.5):**
- [ ] `verify --full` **exit 0 × 3 nhánh** (FULL 478/47 · LITE 463/54 · ELITE 465/54 — gear hiện tại).
- [ ] **Build 3/3** `BUILD_RESULT=PASS`, 0 dòng `^e: ` (`mv` APK sau mỗi build — bẫy đã vấp).
- [ ] **Manifest elite KHÔNG còn `MANAGE_EXTERNAL_STORAGE`**: `aapt2 dump permissions` APK elite thật
      (image `khosach-android:0.1`) — và **manifest FULL/LITE đổi 0 byte** (diff merged manifest rocks/fdroid
      trước/sau, như gate E2 đã làm).
- [ ] **🟢 Smoke deny cold-boot (NỢ E2b.3b — gate quan trọng nhất)**:
      `adb shell appops set vn.khosach.reader MANAGE_EXTERNAL_STORAGE deny` (hoặc cài mới không cấp) →
      **force-stop → mở app từ đầu** → chứng minh bằng logcat: app **boot nổi**, `extractAssets` chạy
      (không kẹt 15s), tree picker hiện (hoặc grant đã có → vào thẳng), **mở + đọc được sách**,
      `Patching failed`=0. (Trước đây: deny → app không boot vì `jni/main.c:92` chặn trước LuaJIT.)
- [ ] **🟢 Smoke FULL/LITE TTS (NỢ E2b.3b)**: cài FULL → mở sách → bấm nút **"Đọc văn bản (TTS)"** →
      TTS chạy thật (hoặc ít nhất menu TTS mở + engine load, ghi rõ mức nào đạt) → lặp với LITE.
      *Trước đây chỉ mới "mở sách PASS + plugin registered", chưa bấm tới nút → chưa PASS.*
- [ ] Stage cuối = **FULL**, `check-docs.sh` exit 0.
- [ ] File kết quả + STATE entry + snapshot SFTP (§7).

## 2. Điểm vào code ĐÃ verify (dùng đúng, đừng dò lại)

Chuỗi chặn hiện tại (đọc code thật 02/12):

| # | Điểm | Vai trò | Sửa cho ELITE |
|---|---|---|---|
| 1 | `jni/jni_helper.c:4-21` `has_permission()` → JNI `hasRequiredPermissions()` | Gọi từ native | **Không sửa C** — sửa phía Java (dòng 2) |
| 2 | `jni/main.c:92` `if (window_ready && gained_focus && has_permission(state))` | **Chặn trước khi launching LuaJIT** — deny → app không boot (nguyên nhân nợ smoke) | Bắt buộc `hasRequiredPermissions()` trả `true` cho elite → vòng lặp break bình thường |
| 3 | `MainActivity.kt:332` `hasRequiredPermissions()` → `hasMandatoryPermissions()` | Cầu nối Java | **Gate `MainApp.FLAVOR == "elite"` → return true** (pattern gate đã có sẵn ở `:160`) |
| 4 | `MainActivity.kt:925-932` `hasMandatoryPermissions()` | `Environment.isExternalStorageManager()` (API 30+) / `WRITE_EXTERNAL_STORAGE` (<30) | **Không sửa hàm gốc** (FULL/LITE dùng) — sửa ở dòng 3 |
| 5 | `MainActivity.kt:154-156` | `if (!granted) showMandatoryPermissionDialog()` | Bỏ nhánh dialog cho elite |
| 6 | `MainActivity.kt:160` `if (MainApp.FLAVOR == "elite" && hasMandatoryPermissions())` | **Tree picker bị KẸT sau khi có All-files** | Sửa: elite mở tree picker **không cần** `hasMandatoryPermissions()` (nếu đã có grant thì bỏ qua — logic `spikeFindTree` giữ nguyên) |
| 7 | `MainActivity.kt:189-191` `onResume` | Tự hiện lại dialog khi quay về | Bỏ cho elite |
| 8 | `MainActivity.kt:413` → `waitForMandatoryPermissions()` (`:944-960`, sleep loop) | **extractAssets chờ quyền** (thread Lua) | Bỏ chờ cho elite (return sớm) |
| 9 | `MainActivity.kt:763,771,1021` `requestSpecialPermission(...)` | Dialog + mở trang cài đặt | Không gọi cho elite |
| 10 | `app/src/elite/AndroidManifest.xml` | **còn `MANAGE_EXTERNAL_STORAGE`** (E2b.3b giữ lại có chủ đích) | Thêm `tools:node="remove"` cho permission này. **GIỮ** `RECORD_AUDIO` + `WRITE_SETTINGS` (dùng thật, đã có bằng chứng E2) |

**Lưu ý API < 30** (minSdk elite = 24): `hasMandatoryPermissions()` nhánh cũ = `WRITE_EXTERNAL_STORAGE`.
Nếu elite bỏ chờ quyền hoàn toàn → API 24–29 cũng không xin (đúng — datadir sandbox + SAF tree đều không
cần permission này). Ghi vào kết quả, không cần test riêng thiết bị <30 (không có máy) — nhưng **không
được làm FULL/LITE đổi hành vi**.

## 3. Các bước (§8.4: snapshot → thay đổi nhỏ → verify → test)

1. **Snapshot** `reader-elite-e2b4-<YYYYMMDD>` (lệnh AGENTS, thêm `elite` vào tar, docker cp SFTP, ghi sha).
2. Sửa theo bảng §2 — **mọi nhánh mới gate `MainApp.FLAVOR == "elite"`** (core/native đổi tối thiểu;
   FULL/LITE diff = 0 hành vi). Manifest elite `tools:node="remove"` MANAGE.
3. Gate host: `verify --full` ×3 · build 3/3 · merged manifest rocks/fdroid **diff 0 byte** ·
   `aapt2 dump permissions` elite = không còn MANAGE (vẫn còn RECORD_AUDIO/WRITE_SETTINGS/INTERNET…).
4. **Smoke deny cold-boot** (gate đầu tiên trong §1) — trên Tab8C `9E0C3DC4`:
   gỡ `adb uninstall vn.khosach.reader` → cài APK elite mới → **đừng cấp gì** → mở app → đo logcat.
   ⚠️ Nếu `adb` bấm/thao tác không được (bẫy picker SAF đã ghi ở AGENTS) → **hỏi user sau 3 cách**.
5. **Smoke FULL/LITE TTS**: cài FULL → mở sách → bấm "Đọc văn bản (TTS)" → ghi kết quả → tương tự LITE.
   (FULL/LITE đang cài trên máy là bản cũ — cài APK test `e2b3b-*` hoặc build mới của bạn.)
6. Stage FULL cuối → `check-docs` exit 0.
7. **File kết quả** `elite/E2b4-KETQUA-<YYYYMMDD>.md`: diff từng file · output thật từng gate ·
   bảng §2 đã xử lý/đã bỏ · PASS/FAIL · việc còn tồn. Không suy đoán (§8.5).
8. **STATE.md**: 1 entry đầu §5 (giữ đúng 2 entry).

## 4. Rủi ro đã biết

1. **Phá FULL/LITE là rủi ro lớn nhất** — mọi nhánh PHẢI gate flavor; gate chứng minh = merged manifest
   diff 0 + verify 3 nhánh + smoke FULL/LITE (TTS) chạy như cũ.
2. Elite trên máy **đã có grant tree + đã deny All-files** → sau khi sửa, app phải boot được ngay
   (đây chính là smoke). Nếu kẹt → debug theo logcat `extractAssets` / `E2b3b-SPIKE`.
3. `WRITE_EXTERNAL_STORAGE`/`READ_EXTERNAL_STORAGE` (`maxSdkVersion=29`) trong **main manifest**:
   giữ nguyên (FULL/LITE cần; elite không xin runtime nên không ảnh hưởng) — **không đụng** trừ khi có bằng chứng.
4. Còn tồn E2b.3b (ngoài scope, không tự làm trừ khi đụng): Bước 6/7 defer · `dumpLogcat`/`coverimage`
   hard-code · video ngoài tree (mâu thuẫn gate §8.5 — đã báo Admin, chờ quyết).

## 5. Dừng & hỏi Admin §8.3 (vấn đề → phương án → đề xuất → rủi ro) khi

- Gate FULL/LITE fail sau 2 lần thử có bằng chứng → dừng NGAY.
- Smoke deny cold-boot vẫn fail sau 3 lần sửa có bằng chứng → dừng (kèm logcat).
- Muốn đổi thêm gì ngoài bảng §2 (vd: gỡ cả `WRITE_SETTINGS`, đổi UX tree picker) → dừng hỏi.
- Thao tác trên thiết bị adb làm không được sau 3 cách → **hỏi user** (luật AGENTS mới).

## 6. Deliverables

1. `elite/E2b4-KETQUA-<YYYYMMDD>.md` (diff · output thật · PASS/FAIL · còn tồn).
2. `STATE.md` 1 entry (giữ 2) + snapshot sha + SFTP.
3. Nếu đổi file stage → bump marker đúng nhánh (rule AGENTS); `MANAGE` nằm trong **manifest elite**
   (không phải bundle) → thường **không cần bump FULL/LITE** — nhưng nếu `deploy/` đổi thì bump.

## 7. Quyền tự quyết (§8.2) — KHÔNG cần hỏi

Cách gate flavor (`MainApp.FLAVOR` vs BuildConfig) · thứ tự sửa dòng 3–9 · có gộp `showMandatoryPermissionDialog`
vào `waitForMandatoryPermissions` hay tách · cách smoke (install mới vs appops deny) · mọi lỗi build/test
thường gặp · cách ghi log để smoke dễ chứng minh.

# PHIẾU GIAO VIỆC E2b.3b — SAF TREE HOME SÁCH (KHÔNG COPY)

> 2026-12-02 · Trạng thái: **CHỜ ADMIN GIAO** · Plan gốc: `elite/KEHOACH-ELITE-20261201.md` §5.1 · Nguyên tắc: plan **§8**
> Phiếu này **tự chứa** — session nhận việc chỉ cần đọc nó + 4 file tham chiếu bên dưới.

## 0. Đọc bắt buộc trước khi làm

1. `elite/KEHOACH-ELITE-20261201.md` — §5.1 (lộ trình), **§6 quyết định #3 = bỏ `MANAGE_EXTERNAL_STORAGE`, làm SAF**,
   **§E2b.2 = P2 "sách KHÔNG copy"**, §8 nguyên tắc thực thi.
2. `elite/E2b1-KHAOSAT-FILE-20261201.md` — khảo sát 83 điểm truy cập file (bảng phân loại A/B/C, 3 phương án P1/P2/P3).
3. `elite/E2b3a-KETQUA-20261202.md` — pha trước: datadir elite **đã** chuyển app sandbox
   (`KO_HOME` → `/storage/emulated/0/Android/data/vn.khosach.reader/files/koreader`, nguồn duy nhất `MainApp.datadir()`).
   Bạn **kết nối tiếp** từ đó.
4. `AGENTS.md` — Verify bắt buộc, **lệnh snapshot**, bẫy plugin trùng/marker.

## 1. Mục tiêu + Definition of Done

**Mục tiêu**: Elite **duyệt + đọc sách tại home `/sdcard/ebooks` (thư mục THẬT, không copy, không migrate)**
chỉ với **SAF tree permission** — không còn phụ thuộc `MANAGE_EXTERNAL_STORAGE`.

**Done khi TẤT CẢ gate sau PASS (output thật, §8.5):**
- [ ] `verify --full` **exit 0 cả 3 nhánh** (FULL 478/46 · LITE 463/53 · ELITE 464/53).
- [ ] **Build 3/3** `BUILD_RESULT=PASS`, 0 dòng `^e: `.
- [ ] **Smoke elite với QUYỀN BỊ TỪ CHỐI thật**:
      `adb shell appops set vn.khosach.reader MANAGE_EXTERNAL_STORAGE deny` → mở app →
      **chọn tree home** → duyệt thấy sách → **mở + đọc + lật trang** epub (và pdf) →
      thoát, mở lại (position nhớ) → highlight/ghi chú lưu được → **`Patching failed`=0**.
- [ ] **FULL/LITE smoke trên máy** — ⚠️ **nợ từ E2b.3a (chưa làm, không được PASS suy đoán)**: cài 1 trong 2 nhánh,
      mở sách, TTS chạy — xác nhận y hệt trước khi đợt này đóng.
- [ ] Bundle stage cuối = **FULL**, `check-docs.sh` exit 0.
- [ ] File kết quả + STATE entry + snapshot SFTP (xem §8).

## 2. Yêu cầu kỹ thuật — điểm vào code ĐÃ verify (dùng đúng, đừng dò lại)

| # | Hành vi | Choke point (file:dòng) | Vấn đề với SAF |
|---|---|---|---|
| 1 | **Mở sách** (native C) | `frontend/document/documentregistry.lua:229` `openDocument(file)` → `frontend/document/pdfdocument.lua:27` `pdf.openDocument(self.file)` · `frontend/document/credocument.lua:172` `cre.newDocView` | **C/native chỉ nhận đường dẫn THẬT** — `content://` không mở được. Đây là nút thắt lớn nhất |
| 2 | `mod_time` (cache invalidation) | `frontend/document/document.lua:203` `lfs.attributes(self.file, "modification")` | cần path thật |
| 3 | **Listing** thư mục | `frontend/ui/widget/filechooser.lua:115-116` `pcall(lfs.dir, path)` | cần path thật |
| 4 | md5 sách (syncbox) | `deploy/plugins/syncbox.koplugin/scan.lua:140-145` `lfs.attributes` + `Util.partial_md5` | ⚠️ **đã có fallback**: nếu attributes ≠ "file" → dùng `md5(basename)` (type `"filename"`) → **degrade được, không vỡ** |
| 5 | Sidecar `.sdr` cạnh sách | `frontend/docsettings.lua:45` (`is_hash_location_enabled = isDir(DOCSETTINGS_HASH_DIR)`) + `:102-104` (`readSetting("document_metadata_folder","doc")` → `"hash"`) | **ĐÃ CÓ chế độ `"hash"`** (gom sidecar về datadir — giờ đã sandbox) → bật là xong, **không cần ghi cạnh sách qua SAF** |
| 6 | Thao tác file (xoá/đổi tên/copy/move sách) | `frontend/apps/filemanager/filemanager.lua` (`:1171,1198` xoá · `:920,1253,1335,1341` copy/rename/move) | cần `DocumentsContract` (Kotlin bridge) |
| 7 | Ghi vào home (Wikipedia epub · downloadmgr · shortcuts mkdir) | `frontend/ui/widget/dictquicklookup.lua:184-190,740-747` · `frontend/ui/downloadmgr.lua:45` · `frontend/apps/filemanager/filemanagershortcuts.lua:38-76` | ghi qua SAF, hoặc **defer có ghi rõ** |

## 3. Kỹ thuật lõi (quyền tự quyết §8.2 — chốt cách làm rồi ghi lý do vào kết quả)

1. **Grant tree**: `ACTION_OPEN_DOCUMENT_TREE` (1 lần, first-run) → `takePersistableUriPermission` (sống qua reboot) →
   lưu URI + map **prefix** (`/sdcard/ebooks/…` ↔ `content://…/tree/…`). Đề xuất: nhận tree người dùng chọn,
   set `home_dir` = đường dẫn ảo của tree (khớp `1-00-v1-defaults` đang set `/sdcard/ebooks`).
2. **Fd-trick cho native** (giả định sống còn — **phải spike chứng minh ở Bước 1**):
   `ContentResolver.openFileDescriptor(uri,"r")` → fd → truyền **`/proc/self/fd/N`** cho `pdf.openDocument`/`cre`
   → native `fopen` mở được (dup fd). **Giữ fd sống tới khi `DocumentRegistry:closeDocument`** (`documentregistry.lua` — đóng sai = vỡ).
   ⚠️ Đánh đổi: `self.file` thành fd-path sẽ đổi cache key (`document.lua:140,394,402` nhúng `self.file`) →
   cân nhắc giữ **path ảo** làm `self.file` cho UI/key và chỉ **thay lúc truyền xuống native** — chọn phương án đo được, ghi lý do.
3. **Gate runtime BẮT BUỘC** (core `frontend` là **source dùng chung 3 nhánh**): mọi đường mới phải có dòng đầu
   `if not (android.prop.flavor=="elite" and tree_granted) then return <hành vi cũ> end`
   (pattern gate đã có: `assets/android.lua:2800`, `tts_piper.lua:31`). FULL/LITE + API<30 → **đường cũ y hệt**.
4. **API < 30** (minSdk elite = 24): Android ≤10 vẫn đọc path trực tiếp (manifest đã `READ/WRITE maxSdkVersion=29`) →
   **không cần SAF** — chỉ kích hoạt SAF trên API ≥ 30. Ghi vào kết quả.
5. **Ưu tiên cấu trúc**: nếu sửa được bằng **file patch stage riêng cho elite** (`stage-apk.sh` nhánh `ELITE=1`
   copy thêm file) → tốt hơn patch core; nếu buộc sửa core → giữ diff tối thiểu + gate runtime. Tự quyết theo §8.1.

## 4. Các bước — mỗi bước snapshot/verify theo §8.4

**Bước 1 — SPIKE fd-trick (làm trước, nhỏ, có bằng chứng)**
Cài elite trên Tab8C `9E0C3DC4` → `appops deny MANAGE_EXTERNAL_STORAGE` → (grant tree tạm bằng cách code thử)
mở 1 epub thật bằng `/proc/self/fd/N` → **chụp logcat chứng minh mở được + render trang**.
→ **FAIL = STOP §8.3**, trình Admin: fd-trick không chạy được trên thiết bị này → phương án thay thế (không tự đổi hướng).

**Bước 2 — Grant flow**: dialog first-run chọn home tree · persist permission · lưu URI · map prefix · set `home_dir`.
- Test: kill app + reboot máy → tree **vẫn còn grant** (persist qua reboot).

**Bước 3 — Read path**: patch choke point #1 + #2 (mở sách + `mod_time`) gate runtime.
- Test với `appops deny`: mở epub + pdf, đọc 10 trang, thoát/vào lại, đổi trang rồi quay lại (cache invalidation đúng nhờ mod_time).

**Bước 4 — Listing**: patch choke point #3 (filechooser) gate runtime.
- Test: duyệt home thấy đúng sách (tên/kích thước), sort/search vẫn chạy, vào thư mục con được.

**Bước 5 — Sidecar hash**: bật `document_metadata_folder="hash"` **cho elite** (không đụng default FULL/LITE) +
tạo `DOCSETTINGS_HASH_DIR` (`docsettings.lua:45` chỉ enable khi dir tồn tại).
- Test: đọc + highlight + thoát → file `.sdr` **ở datadir sandbox**, không ghi cạnh sách; mở lại position/ghi chú đúng.

**Bước 6 — Thao tác file (được phép defer)**: xoá/đổi tên/copy/move sách (#6) qua `DocumentsContract` bridge.
→ **Nếu defer**: ghi rõ vào kết quả là **tính năng còn thiếu ở elite** + cách user thay thế (dùng app quản lý tệp).
Ghi chú syncbox (#4): fallback basename **đã sẵn** — ghi nhận degraded mode, không chặn gate.

**Bước 7 — Gate tổng** (§1 checklist) + dọn: stage FULL cuối · `check-docs` exit 0 · **smoke FULL/LITE (nợ E2b.3a)**.

## 5. Rủi ro / mâu thuẫn đã biết — ĐỌC TRƯỚC khi làm

1. **Video vs gate §8.5**: sau E2b.4 (bỏ quyền), `VideoPlayerActivity.kt:539` mở video bằng `Uri.fromFile`
   → video ở `Download` (ngoài tree) **sẽ không mở được**. Còn mâu thuẫn với gate "video hoạt động".
   → **Báo Admin sớm** với 3 phương án: (a) user chọn tree rộng = `/storage/emulated/0` (⚠️ spike: Android có cho
   chọn root không — **chưa xác nhận**), (b) VLC nhận `content://` (VLC hỗ trợ), (c) chấp nhận giới hạn.
2. **syncbox** tự quét `/sdcard/ebooks|Books|Download` (`syncbox main.lua:1456-1459`) — ngoài tree thì không thấy.
3. **Còn tồn từ E2b.3a chưa sửa** (thuộc data app, sửa được trong đợt này nếu đụng): `dumpLogcat()` →
   `/sdcard/koreader/crash.log` (`A8`) · `coverimage.koplugin/main.lua:45` hard-code.
4. **Core `frontend` dùng chung 3 nhánh** — gate runtime là bắt buộc, sai = phá FULL/LITE.
5. Chưa có quyết định về **migration dữ liệu sideload cũ** (`/sdcard/koreader` của app `org.koreader.launcher`
   sang elite) — **ngoài scope**, không tự làm.

## 6. Dừng & hỏi Admin theo §8.3 (vấn đề → phương án → đề xuất → rủi ro) khi

- Bước 1 spike **fd-trick FAIL** (P2 có thể bất khả thi → trở lại Admin chọn phương án).
- Gate FULL/LITE fail sau 2 lần thử có bằng chứng → dừng NGAY.
- Phải đổi UX người dùng thấy được (vd: bắt buộc chọn 2 thư mục, đổi tên nút) → dừng hỏi.
- Phát hiện mất dữ liệu người dùng có thể xảy ra (ghi đè file thật) → dừng hỏi.

## 7. Deliverables bắt buộc

1. `elite/E2b3b-KETQUA-<YYYYMMDD>.md`: diff từng file · output thật từng gate · bảng choke point đã xử lý /
   chưa xử lý (defer) · spike fd-trick bằng chứng · PASS/FAIL · việc còn tồn.
2. `STATE.md`: 1 entry đầu §5 (giữ đúng 2 entry), snapshot sha + SFTP.
3. Snapshot trước khi sửa: `reader-elite-e2b3b-<YYYYMMDD>` (lệnh AGENTS, thêm `elite` vào tar, `docker cp` SFTP).
4. Bundle đổi file → **bump marker đúng nhánh** (rule AGENTS: sửa file stage → bump + `verify-lite` cùng lúc);
   marker FULL/LITE **chỉ bump khi file của họ đổi** — đổi riêng file elite thì không đụng marker 2 nhánh cũ.

## 8. Quyền tự quyết (§8.2) — KHÔNG cần hỏi

Chọn vị trí patch (core gate-runtime vs file stage riêng) · cách ánh xạ prefix↔URI · cách giữ fd sống ·
cách cache key · cấu trúc Kotlin bridge · thứ tự Bước 3–6 (trừ Bước 1 spike là bắt buộc đầu tiên) ·
defer Bước 6 (nhưng phải ghi rõ) · mọi lỗi build/test kỹ thuật thường gặp.

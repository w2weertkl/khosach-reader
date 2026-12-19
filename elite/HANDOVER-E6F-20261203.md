# HANDOVER E6f — trạng thái + pha tiếp theo (03/12/2026)

> Người nhận: Admin / phiên tiếp theo. Đọc file này + `KIENTRUC-ELITE-SAF-20261203.md`
> + `E6-BAO-CAO-20261203.md` là đủ ngữ cảnh, không cần đọc log cũ.

## 1. Đang ở đâu

| Nhánh | Marker bundle | APK debug mới nhất | sha256 | Trạng thái |
|---|---|---|---|---|
| ELITE | `V3.0.16-elite-20261203` (468 file) | `KhoSachElite-V3.0.16-elite-e6f-debug-20261203.apk` (180.024.779 B) | `b1569858f648` | **đang cài trên Tab8C, sync UP PASS** |
| FULL | `V1.3.83-s2s3r-20261203` (480) | `KhoSach-V3.3.52-s2s3r-e6f-debug-20261203.apk` (369.374.600 B) | `d72ae4c42f62` | build+verify PASS, chưa cài máy |
| LITE | `V2.0.58-lite-s2s3r-20261203` (465) | `KhoSachLite-V2.0.58-lite-e6f-debug-20261203.apk` (159.446.191 B) | `a35587996bde` | build+verify PASS, chưa cài máy |

Gate E6f (output thật): `verify --full` exit 0 ×3 (ELITE 56/0 · LITE 56/0 · FULL 49/0) ·
`verify-syncbox` 370/0 · `V-PROTOTYPE` 370 · build 3/3 PASS 0 `^e: ` ·
`check-docs --hash` exit 0 · stage cuối FULL. Snapshot `reader-e6d-20261203` đã SFTP
(E6e/E6f dùng chung).

Máy test:
- **Tab8C** (`9E0C3DC4`, Android 11): ELITE V3.0.16, grant `.../ebooks`, thư viện thật ~39 file.
  Boox tự `enabled=3` sau mỗi lần cài → luôn `pm enable` sau install.
- **A54** (`R5CW30KHHRH`, Android 16): **mất adb** (`Connection refused` cả wireless + USB vắng) —
  ELITE cuối trên máy là V3.0.9.
- **Lenovo**: rút cáp từ E6a, chưa test lại từ E5.5.

## 2. Vừa xong (E6f): sync UP đọc sách trong tree

- Lỗi: mở sách đọc được nhưng SYNC → up lên Trang tổng FAIL
  (`upload FAIL ... Permission denied`, `file_sha=nil` trong `syncbox/log.txt`).
- Nguyên nhân: mọi điểm đọc file sync dùng `io.open`/`lfs` trực tiếp.
- Vá (file chung → bump 3 marker): `sb_util.native_path()` qua bridge + export
  `elite_saf_native` ở 2-05; `api._request`, `_upload_item`, `read_file`/`copy_file`,
  `scan` (`io_path_for`) resolve trước IO, giữ path gốc trong item.
- **Admin test tay Tab8C: gửi lên Trang tổng THÀNH CÔNG** (xác nhận miệng 03/12).

## 3. Tồn đọng đã biết (đừng coi là PASS)

1. **Crash submenu "AI Học Tập"** (né bằng thiết kế E6e, root-cause chưa rõ): hàng
   `_("AI Học Tập")` crash khi mở menu `+` 3/3; hàng ASCII mở ngon; bấm vào mở
   submenu vẫn crash. Đã né bằng ô ảo + vào thẳng datadir (không dialog).
2. **`safListDir` delimiter**: tên file chứa `\t`/`\n` vỡ parser (Lua + Kotlin).
3. **Nút "Đổi thư mục thư viện"**: chưa có bridge `openSafTreePicker` → đổi root phải gỡ/cài lại.
4. Chưa test: sync LÊN/DOWN nhóm nhiều máy thật, luồng `content://` từ app ngoài,
   Lenovo, A54 (mất adb), FULL/LITE hồi quy trên máy.
5. Tab8C có 2 thư mục sách `ebooks` + `Books`: mới chỉ chuẩn hoá theo root được cấp,
   chưa quyết thư mục nào là chuẩn khi user cấp sai.

## 4. PHA TIẾP THEO — săn lỗi do kiến trúc mới / LITE→ELITE (đề xuất, chờ duyệt)

Mục tiêu: rà có hệ thống mọi chỗ còn giả định "đọc trực tiếp FS" hoặc "tên thư mục
cố định", vì ELITE không còn All-files. Thứ tự ưu tiên theo mức độ user chạm:

| # | Vùng rà | Dấu hiệu lỗi nếu còn sót | Cách kiểm |
|---|---|---|---|
| 1 | TTS/ASR model + voiceinput ghi âm | engine không load / mất tiếng trên elite | mở sách → đọc 1 trang + ghi âm 1 lệnh, đọc log `tts:` |
| 2 | VLC/video ngoài tree | mở video ngoài `ebooks` fail (spike root §VIDEO trong KEHOACH) | test video trong + ngoài tree |
| 3 | FTP server | list/ghi ngoài sandbox fail | bật FTP, duyệt từ PC |
| 4 | Export/share (ghi chú, highlight, annotations ra file) | file xuất rơi vào sandbox user không thấy | xuất 1 ghi chú, tìm file |
| 5 | Từ điển/dict, ambient sound, viết vẽ (writenote/viettrang) | thiếu data/model | mở từng tính năng 1 lần |
| 6 | OTA update (`DOWNLOAD_COMPLETE` đã guard E5.4) | hồi quy sau đổi code | kiểm log ota |
| 7 | Tìm kiếm file (filesearcher) trong tree | `lfs.dir` trực tiếp → liệt kê sai | tìm 1 tên sách trong FM |
| 8 | collections/bookinfo/metadata cache với path ảo | bìa/metadata mất sau restart | restart app 2 lần, so bìa |
| 9 | Hồi quy FULL/LITE trên máy | build xanh nhưng chạy vỡ | cài FULL+LITE, smoke đọc sách + TTS |

Cách làm mỗi mục: snapshot → sửa nhỏ → gate (stage/verify/build nhánh liên quan) →
test máy có log + ảnh → ghi PASS/FAIL + tồn. **Không trộn nhiều mục vào 1 marker.**

## 5. Checklist bàn giao phiên

- [x] Gate 3 nhánh + build 3/3 + `check-docs --hash` (E6f)
- [x] APK registry + marker STATE/README khớp
- [x] Kiến trúc (`KIENTRUC-ELITE-SAF-20261203.md`) + báo cáo tổng hợp (`E6-BAO-CAO-20261203.md`)
- [x] Snapshot e6d + ảnh e6d-*.png đã SFTP
- [ ] Test tay E6f đủ checklist trên Tab8C (mới có sync UP; còn tile AI study→datadir, `..`, về thư viện, nhận sách trùng)
- [ ] Quyết thư mục chuẩn Tab8C (`ebooks` vs `Books`) khi user cấp sai
- [ ] A54 nối lại adb / Lenovo cắm lại để hồi quy

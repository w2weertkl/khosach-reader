# E2b.1 — KHẢO SÁT ĐIỂM TRUY CẬP FILE (survey, CHƯA code)

> 2026-12-01 · Phase **E2b.1** của `elite/KEHOACH-ELITE-20261201.md` §5.1 · input cho **E2b.2** (PM trình Admin chọn kiến trúc SAF).
> READ-ONLY: file này là file MỚI duy nhất được tạo; không sửa bất kỳ file nào khác.
> Quy tắc §8.5: **mọi kết luận kèm `file:dòng`**. Không suy đoán — mục nào không kiểm được sẽ ghi "chưa kiểm".

---

## 0. Phạm vi đã quét

| Nhóm | Đường dẫn | Trạng thái |
|---|---|---|
| Kotlin launcher | `koreader/platform/android/luajit-launcher/app/src/main/java/org/koreader/launcher/**` + `extensions/**` | ✅ quét hết |
| Manifest + provider | `koreader/platform/android/luajit-launcher/app/src/main/AndroidManifest.xml`, `res/xml/provider_paths.xml` | ✅ |
| Bridge Lua của launcher | `koreader/platform/android/luajit-launcher/assets/android.lua` | ✅ (chỉ phần file/path) |
| Bundle Lua của mình | `deploy/patches/*.lua` · `deploy/plugins/**/*.lua` · `deploy/settings.reader.lua` · `deploy/settings/*.lua` · `proto-viettrang/viettrang.koplugin/*.lua` | ✅ |
| KOReader core (mức tổng quan) | `koreader/datastorage.lua`, `frontend/**` (grep có mục tiêu) | ✅ mức tổng quan, **không** phân tích sâu toàn bộ frontend |
| Ngoài phạm vi | `deploy/verify/**` (script host, không lên máy) · `koreader/frontend` khi không liên quan file · `.bak-*` | ❌ không tính |

**Bảng dưới đây: 83 điểm** (A = Kotlin 30 · B = bundle Lua 30 · C = KOReader core 23).

---

## 1. BẢNG CHÍNH

Legend **Loại**: `data app` = app-specific (filesDir / getExternalFilesDir, không cần quyền) · `data người dùng` = **`/sdcard/koreader`** (shared storage, app tạo/quản lý) · `thư mục người dùng chọn` = home sách, Download, `/sdcard/*` ngoài datadir · `file mở từ app khác` = intent/`content://` · `quyền/kiểm tra` = không đọc/ghi file nhưng quyết định khả năng truy cập.

### A. Kotlin launcher (30 điểm)

| # | Điểm truy cập | Vị trí (file:dòng) | Thao tác | Đường dẫn/URI | Loại | Độ khó SAF | Ghi chú |
|---|---|---|---|---|---|---|---|
| A1 | Extract bundle `koreader-deploy.7z` → datadir | `koreader/platform/android/luajit-launcher/app/src/main/java/org/koreader/launcher/Assets.kt:40-49,62-84` (dòng 49 `File(MainApp.storage_path,"koreader")`, dòng 76-82 copy) | ghi (ghi đè) | `/storage/emulated/0/koreader/**` | data người dùng | Trung bình | **Điểm trung tâm của bundle** — mọi patch/plugin/font/dict/model đều đi qua đây |
| A2 | Marker `.deploy-version` đọc/ghi mỗi boot | `Assets.kt:50,55-56,93` | đọc/ghi | `/sdcard/koreader/.deploy-version` | data người dùng | Trung bình | đổi datadir thì marker phải đổi theo (mất marker → extract lại mỗi boot) |
| A3 | Bootstrap core KOReader → internal | `Assets.kt:149-208` (155-156 deleteRecursively, 174,186-191) | ghi | `filesDir` (internal) | data app | Dễ | KHÔNG đụng external (`Assets.kt:46`) |
| A4 | Đọc `git-rev` để quyết định bootstrap | `Assets.kt:112-147` (113, 131) | đọc | `filesDir/git-rev`, `filesDir/llapp_main.lua` | data app | Dễ | |
| A5 | Dọn plugin cũ trong filesDir | `Assets.kt:95-106` | ghi/xoá | `filesDir/plugins/{my_ai,vlcplayer,ambientsound,tts}.koplugin` | data app | Dễ | trùng với B2 (Lua tự dọn) |
| A6 | `storage_path = Environment.getExternalStorageDirectory()` | `MainApp.kt:96` | đọc đường dẫn gốc | `/storage/emulated/0` | data người dùng | Dễ | **nguồn gốc mọi đường dẫn external**; `getExternalPath()` trả về cho Lua ở `MainActivity.kt:427-429` |
| A7 | `app_storage_path = storage_path + "/" + NAME` | `MainApp.kt:97` | cấu hình | `/sdcard/koreader` (vì `-PprojectName='KOReader'` — `koreader/make/android.mk:140`) | data người dùng | Trung bình | |
| A8 | `dumpLogcat()` ghi crash.log | `MainApp.kt:41-44`; gọi tại `MainActivity.kt:332-334` (`dumpLogs`) | ghi | `/sdcard/koreader/crash.log` | data người dùng | Trung bình | đổi sang `cacheDir` là hết điểm này (dễ) |
| A9 | Crash report internal | `MainApp.kt:98`; đọc ở `CrashReportActivity.kt:24` | ghi/đọc | `cacheDir/crash.log` | data app | Dễ | |
| A10 | `hasMandatoryPermissions()` — All-files access | `MainActivity.kt:858-866` (`Environment.isExternalStorageManager()` dòng 861) | kiểm quyền | MANAGE_EXTERNAL_STORAGE / WRITE_EXTERNAL_STORAGE | quyền/kiểm tra | — | **Điểm phải gỡ ở elite (quyết định #3)** |
| A11 | Dialog mở trang "Truy cập tất cả các file" | `MainActivity.kt:908-946` (930-937 intent), `948-963` | quyền | `ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION` | quyền/kiểm tra | — | |
| A12 | Chặn boot tới khi có quyền | `MainActivity.kt:367-376` (`waitForMandatoryPermissions` dòng 371), `878-906` (sleep 300ms vòng lặp) | luồng | — | quyền/kiểm tra | — | gỡ quyền ở elite → **phải gỡ luôn block này**, không thì treo boot |
| A13 | Hiện dialog quyền ở onCreate/onResume | `MainActivity.kt:148-154`, `163-167` | luồng | — | quyền/kiểm tra | — | |
| A14 | Nhận file từ app khác (`ACTION_VIEW`) | `MainActivity.kt:435-442` | đọc URI ngoài | `file://` hoặc `content://` | file mở từ app khác | Trung bình | |
| A15 | `Uri.absolutePath()` phân loại scheme | `extensions/UriExtensions.kt:16-22` | đọc | `file://` → path thật; `content://` → đoán | file mở từ app khác | Trung bình | |
| A16 | `pathFromContent()` **đoán path thật** qua `/proc/self/fd` readlink | `extensions/UriExtensions.kt:75-108` (81-87 readlink; 99-108 fallback) | đọc | path đoán được → trả thẳng cho Lua | file mở từ app khác | Khó | ⚠️ đoán đúng **chỉ khi** file nằm trên storage app đọc được; không All-files → hay rơi vào nhánh copy (A17) |
| A17 | `toFile()` copy `content://` → app dir | `extensions/UriExtensions.kt:24-58` (41-52), `67-73` | ghi | `getExternalFilesDir(null)` = `/sdcard/Android/data/<pkg>/files` | data app | Dễ | ✅ **đã là pattern SAF copy sẵn có** — tái dùng được nguyên cho elite |
| A18 | Kết quả SAF picker → copy vào thư mục Lua chỉ định | `MainActivity.kt:250-263` (258,260); `MainActivity.kt:734-739` (`safFilePicker` đặt `lastImportedPath`) | ghi | thư mục do FileManager chỉ định (thường ngoài app dir) | thư mục người dùng chọn | Khó | copy **vào** shared storage = vẫn cần quyền ghi |
| A19 | `filePicker()` = `ACTION_OPEN_DOCUMENT` (single file) | `extensions/ActivityExtensions.kt:60-74` (dòng 63) | đọc (SAF single) | SAF document | file mở từ app khác | Dễ | ✅ **SAF sẵn có của upstream** — dùng cho "Import files here" |
| A20 | `isPathInsideSandbox()` = `startsWith("/sdcard")` | `MainActivity.kt:632-639` (635,636) | kiểm tra | `/sdcard*` | quyền/kiểm tra | — | nếu datadir đổi sang `/sdcard/Android/data/...` thì nhánh này **vẫn đúng** (nó bắt đầu bằng `/sdcard`) — nhưng nếu dùng tree URI thì sai hoàn toàn |
| A21 | VLC mở file media bằng path thật | `VideoPlayerActivity.kt:83-84`, `183-191`, `530-547` (dòng 539 `Uri.fromFile(File(path))`) | đọc | path local (vd `/sdcard/Movies/x.mp4`) hoặc `http(s)://` | thư mục người dùng chọn | Khó | ⚠️ `Uri.fromFile` **không nhận** `content://tree/...`; stream http(s) (dòng 183) không ảnh hưởng SAF |
| A22 | Self-update: DownloadManager → app dir | `ApkUpdater.kt:25,33,46`; cài ở `59-76` (63 FileProvider) | ghi | `getExternalFilesDir(null)` | data app | Dễ | elite **tắt hẳn** (`MainApp.OTA_UPDATES=false`, `ApkUpdater.kt:24,53-56`) |
| A23 | Thẻ SD ngoài (`volumes[1]`) | `extensions/ActivityExtensions.kt:94-107`; trả Lua qua `MainActivity.kt:431-433` | đọc | path thẻ SD thật | thư mục người dùng chọn | Khó | luôn cần quyền — không có bản SAF thay thế equivalent |
| A24 | TestActivity ghi log ra root external | `TestActivity.kt:45` (`storage_path + "/test.log"`), `238` | ghi | **`/sdcard/test.log`** | thư mục người dùng chọn | Khó | elite sẽ `exported=false` + bỏ (E2.2) → biến mất |
| A25 | `pruneCacheDir()` xoá mọi file trong app dir | `extensions/ActivityExtensions.kt:194-204` | xoá | `getExternalFilesDir(null)/*` | data app | Dễ | |
| A26 | **TtsHelper — KHÔNG truy cập file** | `TtsHelper.kt:29-87` (toàn file: chỉ `TextToSpeech` + `ConcurrentHashMap`) | 0 điểm | — | không truy cập file | Dễ | ✅ bằng chứng đọc hết file: không có `File`/`io` nào |
| A27 | Manifest nhận URI ngoài (`file`/`content`, 40+ mime) | `AndroidManifest.xml:55-106`, `107-142` | khai báo | `file://`, `content://` | file mở từ app khác | Dễ | giữ nguyên cho elite (không phải điểm cần SAF) |
| A28 | Manifest quyền lưu trữ | `AndroidManifest.xml:14-17` (READ/WRITE `maxSdkVersion=29`), `24-25` (MANAGE_EXTERNAL_STORAGE), `36` (`requestLegacyExternalStorage`) | khai báo | — | quyền/kiểm tra | — | elite gỡ qua flavor manifest (E2.2) |
| A29 | FileProvider (`external-path path="."`) | `AndroidManifest.xml:169-177`; `res/xml/provider_paths.xml:2-5` | cung URI nội bộ | toàn bộ root external + app dirs | data app | Dễ | chỉ dùng để share URI mà app tự tạo (cài APK) |
| A30 | Bridge Lua: `getExternalStoragePath` / `importFile` / `getIntent` / `getFlavor` | `assets/android.lua:1643-1654`, `1656-1667`, `1685-1710`, `1741-1748`, `1991` | cầu nối (không tự truy cập file) | — | bridge | — | `android.prop.flavor` (dòng 1991) = **cửa để gate theo flavor** trong Lua |

### B. Bundle Lua của mình (30 điểm)

| # | Điểm truy cập | Vị trí (file:dòng) | Thao tác | Đường dẫn/URI | Loại | Độ khó SAF | Ghi chú |
|---|---|---|---|---|---|---|---|
| B1 | `settings.reader.lua` đọc (core) + ghi (patch) | `deploy/settings.reader.lua:2`; `deploy/patches/1-00-v1-defaults.lua:27,67-74,101-104` | đọc/ghi | `<datadir>/settings.reader.lua` | data người dùng | Trung bình | |
| B2 | Patch dedupe plugin: `lfs`/`io`/`os.remove` trên CWD **và** datadir | `deploy/patches/1-01-plugin-dedupe.lua:34-35,42-69,74-110` | đọc/ghi/xoá | `filesDir/plugins/*` (CWD) + `<datadir>/plugins/*` | data app | Trung bình | rescue `settings.lua`/`prompts_user.lua` từ CWD → datadir (dòng 75-90) |
| B3 | Logo splash đọc | `deploy/patches/2-00-brand-splash.lua:25,32` | đọc | `<datadir>/logo.png` | data người dùng | Dễ | |
| B4 | **`TTS_DIR` hard-code** | `deploy/plugins/tts.koplugin/tts_piper.lua:28` | cấu hình | **`/sdcard/koreader/data/tts/`** | data người dùng | Trung bình | ⚠️ KHÔNG qua DataStorage → đổi datadir bằng `KO_HOME` cũng **không** ảnh hưởng điểm này |
| B5 | Ghi/xoá file wav TTS (`io.popen ls` + `os.remove`) | `tts_piper.lua:198-201`, `242-254` | ghi/xoá | `<TTS_DIR>/job_*.wav` | data người dùng | Trung bình | `os.rename` cũng được dùng ở `tts_piper.lua:196` (comment) |
| B6 | Phát wav bằng JNIPlayer (đọc path) | `tts_piper.lua:356`, `412` | đọc | `<TTS_DIR>/job_*.wav` | data người dùng | Trung bình | |
| B7 | Đọc marker bundle `deploy-version.txt` | `deploy/plugins/tts.koplugin/main.lua:57` | đọc | `<datadir>/deploy-version.txt` | data người dùng | Dễ | mẫu **gate theo nhánh** (`IS_LITE`) — dùng lại được cho elite |
| B8 | `tts_android` — không file (chỉ `os.execute("sleep")`) | `deploy/plugins/tts.koplugin/tts_android.lua:273` | 0 điểm | — | không truy cập file | Dễ | engine Android TTS không đụng file |
| B9 | **`ASR_DIR` hard-code** | `deploy/plugins/voiceinput.koplugin/asr.lua:24,360-370,408-416` | đọc | **`/sdcard/koreader/data/asr/`** | data người dùng | Trung bình | cùng lỗi hard-code như B4 |
| B10 | Âm thanh nền: list/đọc/ghi presets | `deploy/plugins/ambientsound.koplugin/main.lua:31-33,79-121,236-249,745` | đọc/ghi | `<datadir>/data/ambient/`, `<datadir>/data/ambient_presets.lua` | data người dùng | Trung bình | `lfs.dir` (79), `io.open wb` (249) |
| B11 | Cấu hình my_ai (API key) | `deploy/plugins/my_ai.koplugin/ai_config.lua:22-23,39,49` | đọc/ghi | `<datadir>/plugins/my_ai.koplugin/settings.lua` | data người dùng | Trung bình | backup `.bak-YYYYMMDD` khi ghi |
| B12 | Prompt người dùng my_ai | `deploy/plugins/my_ai.koplugin/ai_user_prompts.lua:33,43` | đọc/ghi | `<datadir>/plugins/my_ai.koplugin/prompts_user.lua` | data người dùng | Trung bình | |
| B13 | Sổ tay AI ghi `.md` | `deploy/plugins/my_ai.koplugin/ai_actions.lua:391-411` (`408` dir, `448` append); đường dẫn lấy ở `main.lua:941-947` | ghi | `<datadir>/ai-notes/<tên sách>.md` | data người dùng | Trung bình | |
| B14 | Syncbox data dir (atomic write, tmp+rename) | `deploy/plugins/syncbox.koplugin/sb_util.lua:23-25,44-73,258-259` | ghi nguyên tử | `<datadir>/syncbox/{,tmp,pending}` | data người dùng | Trung bình | `os.rename` (`sb_util.lua:71`) |
| B15 | Syncbox settings | `deploy/plugins/syncbox.koplugin/main.lua:192` | đọc/ghi | `<datadir>/settings/syncbox.lua` | data người dùng | Trung bình | |
| B16 | Thư mục ebooks (mặc định datadir; cfg người dùng) | `main.lua:1401-1405` (1404 default), `360-361` (`ensure_dir` khi nạp) | tạo/list | `<datadir>/ebooks` (hoặc `cfg.ebooks_dir`) | data người dùng | Trung bình | nếu user đổi sang `/sdcard/ebooks` → thành loại "thư mục người dùng chọn" |
| B17 | **Ứng viên tìm sách hard-code** | `main.lua:1454-1476` (1456-1459) | list/đọc | `<datadir>/ebooks`, **`/sdcard/ebooks`**, **`/sdcard/Books`**, **`/sdcard/Download`** | thư mục người dùng chọn | Khó | 4 đường dẫn hard-code ngoài datadir |
| B18 | `_ebooks_scan()` — `lfs.dir` + `partial_md5` từng sách | `main.lua:1416-1447` | list/đọc | theo `ebooks_dir` | thư mục người dùng chọn | Khó | |
| B19 | PULL: ghi sách nhận vào ebooks/inbox | `main.lua:1024-1046` (1028 default `books-inbox`) | ghi | `<datadir>/books-inbox` hoặc `ebooks_dir` | thư mục người dùng chọn | Khó | |
| B20 | PULL: ghi ghi chú AI nhận được | `main.lua:1077` | ghi | `<datadir>/ai-notes/<name>` | data người dùng | Trung bình | |
| B21 | PUSH: đọc file sách để upload | `main.lua:1588`; `api.lua:91-93` (`io.open(opts.file,"rb")`) | đọc | đường dẫn sách (bên ngoài datadir) | thư mục người dùng chọn | Khó | |
| B22 | Quét `ai-notes` | `deploy/plugins/syncbox.koplugin/scan.lua:106-136` (107 dir, 110 `lfs.dir`) | list/đọc | `<datadir>/ai-notes` | data người dùng | Trung bình | |
| B23 | Quét nét vẽ `notes/` + `pagestrokes/` | `scan.lua:154-190` (155 dir) | list/đọc | `<datadir>/notes`, `<datadir>/pagestrokes` | data người dùng | Trung bình | |
| B24 | **`book_key_for()` đọc lại FILE SÁCH GỐC** (md5 từ path trong JSON) | `scan.lua:140-151` (144 `lfs.attributes(file)`, 146 `partial_md5`) | đọc | path sách lấy từ JSON ghi chú | thư mục người dùng chọn | Khó | ngoài datadir → phụ thuộc quyền đọc home sách |
| B25 | Merge: ghi `notes`/`pagestrokes` | `deploy/plugins/syncbox.koplugin/merge.lua:412,430` | ghi | `<datadir>/notes/<id>.json`, `<datadir>/pagestrokes/<id>.json` | data người dùng | Trung bình | |
| B26 | Writenote: ghi bản vẽ sidecar (tmp+rename+fsync) | `deploy/plugins/writenote.koplugin/draw_store.lua:21-23,33,70,149,161-220` (217 `os.rename`) | ghi nguyên tử | `<datadir>/notes/<document_id>.json` | data người dùng | Trung bình | `os.rename` **cùng filesystem** — nếu tách 2 filesystem sẽ vỡ (comment dòng 7-8) |
| B27 | Viettrang: ghi nét vẽ trang | `proto-viettrang/viettrang.koplugin/main.lua:65-67`; `pagestore.lua:8,375-400` (391 `os.rename`) | ghi nguyên tử | `<datadir>/pagestrokes/<document_id>.json` | data người dùng | Trung bình | |
| B28 | VLC: PathChooser start `/storage/emulated/0` → `Download` | `deploy/plugins/vlcplayer.koplugin/main.lua:205-216` (208,210-211) | list/đọc | `/storage/emulated/0`, `/storage/emulated/0/Download` | thư mục người dùng chọn | Khó | |
| B29 | Voiceinput: PCM chỉ trong RAM (không ghi file) | `deploy/plugins/voiceinput.koplugin/main.lua:305,352` | 0 điểm | — | không truy cập file | Dễ | |
| B30 | Toàn bộ bundle stage (patches/settings/fonts/dict/tts/asr/ambient/logo) | `deploy/stage-apk.sh:43-84,126-128` → nén `koreader-deploy.7z` (`stage-apk.sh:1-3`) | đọc (sau A1) | `<datadir>/**` | data người dùng | Trung bình | `fonts/` 7 file (45), dict 8 file (47), tts/espeak (59-70), asr 32MB (126-128), settings (83-84) |

### C. KOReader core — mức tổng quan (23 điểm)

| # | Điểm truy cập | Vị trí (file:dòng) | Thao tác | Đường dẫn/URI | Loại | Độ khó SAF | Ghi chú |
|---|---|---|---|---|---|---|---|
| C1 | **`DataStorage:getDataDir()` = `/sdcard/koreader`** | `koreader/datastorage.lua:16-50` (19-20 `KO_HOME`, **22** `android.getExternalStoragePath().."/koreader"`, 44-47 `lfs.mkdir`) | ghi (tạo dir) | `/storage/emulated/0/koreader` | data người dùng | Khó | **ĐIỂM TRUNG TÂM** — mọi thứ dưới đây phụ thuộc nó; `KO_HOME` (19-20) cho phép đổi **không cần sửa core** (xem §4-P1) |
| C2 | Tạo 11 thư mục con lúc nạp | `datastorage.lua:97-121` (123 gọi khi nạp) | ghi | `cache, clipboard, data, data/dict, data/tessdata, ota, plugins, screenshots, settings, styletweaks` | data người dùng | Trung bình | |
| C3 | Lịch sử đọc sách | `datastorage.lua:54-56`; `frontend/readhistory.lua:124`; `frontend/docsettings.lua:17-18` | ghi | `<datadir>/history` | data người dùng | Trung bình | |
| C4 | ⚠️ **Sidecar `<sách>.sdr` ghi NGAY BÊN CẠN SÁCH** (mặc định) | `frontend/docsettings.lua:102` (default `"doc"`), `113-140` (`getSidecarDir`, 129/140 `path..".sdr"`), `491` | ghi | `<thư mục chứa sách>/foo.epub.sdr/` | thư mục người dùng chọn | **Khó (nặng nhất)** | mở 1 cuốn sách ngoài app dir = **cần GHI** vào thư mục đó |
| C5 | ✅ Chế độ `"hash"` → sidecar gom về datadir | `frontend/docsettings.lua:124-138` (`DOCSETTINGS_HASH_DIR`); `datastorage.lua:75-77` | ghi | `<datadir>/hashdocsettings/<2 ký tự>/<md5>.sdr` | data người dùng | Dễ | **tính năng upstream sẵn có, chưa từng bật** → đòn bẩy lớn để bỏ nhu cầu ghi cạnh sách |
| C6 | Thư mục từ điển | `frontend/apps/reader/modules/readerdictionary.lua:128-130` | đọc | `<datadir>/data/dict` | data người dùng | Trung bình | dict 8 file do bundle bung ra (B30) |
| C7 | Cài từ điển mới (extract + `os.rename`) | `readerdictionary.lua:1720-1773` (1769,1773) | ghi/xoá | `<datadir>/data/dict` | data người dùng | Trung bình | |
| C8 | Font người dùng = `<home>/fonts` + `<home>/koreader/fonts` | `frontend/ui/elements/font_settings.lua:20-21` (Android), `55` (`system_fonts`) | list/đọc | **`/sdcard/fonts`**, `/sdcard/koreader/fonts` | thư mục người dùng chọn | Khó | điểm `"/sdcard/fonts"` **nằm ngoài datadir** |
| C9 | Cache font list | `frontend/fontlist.lua:11-12` (`./fonts` = CWD!), `209-213` | đọc/ghi | `<datadir>/cache/fontlist` (+ `./fonts` relative) | data người dùng | Trung bình | `fontdir="./fonts"` (11) là CWD-relative — nếu CWD đổi thì lệch |
| C10 | Cache tài liệu (cre/mupdf) | `frontend/document/doccache.lua:57`; `frontend/document/credocument.lua:96` | ghi | `<datadir>/cache/**` | data người dùng | Trung bình | |
| C11 | OTA dir | `frontend/ui/otamanager.lua:23` | ghi | `<datadir>/ota/` | data người dùng | Trung bình | |
| C12 | Screenshot | `frontend/ui/widget/screenshoter.lua:16` | ghi | `<datadir>/screenshots` | data người dùng | Trung bình | |
| C13 | **Home mặc định = `/sdcard`** (+ `home_dir` trong settings) | `frontend/device/android/device.lua:89` (`home_dir = android.getExternalStoragePath()`); `frontend/apps/filemanager/filemanagerutil.lua:25-27`; `reader.lua:289` | cấu hình home | `/sdcard` hoặc `settings["home_dir"]` (máy mình = `/sdcard/ebooks`) | thư mục người dùng chọn | Khó | home sách = **điểm E2b.2 phải chọn kiến trúc** |
| C14 | Ghi `cover.jpg` / `suspend_others.jpg` vào root external | `frontend/device/android/device.lua:595-600` | ghi | `/sdcard/cover.jpg` | thư mục người dùng chọn | Khó | |
| C15 | `Device:isValidPath()` realpath so với external | `frontend/device/android/device.lua:509-521` (512 realpath) | kiểm tra | — | quyền/kiểm tra | — | chặn/khóa các thao tác file ngoài "sandbox" |
| C16 | Mở file từ intent lúc resume | `frontend/device/android/device.lua:189-213` (189 `android.getIntent()`, 190 `lfs.attributes`) | đọc | path từ A14-A16 | file mở từ app khác | Trung bình | |
| C17 | FileManager liệt kê **bất kỳ thư mục nào** | `frontend/ui/widget/filechooser.lua:115-116` (`pcall(lfs.dir, path)`); `frontend/apps/filemanager/filemanager.lua:1406` | list | mọi path | thư mục người dùng chọn | Khó | **lfs.list = phải có path thật** → nút thắt của mọi phương án SAF tree |
| C18 | FileManager xoá file/thư mục | `filemanager.lua:1171,1198`; `frontend/util.lua:911-918` | xoá | mọi path | thư mục người dùng chọn | Khó | |
| C19 | FileManager đổi tên / copy / move | `filemanager.lua:920` (`copyFile`), `1253` (`renameFile`), `1335` (`moveFile`), `1341` | ghi | mọi path | thư mục người dùng chọn | Khó | `os.rename`/`lfs` |
| C20 | "Import files here" = SAF single picker → copy | `filemanager.lua:755-765` (761 `Device.importFile(folder)`); `frontend/device/android/device.lua:105` | ghi | folder đang mở (thường ngoài app dir) | thư mục người dùng chọn | Trung bình | ✅ dùng sẵn A19 + A17 |
| C21 | Lưu bài Wikipedia thành EPUB | `frontend/ui/widget/dictquicklookup.lua:184-190` (`<home>/Wikipedia`), `740-747` (744 `lfs.mkdir`) | ghi | `<home>/Wikipedia/*.epub` | thư mục người dùng chọn | Khó | |
| C22 | Download manager mặc định = home | `frontend/ui/downloadmgr.lua:45` | ghi | `download_dir` hoặc home | thư mục người dùng chọn | Khó | |
| C23 | Shortcuts: `lfs.mkdir(path)` khi tạo shortcut | `frontend/apps/filemanager/filemanagershortcuts.lua:38-76` (73 `lfs.mkdir`) | ghi | path tùy ý | thư mục người dùng chọn | Khó | |

---

## 2. TỔNG HỢP ĐẾM

### 2.1. Theo loại (83 điểm)

| Loại | Số điểm | Danh sách (mã) |
|---|---|---|
| **data người dùng** (`/sdcard/koreader` — shared storage) | **36** | A1,A2,A6,A7,A8 · B1,B3,B4,B5,B6,B7,B9,B10,B11,B12,B13,B14,B15,B16,B20,B22,B23,B25,B26,B27,B30 · C1,C2,C3,C5,C6,C7,C9,C10,C11,C12 |
| **thư mục người dùng chọn** (home sách, Download, `/sdcard/*` ngoài datadir) | **21** | A18,A21,A23,A24 · B17,B18,B19,B21,B24,B28 · C4,C8,C13,C14,C17,C18,C19,C20,C21,C22,C23 |
| **data app** (filesDir / getExternalFilesDir — không cần quyền) | **9** | A3,A4,A5,A9,A17,A22,A25,A29 · B2 |
| **file mở từ app khác** (`content://`, `file://`, intent VIEW) | **6** | A14,A15,A16,A19,A27 · C16 |
| **quyền/kiểm tra** (không đọc/ghi file nhưng quyết định khả năng truy cập) | **7** | A10,A11,A12,A13,A20,A28 · C15 |
| **không truy cập file** (bằng chứng đọc hết file: 0 điểm) | **3** | A26 (TtsHelper) · B8 (tts_android) · B29 (voiceinput RAM) |
| **bridge/cấu hình** | **1** | A30 |
| **Tổng** | **83** | A(30) + B(30) + C(23) |

### 2.2. Theo độ khó SAF (chỉ tính 72 điểm có đọc/ghi file thật)

| Độ khó | Số | Điểm chính |
|---|---|---|
| **Dễ** | **14** | A3,A4,A5,A6,A9,A17,A19,A22,A25,A27,A29 · B3,B7 · C5 |
| **Trung bình** | **36** | A1,A2,A7,A8,A14,A15,C16 · B1,B2,B4,B5,B6,B9,B10,B11,B12,B13,B14,B15,B16,B20,B22,B23,B25,B26,B27,B30 · C2,C3,C6,C7,C9,C10,C11,C12,C20 |
| **Khó** | **22** | A16,A18,A21,A23,A24 · B17,B18,B19,B21,B24,B28 · C1,C4,C8,C13,C14,C17,C18,C19,C21,C22,C23 |

### 2.3. Theo "hạng mục công việc" (phục vụ E2b.2)

| Hạng mục | Điểm | Nhận xét |
|---|---|---|
| Chuyển datadir `/sdcard/koreader` sang app dir | A1,A2,A6,A7,A8 + C1,C2 + B4,B9 (hard-code) | **≈10 điểm**, tập trung — nếu đổi bằng `KO_HOME` thì core sửa 0 dòng |
| Home sách (`/sdcard/ebooks` + duyệt file) | C13,C17,C18,C19,C21,C22,C23, C4 + B17,B18,B19,B21,B24,B28 + A21,A23,A24 | **≈21 điểm, hầu hết "Khó"** — đây là phần lớn rủi ro |
| File nhận từ app khác | A14,A15,A16,A17,A19,A27,C16 | **7 điểm, đã có sẵn 2 pattern SAF** (single picker + copy) |
| Quyền/luồng All-files | A10,A11,A12,A13,A20,A28 | gỡ 1 lần theo flavor, **phải gỡ cả block A12** |
| Data app (giữ nguyên, không cần quyền) | A3,A4,A5,A9,A17,A22,A25,A29,B2 | **9 điểm — không phải lo** |

---

## 3. SƠ BỘ KIẾN TRÚC (3 phương án + 1 phương án đã loại — **CHƯA chốt**, chờ E2b.2)

### P1 — "App Sandbox" (đề xuất sơ bộ: đơn giản nhất, ít code nhất)

- **Data app**: datadir → `getExternalFilesDir()` = `/sdcard/Android/data/<pkg>/files/koreader` — **không cần quyền nào**. Thực hiện bằng cách set env **`KO_HOME`** (`datastorage.lua:19-20` tôn trọng) ở asset `android.lua` lúc bootstrap → **sửa 0 dòng core**. Bắt buộc set TRƯỚC `require("userpatch")` (`reader.lua:25` → `userpatch.lua:32`) — set trong patch là **quá muộn** (patches nằm trong `<datadir>/patches`, muốn tìm patch đã phải load datastorage).
- **Home sách**: vẫn 1 thư mục thật do app quản lý (`…/files/ebooks`) — người dùng **import** sách qua SAF single-picker đã có sẵn (`ActivityExtensions.kt:63` + `UriExtensions.kt:41-52` copy). Không còn duyệt `/sdcard` tự do.
- **File ngoài (mở từ app khác)**: `ACTION_VIEW` `content://` → luôn copy vào app dir (mở rộng logic sẵn có `UriExtensions.kt:99-108` — hiện chỉ copy khi path đoán không đọc được).
- **File người dùng cũ**: máy đã cấp All-files trước đó → migrate tự động được bằng đường dẫn thật; máy cài mới → không đọc được `/sdcard/koreader` → cần hướng dẫn copy tay (hoặc app tự copy lúc còn quyền).
- **Ảnh hưởng FULL/LITE**: **không** — mọi đổi phải gate theo flavor (`android.prop.flavor`, `assets/android.lua:1991`; mẫu gate sẵn: `tts.koplugin/main.lua:56`).
- **Độ khó / rủi ro**: **Trung bình / Thấp** — đụng ~10 điểm; 2 hard-code `tts_piper.lua:28` + `asr.lua:24` phải sửa tay. **Rủi ro UX**: mất thư mục sách "thật", tốn dung lượng vì copy.

### P2 — Data app như P1 + home sách bằng **SAF tree persistable**

- **Data app**: như P1 (`KO_HOME` → app dir).
- **Home sách**: `ACTION_OPEN_DOCUMENT_TREE` 1 lần + `takePersistableUriPermission` → user chọn `/sdcard/ebooks`; **bật `document_metadata_folder="hash"`** (`docsettings.lua:102,124-138`) để sidecar gom về datadir → **bỏ được điểm Khó C4**.
- **Vấn đề nút thắt**: `lfs.dir`/`io.open`/`os.rename` **không hiểu URI** (C17,C18,C19,B18,B21,B24) → phải: copy-on-open từng cuốn vào app dir, hoặc đổi filemanager/scan sang `DocumentFile` (KOReader **không có code sẵn** — xem §5). Syncbox (B18,B21,B24) cũng phải đổi theo.
- **File người dùng cũ**: giữ nguyên tại chỗ, không migrate.
- **Ảnh hưởng FULL/LITE**: không (gate flavor), nhưng patch core (`filemanager*`) là **file chung** → sửa phải runtime-gate, không được đổi hành vi 2 nhánh.
- **Độ khó / rủi ro**: **Cao / Cao** — đụng ~21 điểm, phần lớn "Khó"; lợi ích: giữ được thư mục sách thật + không copy toàn bộ thư viện.

### P3 — Giữ nguyên `/sdcard/koreader` + tree SAF cho `/sdcard` (không migrate)

- **Data app / datadir**: giữ `/sdcard/koreader` (A1, C1 không đổi) — dữ liệu người dùng cũ vẹn toàn 100%.
- **Quyền**: user cấp tree `/sdcard` qua SAF → app có URI đọc/ghi; **không** khai `MANAGE_EXTERNAL_STORAGE`.
- **Vấn đề**: mọi `lfs`/`io`/`os.rename` (83 điểm gần như toàn bộ) vẫn cần **path thật**; SAF tree **không trả path thật** → phải monkey-patch `lfs`+`io`+`os` làm lớp chuyển `path → DocumentFile` (KOReader **không có code này**, xem §5). Khó nhất là `os.rename` (atomic write của B14,B26,B27) và `lfs.dir` (C17).
- **Ảnh hưởng FULL/LITE**: nếu làm đúng kiểu "chỉ elite" thì không đổi nhánh khác — nhưng lớp patch chung ẩn chứa rủi ro hồi quy.
- **Độ khó / rủi ro**: **Rất cao / Rất cao** — nêu để Admin thấy vì sao **không khuyến nghị**.

### P4 — Đã LOẠI: MediaStore cho sách

- MediaStore **không áp dụng cho document** (epub/pdf…) nằm trong `Download` — chỉ áp cho ảnh/âm thanh/video; MediaStore cũng **không trả đường dẫn thật** cho file của app khác → vẫn không dùng được với `lfs`. → **loại** (ghi lại để khỏi phải cân nhắc lại).

---

## 4. RÀNG BUỘC — điểm dùng CHUNG FULL/LITE (không được phá)

| Điểm | Vị trí | Vì sao chung | Quy tắc thay đổi |
|---|---|---|---|
| Datadir | `datastorage.lua:16-50` | core upstream, 3 nhánh dùng chung | **không sửa file**; đổi qua `KO_HOME` set ở `assets/android.lua` **theo flavor** (`android.prop.flavor`, `assets/android.lua:1991`) |
| Bundle deploy | `Assets.kt:48-110` | `extractDeploy` chạy cho mọi flavor | gate theo `MainApp.FLAVOR` (`MainApp.kt:16`; đọc ở `MainActivity.kt:444-446`) |
| Luồng quyền All-files | `MainActivity.kt:152-154,367-376,858-866,878-963` | chạy mọi boot | gate theo flavor; **FULL/LITE giữ nguyên y hệt** (kể cả dialog + block chờ) |
| Lua bundle (patches/plugins/settings) | `deploy/**` → stage 2 nhánh (`deploy/stage-apk.sh:27-31`) | 1 bundle cho FULL/LITE (+elite lấy gốc LITE theo plan E2.2) | mọi thay đổi phải **runtime-gate theo flavor**; mẫu sẵn: `tts.koplugin/main.lua:47-56` (đọc marker), `userpatch.lua:24-26` (gate theo `android.prop.flavor`) |
| Filemanager / docsettings / device.lua core | mục C4,C17-C19 | upstream chung | chỉ được thêm nhánh `if flavor == "elite"`, không đổi hành vi mặc định |
| Manifest quyền | `AndroidManifest.xml:14-25,36` | manifest gốc | elite dùng manifest override riêng (E2.2) — **không** sửa manifest `main` |

**Gate kiểm chứng cho E2b.4**: sau khi code SAF, `verify --full` FULL + LITE phải exit 0 và merged manifest 2 nhánh **không đổi 1 byte** (đã là gate của E2.2, `KEHOACH-ELITE-20261201.md:141-142`).

---

## 5. PHÁT HIỆN ĐÁNG CHÚ Ý (đều kèm bằng chứng)

1. **KOReader upstream KHÔNG có sẵn SAF tree.** Quét toàn repo: `ACTION_OPEN_DOCUMENT` chỉ có **1 chỗ** (`extensions/ActivityExtensions.kt:63`) và chỉ dùng cho single-file import; **không** có `ACTION_OPEN_DOCUMENT_TREE`, `takePersistableUriPermission`, `DocumentFile` ở bất kỳ file `.kt/.java/.lua/.xml` nào (`grep` trên `koreader/` trả 4 kết quả, 3 cái còn lại là `credocument.lua:981-983 getDocumentFileContent` — API của C++ cre, **không liên quan** SAF). → Phương án P2/P3 phải **tự viết** lớp SAF.
2. **`content://` từ app khác ĐÃ được xử lý**, nhưng theo kiểu "đoán path thật" (`UriExtensions.kt:75-108`, đọc `/proc/self/fd` readlink) và **chỉ copy về app dir khi path không đọc được** (`UriExtensions.kt:99-108`). Không có All-files → đoán path sẽ hay fail → nhánh copy (A17) sẽ thành nhánh chính. Pattern copy này **đã hoạt động sẵn** → P1 gần như "mặc định đúng".
3. **⚠️ SHOCK #1 — sidecar ghi cạnh sách.** Mặc định `document_metadata_folder = "doc"` (`docsettings.lua:102`) → mở 1 cuốn epub ở `/sdcard/ebooks` là **ghi** `/sdcard/ebooks/foo.epub.sdr/` (`docsettings.lua:129,140`). Nghĩa là "chỉ đọc" vẫn cần quyền **ghi**. Tin tốt: upstream có sẵn chế độ `"hash"` gom hết về datadir (`docsettings.lua:124-138` + `datastorage.lua:75-77`) — **chưa từng bật**, bật là bỏ được 1 điểm Khó lớn nhất.
4. **⚠️ SHOCK #2 — `KO_HOME` là đòn bẩy gần như miễn phí… nhưng phải set sớm.** `datastorage.lua:19-20` tôn trọng `KO_HOME` → đổi datadir không cần sửa core. NHƯNG `datastorage` bị load lúc `require("userpatch")` (`reader.lua:25` → `userpatch.lua:32`) **trước mọi patch**; mà patch thì lại nằm trong `<datadir>/patches` (`datastorage.lua:79-81`) → **set trong patch là không thể**. Phải set ở asset `assets/android.lua` (bootstrap, trước `reader.lua`) — file này mình đã từng sửa (`android.lua.bak-20261119`).
5. **2 chỗ hard-code `/sdcard/koreader/...` trong Lua**, không qua DataStorage: `tts_piper.lua:28` (TTS_DIR) và `asr.lua:24` (ASR_DIR) → đổi datadir bằng `KO_HOME` **không** tự chúng đổi; phải sửa tay 2 dòng này.
6. **`lfs`/Lua chỉ làm việc với đường dẫn thật** → mọi phương án "SAF tree" đều vướng ở `lfs.dir` (C17), `os.rename` (B14,B26,B27 dùng atomic rename — `draw_store.lua:7-8` ghi rõ "cùng filesystem"), và `partial_md5` đọc file (B18,B21,B24). Đây là lý do P3 khó nhất.
7. **syncbox tự dò 4 đường dẫn hard-code** ngoài datadir: `/sdcard/ebooks`, `/sdcard/Books`, `/sdcard/Download` (`syncbox.koplugin/main.lua:1456-1459`) và còn **đọc lại file sách gốc** để tính md5 từ path lưu trong JSON (`scan.lua:140-151`).
8. **VLC mặc định mở `/storage/emulated/0` → `Download`** (`vlcplayer.koplugin/main.lua:208-211`) và mở bằng `Uri.fromFile` (`VideoPlayerActivity.kt:539`) → **không nhận** `content://tree`; stream http(s) (`VideoPlayerActivity.kt:183`) thì không ảnh hưởng SAF.
9. **Điểm "dễ sống" đã có sẵn**: single-file SAF picker (`ActivityExtensions.kt:60-74`) + copy vào app dir (`UriExtensions.kt:24-58`) + `Device.importFile` (`filemanager.lua:761`) = **import sách vào app dir đã chạy được ngay hôm nay**.
10. **Chi tiết phụ**: `TestActivity` ghi `/sdcard/test.log` (`TestActivity.kt:45`) — elite bỏ TestActivity nên biến mất · `dumpLogcat` ghi `/sdcard/koreader/crash.log` vì `-PprojectName='KOReader'` (`make/android.mk:140` + `MainApp.kt:97`) · FileProvider khai `external-path path="."` = **toàn bộ root external** (`res/xml/provider_paths.xml:2-5`) · patch bị **tắt hoàn toàn trên flavor fdroid** (`userpatch.lua:24-26`) nên gate theo flavor bằng `android.prop.flavor` là cơ chế đã có thật trong upstream.

---

## 6. CÂU HỎI CÒN LẠI CHO E2b.2 (chưa kiểm được trong phiên này)

1. Trên máy thật (Tab8C/A54) đã cấp All-files: `content://` từ Files/Chrome rơi vào nhánh "guess path" hay "copy"? → cần test (§8.5: không phỏng đoán).
2. `home_dir=/sdcard/ebooks` hiện nằm ở **settings của máy** (nhật ký `docs/NHAT-KY-20261121-20261130.md:202` ghi đã chèn vào `1-00-v1-defaults` kiểu *default_only*), **không** còn trong bundle (`deploy/patches/1-00-v1-defaults.lua:78-85` chỉ có 4 key) → cần xác nhận lại settings thật trên máy trước khi chốt di chuyển home.
3. Dung lượng `getExternalFilesDir()` trên Tab8C/A54 còn bao nhiêu (đủ chứa `ebooks` + model tts/asr ~150MB?).

---

*Kết thúc E2b.1 — khảo sát READ-ONLY, chưa code, chưa chọn kiến trúc.*

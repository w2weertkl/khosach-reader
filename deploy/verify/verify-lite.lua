--[[--
Verify giai đoạn STAGE cho APK (3 nhánh FULL / LITE / ELITE) — chạy host, không cần thiết bị.

Khác 6 verify kia: verify kia đọc NGUỒN trong deploy/ (luôn đúng), còn file này đọc
BUNDLE ĐÃ STAGE tại ../koreader/platform/android/deploy-bundle/ — tức là thứ sắp
được đóng vào koreader-deploy.7z. Tự nhận diện nhánh từ marker:

    deploy-version.txt chứa "-elite-" → assert bundle ELITE (E2.2b: = LITE + VLC,
                                        KHÔNG marker .lite — marker V3.0.16-elite-20261203)
    khác nếu chứa "-lite-"            → assert bundle LITE  (mục cắt PHẢI vắng)
    ngược lại                          → assert bundle FULL  (mục cắt PHẢI có)
    thiếu marker                       → FAIL (chạy stage-apk.sh trước)

Chức năng chặn:
  1. LITE "không lite thật"   — model en/zh/vais1000 sót vào bundle → APK to vô ích.
  2. LITE "lite quá"          — espeak/data dict/plugin cần bị cắt nhầm → TTS hỏng,
     mất tab ▶ (tts/ambient), mất từ điển Anh (admin: "cần dict cho en").
  3. FULL bị cắt oan          — bundle chính mất tính năng đang bàn giao.
  4. Stage quên .lite          → Gradle không loại libvlc.so (APK Lite to 20MB).
  5. File người dùng / .wav lọt vào bundle.

Chạy (gộp vào Verify của AGENTS.md, hoặc sau `LITE=1 bash deploy/stage-apk.sh`):
  docker run --rm -v <repo>/deploy:/w -w /w alpine:latest \
    sh -c 'apk add --no-cache lua5.1 >/dev/null && lua5.1 /w/verify/verify-lite.lua'
]]

local passed, failed = 0, 0
local function check(cond, name)
    if cond then
        passed = passed + 1
        print("PASS " .. name)
    else
        failed = failed + 1
        print("FAIL " .. name)
    end
end

local function read_all(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

-- Tìm stage: env KO_STAGE (docker chỉ mount deploy/ → path ngoài container)
-- → ../koreader/... (chạy host từ deploy/) → koreader/... (chạy từ repo root).
local function find_stage()
    -- chú ý: ipairs dừng ở nil → phải append thủ công (không dùng table ctor)
    local cands = {}
    local env = os.getenv("KO_STAGE")
    if env and env ~= "" then cands[#cands + 1] = env end
    cands[#cands + 1] = "../koreader/platform/android/deploy-bundle"
    cands[#cands + 1] = "koreader/platform/android/deploy-bundle"
    for _i, c in ipairs(cands) do
        local f = io.open(c .. "/deploy-version.txt", "rb")
        if f then f:close() return c end
    end
    return cands[1] -- không thấy → để check(0) báo FAIL kèm hướng dẫn
end

local STAGE = find_stage()
local MARKER = STAGE .. "/deploy-version.txt"

local function exists(p)
    local f = io.open(p, "rb")
    if f then f:close() return true end
    return false
end

local function dir_count(p)
    -- đếm file con (không đệ quy) bằng find — busybox có trong alpine
    local h = io.popen('find "' .. p .. '" -maxdepth 1 -type f 2>/dev/null | wc -l')
    if not h then return -1 end
    local n = tonumber(h:read("*l"))
    h:close()
    return n or -1
end

local function total_files(p)
    local h = io.popen('find "' .. p .. '" -type f 2>/dev/null | wc -l')
    if not h then return -1 end
    local n = tonumber(h:read("*l"))
    h:close()
    return n or -1
end

local function size_mb(p)
    local h = io.popen('du -sm "' .. p .. '" 2>/dev/null')
    if not h then return -1 end
    local line = h:read("*l")
    h:close()
    if not line then return -1 end
    return tonumber(line:match("^(%d+)")) or -1
end

--------------------------------------------------------------------------------
-- 0. Stage phải tồn tại + đọc marker
--------------------------------------------------------------------------------
local marker = read_all(MARKER)
check(marker ~= nil, "0: có " .. MARKER .. " (chạy stage-apk.sh trước)")
if not marker then
    print(string.format("VERIFY_LITE: passed=%d failed=%d", passed, failed))
    os.exit(1)
end
marker = (marker:gsub("%s+$", ""))

local IS_ELITE = marker:find("-elite-", 1, true) ~= nil
local IS_LITE = (not IS_ELITE) and marker:find("-lite-", 1, true) ~= nil
local BRANCH = IS_ELITE and "ELITE" or (IS_LITE and "LITE" or "FULL")
print("Nhánh detect: " .. BRANCH .. "  (marker=" .. marker .. ")")

--------------------------------------------------------------------------------
-- 1. Chạy được ở cả 2 nhánh
--------------------------------------------------------------------------------
check(dir_count(STAGE) > 0, "1: stage có file")
check(read_all(STAGE .. "/settings.reader.lua") ~= nil, "1: có settings.reader.lua")
check(read_all(STAGE .. "/settings/cloudstorage.lua") ~= nil, "1: có settings/cloudstorage.lua")
check(read_all(STAGE .. "/settings/filemanager_menu_order.lua") ~= nil, "1: có filemanager_menu_order")
check(read_all(STAGE .. "/settings/reader_menu_order.lua") ~= nil, "1: có reader_menu_order")
-- FIX-02 (19/12): tab ▶ thư viện phải có mục bút (trước đây chỉ reader có).
check((read_all(STAGE .. "/settings/filemanager_menu_order.lua") or ""):find("viettrang_quick", 1, true) ~= nil,
    "1: filemanager_menu_order có viettrang_quick (FIX-02, tab ▶ thư viện)")
-- FIX-04 (19/12): SVG nút xoay — IconWidget tìm trong datadir/icons.
check(read_all(STAGE .. "/icons/rotate.svg") ~= nil, "1: có icons/rotate.svg (FIX-04 nút xoay)")
check(read_all(STAGE .. "/logo.png") ~= nil, "1: có logo.png")
check(dir_count(STAGE .. "/fonts") >= 7, "1: fonts >= 7 (got=" .. dir_count(STAGE .. "/fonts") .. ")")
check(dir_count(STAGE .. "/icons") >= 9, "1: icons >= 9 (got=" .. dir_count(STAGE .. "/icons") .. ")")
check(dir_count(STAGE .. "/patches") >= 15, "1: patches >= 15 (got=" .. dir_count(STAGE .. "/patches") .. ")")
check(read_all(STAGE .. "/patches/1-00-v1-defaults.lua") ~= nil, "1: có patch 1-00-v1-defaults")
check(read_all(STAGE .. "/patches/1-01-plugin-dedupe.lua") ~= nil, "1: có patch 1-01-plugin-dedupe")
check(read_all(STAGE .. "/patches/1-02-bootstrap-dirs.lua") ~= nil,
    "CÓ patch 1-02-bootstrap-dirs.lua (E5.5 skeleton)")
check(read_all(STAGE .. "/patches/2-10-qsl-panels.lua") ~= nil,
    "CÓ patch 2-10-qsl-panels.lua (QSL slot platform API v1)")
check(read_all(STAGE .. "/patches/2-11-qsl-view.lua") ~= nil,
    "CÓ patch 2-11-qsl-view.lua (QSL màn xem Quản lý sách)")
-- QSL1: gói mô-đun TRONG bundle (cả 3 nhánh) — Lịch chạy 100% qua ctx API.
check(read_all(STAGE .. "/panels/lich/manifest.lua") ~= nil,
    "CÓ panels/lich/manifest.lua (QSL Lịch)")
check(read_all(STAGE .. "/panels/lich/main.lua") ~= nil,
    "CÓ panels/lich/main.lua (QSL Lịch)")
check(read_all(STAGE .. "/panels/lich/assets/icons/cal-40-light.png") ~= nil,
    "CÓ panels/lich/assets/icons/cal-40-light.png (icon modern)")

-- 7 plugin của dự án (đều phải có ở CẢ 2 nhánh — VLC là nhánh FULL)
for _i, name in ipairs({ "my_ai", "tts", "writenote", "ambientsound", "viettrang",
                         "voiceinput", "syncbox" }) do
    check(read_all(STAGE .. "/plugins/" .. name .. ".koplugin/main.lua") ~= nil,
        "1: plugin " .. name .. " có main.lua")
end

-- Model STT offline (voiceinput — cả 2 nhánh, plan koreader-voice-input-viet §2.5)
check(read_all(STAGE .. "/data/asr/encoder.int8.onnx") ~= nil,
    "ASR: encoder.int8.onnx đóng gói")
check(read_all(STAGE .. "/data/asr/decoder.onnx") ~= nil, "ASR: decoder.onnx")
check(read_all(STAGE .. "/data/asr/joiner.int8.onnx") ~= nil, "ASR: joiner.int8.onnx")
check(read_all(STAGE .. "/data/asr/tokens.txt") ~= nil, "ASR: tokens.txt")
check(read_all(STAGE .. "/data/asr/CREDITS.md") ~= nil,
    "ASR: CREDITS.md (bắt buộc CC BY-NC-ND)")

-- TTS: model csa + espeak + CREDITS — BẮT BUỘC ở cả 2 nhánh
check(read_all(STAGE .. "/data/tts/vi/vi_VN-csa-voice-piper-v3-medium.onnx") ~= nil,
    "TTS: model vi csa đóng gói")
check(read_all(STAGE .. "/data/tts/vi/vi_VN-csa-voice-piper-v3-medium.onnx.json") ~= nil,
    "TTS: json model csa (metadata 5 speaker)")
check(read_all(STAGE .. "/data/tts/vi/tokens-csa.txt") ~= nil, "TTS: tokens-csa.txt")
check(read_all(STAGE .. "/data/tts/CREDITS.md") ~= nil, "TTS: CREDITS.md")
-- ESPEAK BẮT BUỘC: tts_piper.lua:123 data_dir + :187-191 chặn missing_espeak_data
check(read_all(STAGE .. "/data/tts/espeak-ng-data/phondata") ~= nil,
    "TTS: espeak-ng-data/phondata (thiếu → TTS vi KHÔNG mở được)")
check(read_all(STAGE .. "/data/tts/espeak-ng-data/en_dict") ~= nil,
    "TTS: espeak-ng-data/en_dict (tts_piper.lua:190)")

-- Dict: admin chốt "cần dict cho en không xoá" → có ở CẢ 2 nhánh
check(dir_count(STAGE .. "/data/dict") >= 6, "DICT: >= 6 file (got=" .. dir_count(STAGE .. "/data/dict") .. ")")
check(read_all(STAGE .. "/data/dict/en_vi.ifo") ~= nil, "DICT: en_vi.ifo (Anh–Việt)")
check(read_all(STAGE .. "/data/dict/star_vietanh.ifo") ~= nil, "DICT: star_vietanh.ifo (Việt–Anh)")

-- Ambient: admin chốt "âm thanh nền … nhẹ nên giữ lại" → có ở CẢ 2 nhánh
check(dir_count(STAGE .. "/data/ambient") >= 6, "AMBIENT: >= 6 file (5 OGG + CREDITS)")
check(read_all(STAGE .. "/data/ambient/CREDITS.md") ~= nil, "AMBIENT: CREDITS.md (bắt buộc CC-BY)")

--------------------------------------------------------------------------------
-- 2. AN TOÀN (cả 2 nhánh)
--------------------------------------------------------------------------------
local h = io.popen('find "' .. STAGE .. '" -name "*.wav" 2>/dev/null | head -1')
local wav = h and h:read("*l") or nil
if h then h:close() end
check(wav == nil or wav == "", "SAFETY: không có file .wav sinh tạm trong bundle")

h = io.popen('find "' .. STAGE .. '" \\( -name "settings.lua" -o -name "prompts_user.lua" \\) 2>/dev/null | head -1')
local ud = h and h:read("*l") or nil
if h then h:close() end
check(ud == nil or ud == "", "SAFETY: không có file user-data trong bundle")

--------------------------------------------------------------------------------
-- 3. PHÂN NHÁNH
--------------------------------------------------------------------------------
local lite_marker = read_all(STAGE .. "/.lite")
local has_lite_flag = lite_marker ~= nil

if IS_ELITE then
    -- ===== BUNDLE ELITE (bản lên Google Play — E2.2b) =====
    -- Nội dung = LITE, KHÔNG VLC (user chốt cắt toàn bộ VLC khỏi ELITE 07/12 —
    -- VLC chỉ còn ở FULL): có marker .lite như LITE (→ Gradle strip libvlc.so).
    check(marker == "V3.0.78-elite-fix20261219b",
        "ELITE: marker đúng V3.0.78-elite-fix20261219b (got=" .. marker .. ")")
    check(has_lite_flag, "ELITE: CÓ marker .lite (strip libvlc.so, không còn VLC)")
    -- E2b.3b: patch SAF tree home sách — CHỈ nhánh elite có (FULL/LITE không stage).
    check(read_all(STAGE .. "/patches/2-05-elite-saf.lua") ~= nil,
        "ELITE: CÓ patch 2-05-elite-saf.lua (SAF tree home sách)")
    -- E6c: shortcut "AI Học Tập" — CHỈ nhánh elite có.
    check(read_all(STAGE .. "/patches/2-07-ai-study-menu.lua") ~= nil,
        "ELITE: CÓ patch 2-07-ai-study-menu.lua (shortcut AI Học Tập)")

    -- FIX-03 (19/12): ELITE GIỮ en/zh (Piper cho cụm ngoại ngữ chạm-đọc);
    -- chỉ vais1000 vẫn cắt (y hệt LITE mục đó).
    check(dir_count(STAGE .. "/data/tts/en") > 0, "ELITE: CÓ data/tts/en (FIX-03, 75MB)")
    check(dir_count(STAGE .. "/data/tts/zh") > 0, "ELITE: CÓ data/tts/zh (FIX-03, 63MB)")
    check(not exists(STAGE .. "/data/tts/vi/vi_VN-vais1000-medium.onnx"),
        "ELITE: CẮT vi/vais1000 (61MB)")
    check(not exists(STAGE .. "/data/tts/vi/vi_VN-vais1000-medium.onnx.json"),
        "ELITE: CẮT json vais1000")

    -- CẮT (giống LITE — user chốt cắt toàn bộ VLC khỏi ELITE 07/12):
    check(not exists(STAGE .. "/plugins/vlcplayer.koplugin"),
        "ELITE: CẮT plugin vlcplayer (chỉ còn ở FULL)")

    -- GIỮ PHẢI CÓ (giống nhánh LITE — cắt nhầm là hỏng TTS / mất tab ▶ / mất dict)
    check(read_all(STAGE .. "/data/tts/vi/vi_VN-csa-voice-piper-v3-medium.onnx") ~= nil,
        "ELITE: GIỮ model csa (TTS)")
    check(read_all(STAGE .. "/data/tts/espeak-ng-data/phondata") ~= nil,
        "ELITE: GIỮ espeak-ng-data (TTS vi bắt buộc)")
    check(read_all(STAGE .. "/data/dict/en_vi.ifo") ~= nil, "ELITE: GIỮ dict Anh (admin yêu cầu)")
    check(read_all(STAGE .. "/data/ambient/CREDITS.md") ~= nil, "ELITE: GIỮ ambient")
    check(read_all(STAGE .. "/plugins/ambientsound.koplugin/main.lua") ~= nil,
        "ELITE: GIỮ plugin ambientsound (tab ▶)")
    check(read_all(STAGE .. "/plugins/tts.koplugin/main.lua") ~= nil,
        "ELITE: GIỮ plugin tts (tab ▶)")
    check(read_all(STAGE .. "/plugins/tts.koplugin/tts_fgs.lua") ~= nil,
        "ELITE: CÓ tts_fgs.lua (FGS giữ đọc nền, việc #3)")
    check(read_all(STAGE .. "/plugins/viettrang.koplugin/main.lua") ~= nil,
        "ELITE: GIỮ plugin viettrang (nút viết)")

    -- Size: FIX-03 thêm en (75M) + zh (63M) vào ngân sách cũ ~151M → ~289M
    -- (vẫn dưới ngưỡng Play 500MB; chặn quên cắt vais1000/VLC sót vào).
    local mb = size_mb(STAGE)
    check(mb > 260 and mb <= 300,
        "ELITE: size stage 260M..300M (got=" .. mb .. "M, full=349M)")
    -- elite cũ 498 + 12 file en/zh (4+8) + icons/rotate.svg = 511.
    -- Thực đo: ELITE 511 / LITE 497 / FULL 512 (xem từng nhánh).
    local nf = total_files(STAGE)
    check(nf == 511,
        "ELITE: đúng 511 file (got=" .. nf .. ", lite=497, full=512)")

elseif IS_LITE then
    -- ===== BUNDLE LITE =====
    check(marker == "V2.0.118-lite-fix20261219b",
        "LITE: marker đúng V2.0.118-lite-fix20261219b (got=" .. marker .. ")")
    check(has_lite_flag, "LITE: có marker .lite (android.mk cần để bật -Plite=true)")

    -- MỤC CẮT PHẢI VẮNG
    check(not exists(STAGE .. "/data/tts/en"), "LITE: CẮT data/tts/en (75MB)")
    check(not exists(STAGE .. "/data/tts/zh"), "LITE: CẮT data/tts/zh (63MB)")
    check(not exists(STAGE .. "/data/tts/vi/vi_VN-vais1000-medium.onnx"),
        "LITE: CẮT vi/vais1000 (61MB)")
    check(not exists(STAGE .. "/data/tts/vi/vi_VN-vais1000-medium.onnx.json"),
        "LITE: CẮT json vais1000")
    check(not exists(STAGE .. "/plugins/vlcplayer.koplugin"), "LITE: CẮT plugin vlcplayer")
    -- E2b.3b: patch SAF chỉ được stage vào nhánh ELITE.
    check(not exists(STAGE .. "/patches/2-05-elite-saf.lua"),
        "LITE: KHÔNG có patch 2-05-elite-saf.lua (chỉ elite)")
    check(not exists(STAGE .. "/patches/2-07-ai-study-menu.lua"),
        "LITE: KHÔNG có patch 2-07-ai-study-menu.lua (chỉ elite)")

    -- GIỮ PHẢI CÓ (bẫy đã cảnh báo: cắt nhầm là hỏng TTS / mất tab ▶)
    check(read_all(STAGE .. "/data/tts/vi/vi_VN-csa-voice-piper-v3-medium.onnx") ~= nil,
        "LITE: GIỮ model csa (TTS)")
    check(read_all(STAGE .. "/data/tts/espeak-ng-data/phondata") ~= nil,
        "LITE: GIỮ espeak-ng-data (TTS vi bắt buộc)")
    check(read_all(STAGE .. "/data/dict/en_vi.ifo") ~= nil, "LITE: GIỮ dict Anh (admin yêu cầu)")
    check(read_all(STAGE .. "/data/ambient/CREDITS.md") ~= nil, "LITE: GIỮ ambient")
    check(read_all(STAGE .. "/plugins/ambientsound.koplugin/main.lua") ~= nil,
        "LITE: GIỮ plugin ambientsound (tab ▶)")
    check(read_all(STAGE .. "/plugins/tts.koplugin/main.lua") ~= nil,
        "LITE: GIỮ plugin tts (tab ▶)")
    check(read_all(STAGE .. "/plugins/tts.koplugin/tts_fgs.lua") ~= nil,
        "LITE: CÓ tts_fgs.lua (no-op, việc #3)")
    check(read_all(STAGE .. "/plugins/viettrang.koplugin/main.lua") ~= nil,
        "LITE: GIỮ plugin viettrang (nút viết)")

    -- Budget: stage LITE đo thật 119M + ~32M model STT = ~151M (full 349M)
    -- — chặn quên cắt. (Rev.2 plan: nâng từ 125M → 160M.)
    local mb = size_mb(STAGE)
    check(mb > 0 and mb <= 160,
        "LITE: size stage <= 160M (got=" .. mb .. "M, full=349M)")
    -- LITE cũ 496 + icons/rotate.svg (FIX-04) = 497.
    local nf = total_files(STAGE)
    check(nf == 497,
        "LITE: đúng 497 file (got=" .. nf .. ", full=512)")

else
    -- ===== BUNDLE FULL (bản chính) =====
    check(not has_lite_flag, "FULL: KHÔNG có marker .lite")
    check(marker:find("-lite-", 1, true) == nil, "FULL: marker không chứa -lite-")
    -- E2b.3b: patch SAF chỉ được stage vào nhánh ELITE.
    check(not exists(STAGE .. "/patches/2-05-elite-saf.lua"),
        "FULL: KHÔNG có patch 2-05-elite-saf.lua (chỉ elite)")
    check(not exists(STAGE .. "/patches/2-07-ai-study-menu.lua"),
        "FULL: KHÔNG có patch 2-07-ai-study-menu.lua (chỉ elite)")
    -- Marker bám bản bàn giao hiện hành (đổi mỗi lần xuất APK FULL).
    -- 2026-11-20: V1.3.27-syncbox (plugin syncbox 7 file — marker PHẢI đổi
    -- để máy cũ extract lại bundle).
    check(marker == "V1.3.143-fix20261219b",
        "FULL: marker đúng V1.3.143-fix20261219b (got=" .. marker .. ")")

    -- FULL PHẢI ĐỦ (chặn bị cắt oan)
    check(dir_count(STAGE .. "/data/tts/en") > 0, "FULL: có data/tts/en")
    check(dir_count(STAGE .. "/data/tts/zh") > 0, "FULL: có data/tts/zh")
    check(read_all(STAGE .. "/data/tts/vi/vi_VN-vais1000-medium.onnx") ~= nil,
        "FULL: có vi/vais1000 (fallback cũ)")
    check(read_all(STAGE .. "/plugins/vlcplayer.koplugin/main.lua") ~= nil,
        "FULL: có plugin vlcplayer (tab ▶)")

    local mb = size_mb(STAGE)
    check(mb >= 250, "FULL: size stage >= 250M (got=" .. mb .. "M)")
    local nf = total_files(STAGE)
    check(nf == 512, "FULL: đúng 512 file (got=" .. nf .. ")")  -- 511 cũ + icons/rotate.svg (FIX-04)
end

--------------------------------------------------------------------------------
print(string.format("VERIFY_LITE: nhánh=%s passed=%d failed=%d",
    BRANCH, passed, failed))
if failed == 0 then
    print(BRANCH .. "_VERIFY_OK")
    os.exit(0)
end
os.exit(1)

--[[--
Verify logic ép mặc định V1 (patch 1-00-v1-defaults) — chạy host bằng lua5.1.

Chạy file patch THẬT với stub datastorage → trỏ vào settings.reader.lua mẫu
trong thư mục tạm, rồi assert nội dung file sau khi patch chạy:
  - máy-cũ (thiếu key)          → language/system_fonts/plugins được CHÈN
  - language = "en"/["language"]="th" → bị ÉP về "vi"
  - plugins_disable_external = true   → ÉP false
  - chạy lần2                   → idempotent (không đổi gì)
  - key chứa language (ocr_language) → KHÔNG bị sửa nhầm
  - file chưa tồn tại            → tạo minimal với đủ3 key

Chạy:
  docker run --rm -v <deploy>:/w -w /w alpine:latest \
    sh -c 'apk add --no-cache lua5.1 >/dev/null && lua5.1 /w/verify/verify-v1defaults.lua'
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

-- Thư mục tạm chứa settings.reader.lua "giả"
local TMP = os.getenv("TMPDIR") or "/tmp"
local DIR = TMP .. "/v1defaults-test"
os.execute("rm -rf " .. DIR)
os.execute("mkdir -p " .. DIR)
local SETTINGS = DIR .. "/settings.reader.lua"

-- Stub trước khi dofile patch
local LOGS = {}
package.preload["logger"] = function()
    return {
        info = function(...) table.insert(LOGS, "info:" .. table.concat({...}, " ")) end,
        warn = function(...) table.insert(LOGS, "warn:" .. table.concat({...}, " ")) end,
    }
end
package.preload["datastorage"] = function()
    return { getDataDir = function() return DIR end }
end

local PATCH = "patches/1-00-v1-defaults.lua"

local function write_settings(content)
    local f = io.open(SETTINGS, "wb")
    f:write(content)
    f:close()
end
local function read_settings()
    local f = io.open(SETTINGS, "rb")
    local c = f:read("*a")
    f:close()
    return c
end
local function run_patch()
    LOGS = {}
    dofile(PATCH)
    return table.concat(LOGS, "\n")
end

--------------------------------------------------------------------------------
--1. File kiểu máy-cũ (không có3 key) → CHÈN đủ3 key, giữ nguyên key khác
--------------------------------------------------------------------------------
write_settings([[
return {
    ["auto_save_settings_interval_minutes"] = 15,
    ocr_language = "en",
}
]])
local log = run_patch()
local c = read_settings()
check(c:find('language = "vi"', 1, true) ~= nil, "máy-cũ: language=vi được chèn")
check(c:find("system_fonts = true", 1, true) ~= nil, "máy-cũ: system_fonts=true được chèn")
check(c:find("plugins_disable_external = false", 1, true) ~= nil,
    "máy-cũ: plugins_disable_external=false được chèn")
check(c:find("android_screen_timeout = -1", 1, true) ~= nil,
    "máy-cũ: android_screen_timeout=-1 (Giữ màn hình bật) được chèn")
check(select(2, c:gsub("android_screen_timeout", "")) == 1,
    "máy-cũ: key android_screen_timeout chỉ xuất hiện1 lần (không trùng)")
check(c:find('ocr_language = "en"', 1, true) ~= nil, "máy-cũ: ocr_language không bị sửa nhầm")
check(c:find('"auto_save_settings_interval_minutes"] = 15', 1, true) ~= nil,
    "máy-cũ: key khác giữ nguyên")
check(log:find("v1-defaults: settings updated", 1, true) ~= nil, "máy-cũ: có log cập nhật")

--------------------------------------------------------------------------------
--1b. Máy ĐÃ đặt timeout khác (180000ms) → ÉP về -1 (Giữ màn hình bật)
--------------------------------------------------------------------------------
write_settings([[
return {
    android_screen_timeout = 180000,
}
]])
run_patch()
local c_timeout = read_settings()
check(c_timeout:find("android_screen_timeout = -1", 1, true) ~= nil,
    "timeout-cũ: 180000 ÉP về -1 (Giữ màn hình bật)")
check(select(2, c_timeout:gsub("android_screen_timeout", "")) == 1,
    "timeout-cũ: không trùng key sau khi ÉP")

--------------------------------------------------------------------------------
--2. Idempotent — chạy lần2: không đổi gì
--------------------------------------------------------------------------------
local c1 = read_settings()
run_patch()
local c2 = read_settings()
check(c1 == c2, "idempotent: lần2 không đổi nội dung")

--------------------------------------------------------------------------------
--3. language đang sai ("en" / ["language"]="th") → ÉP về "vi"
--------------------------------------------------------------------------------
write_settings([[
return {
    ["language"] = "th",
    plugins_disable_external = true,
}
]])
run_patch()
c = read_settings()
check(c:find('["language"] = "vi"', 1, true) ~= nil, 'format ["key"]: language ÉP về "vi"')
check(c:find("plugins_disable_external = false", 1, true) ~= nil,
    "plugins_disable_external=true ÉP về false")

write_settings('return {\n    language = "en",\n}\n')
run_patch()
c = read_settings()
check(c:find('language = "vi"', 1, true) ~= nil, 'format bare: language "en" ÉP về "vi"')
check(not c:find('language = "en"', 1, true) ~= nil, "không còn language = en")

--------------------------------------------------------------------------------
--4. File chưa tồn tại → tạo minimal đủ3 key
--------------------------------------------------------------------------------
os.remove(SETTINGS)
run_patch()
c = read_settings()
check(c ~= nil, "file chưa có: được tạo")
check(c:find('language = "vi"', 1, true) ~= nil, "file mới: có language=vi")
check(c:find("plugins_disable_external = false", 1, true) ~= nil,
    "file mới: có plugins_disable_external=false")

--------------------------------------------------------------------------------
--5. Patch chống plugin trùng (1-01-plugin-dedupe) — bắt buộc có
--   Bối cảnh 2026-11-13: APK giải nén koreader-deploy.7z vào filesDir (CWD);
--   PluginLoader quét "plugins" (CWD) + datadir → bản CŨ trong CWD load SAU,
--   đè bản mới trong /sdcard (log: registered to main menu 2 lần). Patch xoá
--   bản CWD khi bản datadir tồn tại.
--------------------------------------------------------------------------------
do
    local f = io.open("patches/1-01-plugin-dedupe.lua", "rb")
    local dsrc = f and f:read("*a") or nil
    if f then f:close() end
    check(dsrc ~= nil, "dedupe: có patches/1-01-plugin-dedupe.lua")
    dsrc = dsrc or ""
    check(dsrc:find("currentdir", 1, true) ~= nil,
        "dedupe: dùng lfs.currentdir (CWD = filesDir)")
    check(dsrc:find("exists(rel) and exists(abs)", 1, true) ~= nil,
        "dedupe: CHỈ xoá khi bản datadir tồn tại")
    check(dsrc:find("rm_rf", 1, true) ~= nil,
        "dedupe: xoá đệ quy (rm_rf)")
    local n = 0
    for _i, name in ipairs({ "my_ai", "vlcplayer", "ambientsound", "tts", "writenote",
                             "syncbox", "voiceinput", "viettrang" }) do
        if dsrc:find('"' .. name .. '"', 1, true) then n = n + 1 end
    end
    check(n >= 8, "dedupe: có đủ 8 plugin dự án (got=" .. n .. ")")
    check(dsrc:find("prompts_user", 1, true) ~= nil,
        "dedupe: cứu dữ liệu người dùng trước khi xoá")
end

--------------------------------------------------------------------------------

print(string.format("V1DEFAULTS_VERIFY: passed=%d failed=%d", passed, failed))
if failed == 0 then
    print("V1DEFAULTS_VERIFY_OK")
    os.exit(0)
end
os.exit(1)

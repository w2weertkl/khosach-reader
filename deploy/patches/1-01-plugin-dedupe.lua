--[[--
    V1 — chống plugin TRÙNG do bản copy cũ trong app-private filesDir.

    NGUYÊN NHÂN (chốt 2026-11-13 bằng log máy thật):
    - APK có `assets/module/koreader-deploy.7z`; `Assets.bootstrap()` giải nén MỌI
      file .7z trong assets/module vào `filesDir` (thư mục làm việc) mỗi khi
      revision KOReader đổi → sinh `filesDir/plugins/<plugin>.koplugin` = bản CŨ.
    - `Assets.extractDeploy()` copy cùng bundle đó sang `/sdcard/koreader` (datadir)
      mỗi khi marker deploy đổi → bản MỚI.
    - `PluginLoader:_discover()` quét CẢ `plugins` (CWD = filesDir) LẪN
      `<datadir>/plugins/`; `sortProvidersFirst` sort theo path →
      `/storage/...` đứng TRƯỚC, `plugins/...` đứng SAU → bản CŨ load SAU,
      ghi đè `ui.tts`/`ui.my_ai`... (log cũ: "registered to main menu" 2 lần).
    - Vì vậy sửa file trên /sdcard KHÔNG có tác dụng: code đang chạy là bản CWD.
      (Đo thật 2026-11-13: tts CWD 33841 B vs DATA 34181 B — khác nhau.)

    FIX: chạy priority "1" (TRƯỚC khi plugin load) → xoá bản CWD của 4 plugin
    của dự án, CHỈ KHI bản datadir tồn tại (bản datadir là bản được cập nhật).
    - Không đụng plugin built-in (chúng chỉ có trong CWD).
    - File dữ liệu người dùng (settings.lua / prompts_user.lua) nếu lỡ có trong
      CWD mà datadir chưa có → copy sang datadir trước khi xoá.
    - Idempotent, chạy mỗi boot; nếu bootstrap tạo lại (core update) thì boot sau
      dọn tiếp.
]]

local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local ok_ds, DataStorage = pcall(require, "datastorage")
if not ok_ds or not DataStorage then
    logger.warn("v1-dedupe: cannot require datastorage — skip")
    return
end
local datadir = DataStorage:getDataDir()
local cwd = lfs.currentdir()

local function exists(p)
    return lfs.attributes(p, "mode") ~= nil
end

local function read_all(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function write_all(p, data)
    local f = io.open(p, "wb")
    if not f then return false end
    f:write(data)
    f:close()
    return true
end

-- xoá đệ quy (lfs không có rm -rf)
local function rm_rf(path)
    local mode = lfs.attributes(path, "mode")
    if not mode then return true end
    if mode == "directory" then
        for entry in lfs.dir(path) do
            if entry ~= "." and entry ~= ".." then
                rm_rf(path .. "/" .. entry)
            end
        end
        return lfs.rmdir(path)
    end
    return os.remove(path)
end

-- CWD trùng datadir (desktop: chạy từ chính datadir) → không có bản trùng
if cwd == datadir then
    return
end

local USER_DATA = { "settings.lua", "prompts_user.lua" }
-- 2026-11-26: THÊM syncbox + voiceinput + viettrang — thiếu chúng thì bản CŨ trong
-- filesDir (bootstrap) vẫn đè bản mới trong /sdcard → sửa plugin "không có tác dụng"
-- (ca thật: Samsung chạy syncbox cũ → "Gửi Trang tổng" chỉ đi ghi chú).
local PLUGINS = { "my_ai", "vlcplayer", "ambientsound", "tts", "writenote",
                  "syncbox", "voiceinput", "viettrang" }
local removed = 0

for _i, name in ipairs(PLUGINS) do
    local rel = "plugins/" .. name .. ".koplugin"
    local abs = datadir .. "/plugins/" .. name .. ".koplugin"
    if exists(rel) and exists(abs) then
        -- cứu dữ liệu người dùng nếu datadir chưa có
        for _j, fname in ipairs(USER_DATA) do
            local src = rel .. "/" .. fname
            local dst = abs .. "/" .. fname
            if exists(src) and not exists(dst) then
                local data = read_all(src)
                if data and write_all(dst, data) then
                    logger.info("v1-dedupe: rescued " .. name .. "/" .. fname .. " → datadir")
                end
            end
        end
        local before = lfs.attributes(rel .. "/main.lua", "size")
        local ok, err = pcall(rm_rf, rel)
        if ok then
            removed = removed + 1
            logger.info("v1-dedupe: removed stale CWD copy " .. rel
                .. " (size=" .. tostring(before) .. " B) — dùng bản datadir")
        else
            logger.warn("v1-dedupe: cannot remove " .. rel .. ": " .. tostring(err))
        end
    end
end

if removed > 0 then
    logger.info("v1-dedupe: cleaned " .. removed .. " plugin copy (CWD=" .. cwd .. ")")
end

-- NOVLC (07/12, ca thật Tab8C: bundle ELITE đã cắt vlcplayer nhưng bootstrap
-- chỉ copy đè, KHÔNG xoá file cũ → thư mục sót vẫn load, menu VLC chết
-- mà tap vào lỗi). Xoá hẳn khỏi CWD + datadir khi marker bundle hiện tại
-- chứa "novlc" (FULL/LITE không chứa → không đụng). Quy ước: mọi marker ELITE
-- từ nay giữ hậu tố -novlc- để lượt update sau vẫn dọn.
do
    local marker = read_all(datadir .. "/deploy-version.txt") or ""
    if marker:find("novlc", 1, true) then
        for _, base in ipairs({ "plugins/vlcplayer.koplugin",
                datadir .. "/plugins/vlcplayer.koplugin" }) do
            if exists(base) then
                local ok, err = pcall(rm_rf, base)
                if ok then
                    logger.info("v1-dedupe: gỡ plugin vlc sót (novlc): " .. base)
                else
                    logger.warn("v1-dedupe: không gỡ được " .. base .. ": "
                        .. tostring(err))
                end
            end
        end
    end
end

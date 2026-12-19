--[[--
Plugin ambientsound — "Âm thanh trí tuệ" (V2), nằm trong tab "Chức năng"
(icon PLAY) cùng plugin vlcplayer.

Chức năng: 5 âm thanh ambient offline (mưa/rừng/biển/suối/lò sưởi), mixer
(phát nhiều âm cùng lúc), play/pause theo từng âm, loop (ngay trong MediaPlayer),
âm lượng chung, hẹn giờ ngủ (sleep timer), lưu/tải cấu hình (preset).

Backend: `jniplayer.lua` → android.media.MediaPlayer qua JNI (KHÔNG Activity,
KHÔNG build APK, KHÔNG Internet). Audio tiếp tục khi chuyển trang / đóng menu
vì không có Activity nào can dự.

@module ambientsound
--]]

local ButtonDialog = require("ui/widget/buttondialog")
local DataStorage = require("datastorage")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local JNIPlayer = require("jniplayer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local template = require("ffi/util").template
local _ = require("gettext")

local SOUND_DIR = DataStorage:getDataDir() .. "/data/ambient/"
local PRESETS_FILE = DataStorage:getDataDir() .. "/data/ambient_presets.lua"
local CREDITS_FILE = DataStorage:getDataDir() .. "/data/ambient/CREDITS.md"
local MAX_PRESETS = 8
local DEFAULT_MASTER = 0.7

-- Catalog âm thanh (bản mặc định — file cùng tên trong data/ambient/ bị thay thì
-- dùng bản thay). gain = bù to/nghe, volume thật = gain * master (clamp ≤ 1).
local CATALOG = {
    { id = "rain",   file = "rain.ogg",   label = "Mưa",     gain = 0.7 },
    { id = "forest", file = "forest.ogg", label = "Rừng",    gain = 0.6 },
    { id = "sea",    file = "sea.ogg",    label = "Biển",    gain = 0.85 },
    { id = "stream", file = "stream.ogg", label = "Suối",    gain = 1.0 },
    { id = "fire",   file = "fire.ogg",   label = "Lò sưởi", gain = 1.0 },
}
local KNOWN_FILES = {}
for _, s in ipairs(CATALOG) do
    KNOWN_FILES[s.file] = true
end

-- File .ogg người dùng tự bỏ vào data/ambient/ (ngoài catalog) → hiện thêm ở panel.
local extras = {}          -- { {id, file, label, gain} }
local SOUND_BY_ID = {}     -- index lại sau mỗi lần quét

local function rebuild_index()
    SOUND_BY_ID = {}
    for _, s in ipairs(CATALOG) do
        SOUND_BY_ID[s.id] = s
    end
    for _, s in ipairs(extras) do
        SOUND_BY_ID[s.id] = s
    end
end
rebuild_index()

local function all_sounds()
    local t = {}
    for _, s in ipairs(CATALOG) do t[#t + 1] = s end
    for _, s in ipairs(extras) do t[#t + 1] = s end
    return t
end

-- Quét thư mục âm thanh (mọi lần mở panel → file mới/thay được nhận ngay).
-- BÀI HỌC MÁY THẬT: lfs.dir trả (iterator, dir_obj) — generic for cần CẢ 2
-- (thiếu dir_obj → crash "directory metatable expected, got nil"). Giữ cả 2 +
-- bọc pcall để mọi lỗi dir không được giết app.
local function scan_extras()
    extras = {}
    local ok, iter, dir_obj = pcall(lfs.dir, SOUND_DIR)
    if ok and type(iter) == "function" then
        local ok2, err2 = pcall(function()
            for name in iter, dir_obj do
                if type(name) == "string" and name:lower():match("%.ogg$")
                    and name ~= "." and name ~= ".."
                    and not KNOWN_FILES[name:lower()] then
                    local id = name:gsub("%.[^%.]+$", "")
                    extras[#extras + 1] = {
                        id = id,
                        file = name,
                        label = (id:gsub("[_%-]+", " ")),
                        gain = 1.0,
                    }
                end
            end
        end)
        if not ok2 then
            logger.warn("ambientsound: dir scan failed", tostring(err2))
            extras = {}
        end
    end
    table.sort(extras, function(a, b) return a.id < b.id end)
    rebuild_index()
end

--------------------------------------------------------------------------------
-- State (module-level → chia sẻ giữa mọi instance: FileManager + Reader)
--------------------------------------------------------------------------------

local channels = {}          -- id → JNIPlayer đang phát
local master = DEFAULT_MASTER
local timer_fun              -- handle của UIManager:scheduleIn
local timer_deadline         -- os.time() hết hạn
local presets_cache          -- nil = chưa đọc file
local quit_patched = false   -- đã patch UIManager.quit chưa

local function sound_path(s)
    return SOUND_DIR .. s.file
end

local function sound_exists(s)
    return lfs.attributes(sound_path(s), "mode") == "file"
end

local function ch_volume(s)
    local v = s.gain * master
    if v > 1 then v = 1 end
    if v < 0 then v = 0 end
    return v
end

local function active_count()
    local n = 0
    for _ in pairs(channels) do n = n + 1 end
    return n
end

local function stop_all()
    for id, player in pairs(channels) do
        channels[id] = nil
        local ok, err = player:release()
        if not ok then
            logger.warn("ambientsound: release failed", id, tostring(err))
        end
    end
end

local function start_channel(s)
    if channels[s.id] then
        return true
    end
    if not sound_exists(s) then
        return nil, "missing_file"
    end
    local player, err = JNIPlayer.create(sound_path(s))
    if not player then
        return nil, err
    end
    player:set_volume(ch_volume(s))
    local ok, perr = player:play()
    if not ok then
        player:release()
        return nil, perr or "play_failed"
    end
    channels[s.id] = player
    logger.info("ambientsound: playing", s.id)
    return true
end

local function stop_channel(id)
    local player = channels[id]
    if player then
        channels[id] = nil
        player:release()
    end
end

--------------------------------------------------------------------------------
-- Preset (file data/ambient_presets.lua — dữ liệu người dùng, không stage/push)
--------------------------------------------------------------------------------

local function count_presets(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function serialize_presets(presets)
    local keys = {}
    for name in pairs(presets) do
        keys[#keys + 1] = name
    end
    table.sort(keys)
    local parts = {}
    for _, name in ipairs(keys) do
        local p = presets[name]
        local on = {}
        if type(p.on) == "table" then
            local ids = {}
            for id in pairs(p.on) do ids[#ids + 1] = id end
            table.sort(ids)
            for _, id in ipairs(ids) do
                -- Ghi dạng SET (["id"] = true) — khớp với cách loadPreset đọc
                -- (pairs → id). Nếu ghi mảng {"id"} sẽ lẫn chỉ số 1,2 → sai.
                if SOUND_BY_ID[id] then on[#on + 1] = ("[%q] = true"):format(id) end
            end
        end
        parts[#parts + 1] = ("    [%q] = { master = %.2f, on = { %s } },"):format(
            name, tonumber(p.master) or DEFAULT_MASTER, table.concat(on, ", "))
    end
    -- Mỗi part đã có sẵn dấu phẩy ở cuối → KHÔNG concat thêm (nếu không sẽ ra
    -- "},," → file sai cú pháp → dofile lỗi khi app restart).
    local inner = table.concat(parts, "\n")
    return ("return {\n    master = %.2f,\n    presets = {\n%s\n    },\n}\n"):format(
        master, inner)
end

local function read_presets()
    if presets_cache then
        return presets_cache
    end
    presets_cache = {}
    local ok, data = pcall(dofile, PRESETS_FILE)
    if ok and type(data) == "table" then
        if type(data.presets) == "table" then
            presets_cache = data.presets
        end
        if type(data.master) == "number" and data.master >= 0 and data.master <= 1 then
            master = data.master
        end
    end
    return presets_cache
end

local function write_presets(presets)
    -- Backup 1 bản theo ngày trước khi ghi đè (chỉ giữ 1 bản/ngày)
    local bak = PRESETS_FILE:gsub("%.lua$", "") .. ".bak-" .. os.date("%Y%m%d")
    if lfs.attributes(PRESETS_FILE, "mode") == "file" and lfs.attributes(bak, "mode") ~= "file" then
        local src = io.open(PRESETS_FILE, "rb")
        if src then
            local content = src:read("*a")
            src:close()
            local dst = io.open(bak, "wb")
            if dst then
                dst:write(content)
                dst:close()
            end
        end
    end
    local f, err = io.open(PRESETS_FILE, "wb")
    if not f then
        logger.warn("ambientsound: cannot write presets", tostring(err))
        return nil, "write_failed"
    end
    f:write(serialize_presets(presets))
    f:close()
    return true
end

--------------------------------------------------------------------------------
-- Plugin
--------------------------------------------------------------------------------

local Ambient = WidgetContainer:extend{
    name = "ambientsound",
    is_doc_only = false, -- dùng được cả FileManager lẫn Reader
}

function Ambient:_ensure_android()
    if not Device:isAndroid() then
        UIManager:show(InfoMessage:new{
            text = _("Tính năng này chỉ chạy trên Android."),
            timeout = 5,
        })
        return false
    end
    return true
end

function Ambient:_err_msg(err, s)
    if err == "missing_file" then
        return template(_("Thiếu file âm thanh: %1\nCài lại APK V2 (bản có Âm thanh) để bổ sung."),
            s and s.file or tostring(err))
    elseif err == "not_android" then
        return _("Tính năng này chỉ chạy trên Android.")
    elseif err and tostring(err):find("^java_error") then
        return template(_("Không phát được (lỗi Java: %1)"), tostring(err))
    end
    return template(_("Không phát được âm thanh (%1)"), tostring(err))
end

-- Mở lại panel (sau khi 1 nút bấm làm đổi trạng thái)
function Ambient:_refresh_panel()
    if self.panel then
        UIManager:close(self.panel)
        self.panel = nil
        self:showPanel()
    end
end

--------------------------------------------------------------------------------
-- Điều khiển phát
--------------------------------------------------------------------------------

function Ambient:is_playing(id)
    return channels[id] ~= nil
end

function Ambient:active_count()
    return active_count()
end

function Ambient:toggleSound(id)
    local s = SOUND_BY_ID[id]
    if not s then
        return false
    end
    if not self:_ensure_android() then
        return false
    end
    if channels[id] then
        stop_channel(id)
        self:_refresh_panel()
        return true
    end
    local ok, err = start_channel(s)
    if not ok then
        UIManager:show(InfoMessage:new{
            text = self:_err_msg(err, s),
            timeout = 6,
        })
        return false
    end
    self:_refresh_panel()
    return true
end

function Ambient:stopAll()
    stop_all()
    self:_refresh_panel()
end

function Ambient:getMaster()
    return master
end

function Ambient:setMaster(v)
    if type(v) ~= "number" then
        return false
    end
    if v < 0 then v = 0 elseif v > 1 then v = 1 end
    master = v
    for id, player in pairs(channels) do
        local s = SOUND_BY_ID[id]
        if s then
            player:set_volume(ch_volume(s))
        end
    end
    return true
end

--------------------------------------------------------------------------------
-- Hẹn giờ ngủ (sleep timer)
--------------------------------------------------------------------------------

function Ambient:cancelTimer()
    if timer_fun then
        UIManager:unschedule(timer_fun)
        timer_fun = nil
    end
    timer_deadline = nil
end

function Ambient:startTimer(minutes)
    minutes = tonumber(minutes)
    if not minutes or minutes <= 0 then
        return false
    end
    self:cancelTimer()
    timer_deadline = os.time() + math.floor(minutes * 60)
    -- scheduleIn KHÔNG trả handle → tự giữ tham chiếu action để unschedule.
    local action = function()
        timer_fun = nil
        timer_deadline = nil
        stop_all()
        UIManager:show(InfoMessage:new{
            text = _("Đã hết hẹn giờ — âm thanh đã dừng."),
            timeout = 5,
        })
    end
    timer_fun = action
    UIManager:scheduleIn(minutes * 60, action)
    return true
end

function Ambient:timer_text()
    if not timer_deadline then
        return _("tắt")
    end
    local remain = timer_deadline - os.time()
    if remain <= 0 then
        return _("sắp hết")
    end
    return template(_("còn %1 phút"), tostring(math.ceil(remain / 60)))
end

--------------------------------------------------------------------------------
-- Preset
--------------------------------------------------------------------------------

function Ambient:listPresets()
    return read_presets()
end

function Ambient:savePreset(name)
    name = util.trim(name or "")
    if name == "" then
        return nil, "empty"
    end
    local presets = read_presets()
    if not presets[name] and count_presets(presets) >= MAX_PRESETS then
        return nil, "full"
    end
    local on = {}
    for id in pairs(channels) do
        on[#on + 1] = id
    end
    table.sort(on)
    local set = {}
    for _, id in ipairs(on) do set[id] = true end
    presets[name] = { master = master, on = set }
    return write_presets(presets)
end

function Ambient:loadPreset(name)
    local presets = read_presets()
    local p = presets[name]
    if not p then
        return nil, "not_found"
    end
    stop_all()
    if type(p.master) == "number" then
        self:setMaster(p.master)
    end
    local ids = {}
    if type(p.on) == "table" then
        for id in pairs(p.on) do ids[#ids + 1] = id end
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local s = SOUND_BY_ID[id]
        if s then
            start_channel(s) -- lỗi từng kênh (thiếu file) → bỏ qua, panel phản ánh đúng
        end
    end
    return true
end

function Ambient:deletePreset(name)
    local presets = read_presets()
    if not presets[name] then
        return nil, "not_found"
    end
    presets[name] = nil
    return write_presets(presets)
end

--------------------------------------------------------------------------------
-- Giao diện (ButtonDialog — hợp e-ink, không màu, 1 cột/nhấn)
--------------------------------------------------------------------------------

function Ambient:showPanel()
    if not self:_ensure_android() then
        return
    end
    scan_extras() -- nhận file người dùng vừa bỏ vào data/ambient/
    local buttons = {}
    for _, s in ipairs(all_sounds()) do
        local playing = channels[s.id] ~= nil
        local text = (playing and "▶ " or "○ ") .. s.label
            .. (playing and " — đang phát" or "")
        table.insert(buttons, {
            {
                text = text,
                callback = function()
                    self:toggleSound(s.id)
                end,
            },
        })
    end
    table.insert(buttons, {
        {
            text = template(_("Âm lượng chung: %1%"), tostring(math.floor(master * 100 + 0.5))),
            callback = function()
                self:showVolume()
            end,
        },
    })
    table.insert(buttons, {
        {
            text = template(_("Hẹn giờ ngủ: %1"), self:timer_text()),
            callback = function()
                self:showTimerDialog()
            end,
        },
    })
    table.insert(buttons, {
        {
            text = _("Tải cấu hình…"),
            callback = function()
                self:showPresets()
            end,
        },
        {
            text = _("Lưu hiện tại…"),
            callback = function()
                self:showSavePresetDialog()
            end,
        },
    })
    table.insert(buttons, {
        {
            text = _("Nguồn âm thanh…"),
            callback = function()
                self:showCredits()
            end,
        },
    })
    table.insert(buttons, {
        {
            text = _("■ Dừng tất cả"),
            callback = function()
                self:stopAll()
            end,
        },
        {
            text = _("Đóng"),
            callback = function()
                if self.panel then
                    UIManager:close(self.panel)
                    self.panel = nil
                end
            end,
        },
    })

    local n = active_count()
    self.panel = ButtonDialog:new{
        title = n > 0
            and template(_("Âm thanh trí tuệ — %1 âm đang phát"), tostring(n))
            or _("Âm thanh trí tuệ"),
        buttons = buttons,
    }
    UIManager:show(self.panel)
end

function Ambient:showVolume()
    local spin
    spin = SpinWidget:new{
        title_text = _("Âm lượng chung"),
        info_text = _("Áp dụng cho mọi âm đang phát. (Mỗi âm còn có mức bù riêng của nó.)"),
        value = math.floor(master * 100 + 0.5),
        value_min = 0,
        value_max = 100,
        value_step = 5,
        precision = "%d%%",
        ok_text = _("Áp dụng"),
        callback = function(spin_widget)
            self:setMaster(spin_widget.value / 100)
            self:_refresh_panel()
        end,
    }
    UIManager:show(spin)
end

function Ambient:showTimerDialog()
    local buttons = {}
    local choices = { 15, 30, 45, 60, 90 }
    local row = {}
    for _i, m in ipairs(choices) do -- KHÔNG dùng "_" ở đây: _ = gettext, bị shadow → crash
        table.insert(row, {
            text = template(_("%1 phút"), tostring(m)),
            callback = function()
                self:startTimer(m)
                if self.timer_dialog then
                    UIManager:close(self.timer_dialog)
                    self.timer_dialog = nil
                end
                self:_refresh_panel()
            end,
        })
    end
    table.insert(buttons, row)
    local extra = {}
    if timer_deadline then
        table.insert(extra, {
            text = _("Tắt hẹn giờ"),
            callback = function()
                self:cancelTimer()
                if self.timer_dialog then
                    UIManager:close(self.timer_dialog)
                    self.timer_dialog = nil
                end
                self:_refresh_panel()
            end,
        })
    end
    table.insert(extra, {
        text = _("Đóng"),
        callback = function()
            if self.timer_dialog then
                UIManager:close(self.timer_dialog)
                self.timer_dialog = nil
            end
        end,
    })
    table.insert(buttons, extra)
    self.timer_dialog = ButtonDialog:new{
        title = template(_("Hẹn giờ ngủ — đang %1"), self:timer_text()),
        buttons = buttons,
    }
    UIManager:show(self.timer_dialog)
end

function Ambient:showPresets()
    local presets = read_presets()
    local buttons = {}
    local names = {}
    for name in pairs(presets) do
        names[#names + 1] = name
    end
    table.sort(names)
    for _i, name in ipairs(names) do -- KHÔNG dùng "_" (gettext) trong body
        table.insert(buttons, {
            {
                text = template(_("Tải: %1"), name),
                callback = function()
                    local ok, err = self:loadPreset(name)
                    if not ok then
                        UIManager:show(InfoMessage:new{
                            text = template(_("Không tải được: %1"), tostring(err)),
                            timeout = 4,
                        })
                    else
                        UIManager:show(InfoMessage:new{
                            text = template(_("Đã tải cấu hình: %1"), name),
                            timeout = 2,
                        })
                    end
                    if self.presets_dialog then
                        UIManager:close(self.presets_dialog)
                        self.presets_dialog = nil
                    end
                    self:_refresh_panel()
                end,
            },
            {
                text = _("Xoá"),
                callback = function()
                    self:deletePreset(name)
                    if self.presets_dialog then
                        UIManager:close(self.presets_dialog)
                        self.presets_dialog = nil
                    end
                    self:showPresets()
                end,
            },
        })
    end
    if #buttons == 0 then
        table.insert(buttons, {
            { text = _("Chưa có cấu hình nào được lưu."), callback = function() end },
        })
    end
    table.insert(buttons, {
        {
            text = _("Đóng"),
            callback = function()
                if self.presets_dialog then
                    UIManager:close(self.presets_dialog)
                    self.presets_dialog = nil
                end
            end,
        },
    })
    self.presets_dialog = ButtonDialog:new{
        title = _("Cấu hình âm thanh"),
        buttons = buttons,
    }
    UIManager:show(self.presets_dialog)
end

function Ambient:showSavePresetDialog()
    local dialog
    dialog = InputDialog:new{
        title = _("Lưu cấu hình âm thanh"),
        description = _("Tên cấu hình (khi tải lại sẽ bật đúng các âm + âm lượng này):"),
        input = "",
        buttons = {
            {
                {
                    text = _("Hủy"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Lưu"),
                    is_enter_default = true,
                    callback = function()
                        local name = util.trim(dialog:getInputText() or "")
                        UIManager:close(dialog)
                        local ok, err = self:savePreset(name)
                        if not ok then
                            local msg
                            if err == "empty" then
                                msg = _("Chưa nhập tên cấu hình.")
                            elseif err == "full" then
                                msg = template(_("Đã đủ %1 cấu hình — hãy xoá bớt."),
                                    tostring(MAX_PRESETS))
                            else
                                msg = _("Không ghi được file cấu hình.")
                            end
                            UIManager:show(InfoMessage:new{ text = msg, timeout = 5 })
                        else
                            UIManager:show(InfoMessage:new{
                                text = template(_("Đã lưu: %1"), name),
                                timeout = 2,
                            })
                        end
                        self:_refresh_panel()
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

--------------------------------------------------------------------------------
-- Nguồn âm thanh (CREDITS — ghi rõ licence để dùng được file CC-BY)
--------------------------------------------------------------------------------

function Ambient:showCredits()
    local f = io.open(CREDITS_FILE, "rb")
    local text = f and f:read("*a")
    if f then f:close() end
    if not text or text == "" then
        UIManager:show(InfoMessage:new{
            text = _("Chưa có file nguồn âm thanh (CREDITS.md)."),
            timeout = 4,
        })
        return
    end
    local ok, TextViewer = pcall(require, "ui/widget/textviewer")
    if not ok then
        return
    end
    local Screen = require("device").screen
    UIManager:show(TextViewer:new{
        title = _("Nguồn âm thanh"),
        text = text,
        text_type = "lookup",
        width = math.floor(Screen:getWidth() * 0.85),
        height = math.floor(Screen:getHeight() * 0.80),
        add_default_buttons = true,
    })
end

--------------------------------------------------------------------------------
-- HOOK liên plugin + vòng đời
--------------------------------------------------------------------------------

-- vlcplayer gọi khi phát video/live → dừng âm thanh nền (tránh 2 nguồn chồng nhau)
local function install_hooks()
    local ok_ps, PS = pcall(require, "pluginshare")
    if ok_ps and type(PS) == "table" then
        PS.ambientsound = {
            stopAll = stop_all,
            isPlaying = function()
                return next(channels) ~= nil
            end,
        }
    end
    -- KOReader thoát (UIManager:quit) → dừng MediaPlayer trước khi Lua dies,
    -- nếu không audio có thể vẫn chạy trong process nền.
    if not quit_patched and type(UIManager.quit) == "function" then
        quit_patched = true
        local orig_quit = UIManager.quit
        UIManager.quit = function(self, exit_code, implicit)
            local ok, err = pcall(stop_all)
            if not ok then
                logger.warn("ambientsound: stop on quit failed", tostring(err))
            end
            return orig_quit(self, exit_code, implicit)
        end
    end
end

function Ambient:init()
    read_presets() -- nạp sẵn (áp âm lượng đã lưu nếu có file)
    install_hooks()
    if self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
        logger.info("ambientsound: registered to main menu")
    else
        logger.warn("ambientsound: NO ui.menu — cannot register")
    end
end

function Ambient:addToMainMenu(menu_items)
    -- Nằm trong tab "Chức năng" (icon PLAY) — cần file menu order override
    -- (settings/filemanager_menu_order.lua + reader_menu_order.lua).
    menu_items.ambient_main = {
        text = _("Âm thanh"),
        sorting_hint = "tools",
        callback = function()
            self:showPanel()
        end,
    }
    menu_items.ambient_timer = {
        text = _("Hẹn giờ ngủ"),
        sorting_hint = "tools",
        callback = function()
            self:showTimerDialog()
        end,
    }
end

return Ambient
